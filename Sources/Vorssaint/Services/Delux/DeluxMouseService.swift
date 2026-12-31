// SPDX-License-Identifier: GPL-3.0-or-later
// Profiles, what the mouse already has, the menu bar battery and the scripts.

import AppKit
import Carbon.HIToolbox
import Combine
import os

struct DeluxStore: Codable {
    var active = "Padrão"
    var profiles = [DeluxProfile(name: "Padrão")]
    var lastApplied: DeluxProfile?
    var unsent: [DeluxSection] = []
    var lowBattery = 20
}

struct DeluxRun: Identifiable {
    let id = UUID()
    let label: String
    let started = Date()
    var exit: Int32?
    var output = ""
}

@MainActor
final class DeluxMouseService: NSObject, ObservableObject, NSMenuDelegate {
    static let shared = DeluxMouseService()

    @Published private(set) var status = DeluxStatus()
    @Published private(set) var store = DeluxStore()
    @Published private(set) var sending = false
    @Published private(set) var runs: [DeluxRun] = []
    @Published var message: String?

    private var device: DeviceHandle?
    private struct DeviceHandle { let device: DeluxDevice; let generation: Int }
    private var generation = 0
    private var timer: Timer?
    /// The mouse's own menu bar item, only when the user asked for one.
    private var item: NSStatusItem?
    private var again = false
    private var lastPercent: Int?
    private var hotKeys: [Int: EventHotKeyRef] = [:]
    private var hotKeyHandler: EventHandlerRef?
    private var running: [Int: (id: UUID, process: Process)] = [:]

    private let file = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent(Bundle.main.bundleIdentifier ?? "canivete")
        .appendingPathComponent("DeluxMouse.json")

    var profile: DeluxProfile { store.profiles.first { $0.name == store.active } ?? store.profiles[0] }

    /// Sections of the active profile the mouse does not have yet.
    var pending: [DeluxSection] {
        guard let last = store.lastApplied else { return DeluxSection.allCases }
        let changed = profile.changedSections(from: last)
        return DeluxSection.allCases.filter { changed.contains($0) || store.unsent.contains($0) }
    }

    /// Nothing is sent before the first explicit Apply: the mouse cannot be
    /// read, so sending would overwrite what is on it.
    var adopted: Bool { store.lastApplied != nil }

    func sync() {
        if UserDefaults.standard.bool(forKey: DefaultsKey.deluxMouseEnabled) { start() } else { stop() }
        syncItem()
        // The app's own icon redraws from the published status.
        status = status
    }

    private var separateIcon: Bool { UserDefaults.standard.bool(forKey: DefaultsKey.deluxMouseSeparateIcon) }

    private func syncItem() {
        if device != nil, separateIcon {
            if item == nil {
                item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
                item?.autosaveName = "delux-mouse"
                let menu = NSMenu()
                menu.delegate = self
                item?.menu = menu
            }
            updateItem()
        } else if let item {
            NSStatusBar.system.removeStatusItem(item)
            self.item = nil
        }
    }

    private func updateItem() {
        item?.button?.image = Self.mouseGlyph.image
        item?.button?.imagePosition = .imageLeading
        item?.button?.title = " " + batteryText
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        addEntries(to: menu)
    }

    private func start() {
        guard device == nil else { return }
        store = DeluxStore()
        load()
        generation += 1
        let current = generation
        device = DeviceHandle(device: DeluxDevice { status in
            DispatchQueue.main.async {
                let service = DeluxMouseService.shared
                if service.device?.generation == current { service.received(status) }
            }
        }, generation: current)
        registerHotKeys()
        // Edits made while the mouse slept are sent once it wakes.
        timer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { _ in
            MainActor.assumeIsolated { DeluxMouseService.shared.sendPending() }
        }
    }

    private func stop() {
        timer?.invalidate()
        timer = nil
        device?.device.stop()
        device = nil
        unregisterHotKeys()
        stopScripts()
        status = DeluxStatus()
        sending = false
        again = false
    }

    // MARK: - Store

    private func load() {
        guard let data = try? Data(contentsOf: file) else { return }
        if let saved = try? JSONDecoder().decode(DeluxStore.self, from: data), !saved.profiles.isEmpty,
           saved.profiles.allSatisfy({ $0.problem == nil }),
           Set(saved.profiles.map(\.name)).count == saved.profiles.count,
           saved.profiles.contains(where: { $0.name == saved.active }), saved.lastApplied?.problem == nil {
            store = saved
            for i in store.profiles.indices { store.profiles[i].syncLightToStage() }
        } else {
            // Keep the unreadable file instead of writing over it.
            try? FileManager.default.moveItem(at: file, to: file.appendingPathExtension("bad-\(Int(Date().timeIntervalSince1970))"))
            message = ForkText.pick("Arquivo de perfis inválido; guardado à parte.",
                                    "The profile file was invalid and has been set aside.")
        }
    }

    private func save() {
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(store).write(to: file, options: .atomic)
        } catch {
            message = error.localizedDescription
        }
    }

    /// Store an edited active profile and send what changed.
    func update(_ edited: DeluxProfile) {
        var next = edited
        next.syncLightToStage()
        if let problem = next.problem { message = problem; return }
        guard let index = store.profiles.firstIndex(where: { $0.name == next.name }) else { return }
        message = nil
        store.profiles[index] = next
        save()
        registerHotKeys()
        if adopted { sendPending() }
    }

    func select(_ name: String) {
        guard store.profiles.contains(where: { $0.name == name }) else { return }
        store.active = name
        save()
        registerHotKeys()
        if adopted { sendPending() }
    }

    func createProfile(_ name: String) {
        let name = name.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, !store.profiles.contains(where: { $0.name == name }) else { return }
        var copy = profile
        copy.name = name
        store.profiles.append(copy)
        select(name)
    }

    func deleteActiveProfile() {
        guard store.profiles.count > 1 else { return }
        store.profiles.removeAll { $0.name == store.active }
        select(store.profiles[0].name)
    }

    func setLowBattery(_ value: Int) {
        store.lowBattery = min(max(value, 1), 100)
        save()
    }

    // MARK: - Device

    /// The first send replaces everything on the mouse, so it is a button.
    func applyAll() {
        guard !adopted, !sending, canWrite else { return }
        store.lastApplied = profile
        store.unsent = DeluxSection.allCases
        save()
        sendPending()
    }

    var canWrite: Bool { status.connection == .awake && status.model == DeluxSession.model }

    func sendPending() {
        guard adopted, let device else { return }
        guard !sending else { again = true; return }
        guard canWrite, !pending.isEmpty else { return }
        sending = true
        let snapshot = profile, sections = pending, current = device.generation
        // If the service is stopped mid-write, the completion will be discarded.
        // Keep these sections uncertain until that completion arrives.
        store.unsent = sections
        save()
        device.device.enqueue { session in
            let result = session.apply(snapshot, sections: sections)
            DispatchQueue.main.async { DeluxMouseService.shared.finished(result, snapshot, current) }
        }
    }

    func factoryReset() {
        guard adopted, canWrite, let device, !sending else { return }
        sending = true
        let current = device.generation
        device.device.enqueue { session in
            let result = session.factoryReset()
            let baseline = session.status
            DispatchQueue.main.async {
                let service = DeluxMouseService.shared
                guard service.device?.generation == current else { return }
                service.status = baseline
                service.updateItem()
                service.finishedReset(result, current)
            }
        }
    }

    private func finished(_ result: Result<Void, DeluxApplyError>, _ sent: DeluxProfile, _ current: Int) {
        guard device?.generation == current else { return }
        sending = false
        switch result {
        case .success:
            store.lastApplied = sent
            store.unsent = []
            message = nil
        case .failure(.interrupted(let pending)):
            store.lastApplied = sent
            store.unsent = pending
            message = ForkText.pick("O mouse parou de responder; o restante fica pendente.",
                                    "The mouse stopped answering; the rest stays pending.")
        case .failure(.unsupported(let model)):
            message = ForkText.pick("Modelo de mouse não suportado.", "Unsupported mouse model.") + " (\(model))"
        case .failure(.invalid(let problem)):
            message = problem
        case .failure(.absent), .failure(.asleep):
            break
        }
        save()
        let retry = again
        again = false
        if retry, case .success = result { sendPending() }
    }

    /// After a reset the mouse no longer holds the profile: the user decides
    /// whether to send it again.
    private func finishedReset(_ result: Result<Void, DeluxApplyError>, _ current: Int) {
        guard device?.generation == current else { return }
        sending = false
        again = false
        switch result {
        case .success:
            message = ForkText.pick("Mouse restaurado para o padrão de fábrica.", "Mouse restored to factory settings.")
        case .failure(.interrupted):
            message = ForkText.pick("Restauração interrompida; tente de novo.", "Reset interrupted; try again.")
        case .failure:
            message = ForkText.pick("Mexa o mouse e tente de novo.", "Move the mouse and try again.")
            return
        }
        store.lastApplied = nil
        store.unsent = []
        save()
    }

    private func received(_ new: DeluxStatus) {
        let old = status
        status = new
        updateItem()
        if new.connection != old.connection || new.percent != old.percent {
            Logger(subsystem: Bundle.main.bundleIdentifier ?? "canivete", category: "delux")
                .log("mouse \(String(describing: new.connection), privacy: .public) battery \(new.percent ?? -1) wired \(new.wired)")
        }
        // What the mouse changed by itself (DPI button and so on) is mirrored
        // into the profile, and counts as already applied.
        var p = profile
        var changed = false
        func mirror(_ set: (inout DeluxProfile) -> Void) {
            set(&p)
            if var last = store.lastApplied, last.name == p.name { set(&last); store.lastApplied = last }
            changed = true
        }
        // A completed send can report an older snapshot after a local edit.
        // Mirror only fields without a pending local value.
        func accepts(_ field: KeyPath<DeluxProfile, Int>, _ section: DeluxSection) -> Bool {
            guard new.model == DeluxSession.model else { return false }
            guard let last = store.lastApplied else { return true }
            return !store.unsent.contains(section) && last[keyPath: field] == p[keyPath: field]
        }
        if !sending, accepts(\.currentStage, .sensor), new.stage != old.stage, let stage = new.stage, stage != p.currentStage,
           p.stages.indices.contains(stage - 1), p.stages[stage - 1].enabled {
            mirror { $0.currentStage = stage }
        }
        if !sending, accepts(\.polling, .polling), new.polling != old.polling, let rate = new.polling, rate != p.polling { mirror { $0.polling = rate } }
        if !sending, accepts(\.lightMode, .powerLight), new.light != old.light, let mode = new.light, mode != p.lightMode, (0...11).contains(mode) {
            mirror { $0.lightMode = mode }
        }
        if changed, !sending, let index = store.profiles.firstIndex(where: { $0.name == p.name }) {
            p.syncLightToStage()
            store.profiles[index] = p
            save()
            sendPending()
        }
        if new.connection == .awake, let percent = new.percent {
            let charging = new.battery == .charging || new.battery == .full
            if !charging, percent <= store.lowBattery, lastPercent.map({ $0 > store.lowBattery }) ?? true {
                Notifier.post(title: ForkText.pick("Bateria do mouse baixa", "Mouse battery low"), body: "\(percent)%")
            }
            lastPercent = percent
        }
    }

    // MARK: - Menu bar

    var batteryText: String {
        let percent = status.percent.map { "\($0)%" }
        switch status.connection {
        case .absent: return "—"
        // A remembered value is shown in parentheses so it never reads as live.
        case .asleep: return percent.map { "(\($0))" } ?? "zzz"
        case .awake:
            let charging = status.battery == .charging || status.battery == .full
            return percent.map { charging ? "⚡\($0)" : $0 } ?? "…"
        }
    }

    private static let mouseGlyph: NSTextAttachment = {
        let attachment = NSTextAttachment()
        attachment.image = NSImage(systemSymbolName: "computermouse", accessibilityDescription: "Mouse")
        return attachment
    }()

    /// Shown beside the app's own menu bar glyph; nil while there is no mouse.
    var menuBarTitle: NSAttributedString? {
        guard device != nil, !separateIcon, status.connection != .absent else { return nil }
        let title = NSMutableAttributedString(attachment: Self.mouseGlyph)
        title.append(NSAttributedString(string: " " + batteryText))
        return title
    }

    /// The mouse's part of the app icon's right-click menu.
    func addItems(to menu: NSMenu) {
        guard device != nil else { return }
        let mouse = NSMenuItem(title: "Mouse Delux", action: nil, keyEquivalent: "")
        let submenu = NSMenu()
        addEntries(to: submenu)
        mouse.submenu = submenu
        menu.addItem(mouse)
    }

    private func addEntries(to submenu: NSMenu) {
        for p in store.profiles {
            let entry = NSMenuItem(title: p.name, action: #selector(pickProfile(_:)), keyEquivalent: "")
            entry.target = self
            entry.state = p.name == store.active ? .on : .off
            submenu.addItem(entry)
        }
        submenu.addItem(.separator())
        let open = NSMenuItem(title: ForkText.pick("Ajustes do mouse…", "Mouse settings…"),
                              action: #selector(openSettings), keyEquivalent: "")
        open.target = self
        submenu.addItem(open)
    }

    @objc private func pickProfile(_ sender: NSMenuItem) { select(sender.title) }
    @objc private func openSettings() { DeluxMouseWindow.show() }

    // MARK: - Scripts

    // F13, F16 and F17: the keys the script buttons emit.
    private static let keyCodes: [Int: Int] = [3: kVK_F13, 6: kVK_F16, 7: kVK_F17]
    private static let signature: OSType = 0x444C_5558 // 'DLUX'

    private func registerHotKeys() {
        guard device != nil else { return }
        let slots = Set(profile.scripts.map(\.slot))
        for slot in Array(hotKeys.keys) where !slots.contains(slot) {
            if let ref = hotKeys.removeValue(forKey: slot) { UnregisterEventHotKey(ref) }
        }
        if hotKeyHandler == nil {
            var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetEventDispatcherTarget(), { _, event, _ in
                var id = EventHotKeyID()
                GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                  nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
                guard id.signature == 0x444C_5558 else { return OSStatus(eventNotHandledErr) }
                let slot = Int(id.id)
                DispatchQueue.main.async { MainActor.assumeIsolated { DeluxMouseService.shared.run(slot: slot) } }
                return noErr
            }, 1, &spec, nil, &hotKeyHandler)
        }
        for slot in slots { _ = registerHotKey(slot) }
    }

    private func registerHotKey(_ slot: Int) -> Bool {
        if hotKeys[slot] != nil { return true }
        guard device != nil, hotKeyHandler != nil, let code = Self.keyCodes[slot] else { return false }
        var ref: EventHotKeyRef?
        let id = EventHotKeyID(signature: Self.signature, id: UInt32(slot))
        guard RegisterEventHotKey(UInt32(code), 0, id, GetEventDispatcherTarget(), 0, &ref) == noErr, let ref else {
            message = ForkText.pick("A tecla do script já está em uso por outro app.",
                                    "Another app already uses the script's key.")
            return false
        }
        hotKeys[slot] = ref
        return true
    }

    private func unregisterHotKeys() {
        hotKeys.values.forEach { UnregisterEventHotKey($0) }
        hotKeys = [:]
    }

    func bind(slot: Int, label: String, command: String) {
        guard let usage = DeluxProfile.scriptUsage(slot: slot), !command.trimmingCharacters(in: .whitespaces).isEmpty
        else { return }
        var p = profile
        guard !p.macros.contains(where: { $0.slot == slot }) else { return }
        guard registerHotKey(slot) else { return }
        let previous = p.scripts.first { $0.slot == slot }?.previous ?? p.buttons[slot]
        p.scripts.removeAll { $0.slot == slot }
        p.scripts.append(DeluxScript(slot: slot, label: label, command: command,
                                     previous: previous == .macro ? DeluxProfile.factoryButtons[slot] : previous))
        p.buttons[slot] = .key(0, usage)
        update(p)
    }

    func unbind(slot: Int) {
        var p = profile
        guard let script = p.scripts.first(where: { $0.slot == slot }) else { return }
        p.scripts.removeAll { $0.slot == slot }
        p.buttons[slot] = script.previous ?? DeluxProfile.factoryButtons[slot]
        update(p)
    }

    /// Runs the button's command; a press while it is still running is ignored.
    func run(slot: Int) {
        guard device != nil, let script = profile.scripts.first(where: { $0.slot == slot }), running[slot] == nil else { return }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        // Login shell plus ~/.zshrc, where PATH usually lives.
        process.arguments = ["-lc", "[ -f ~/.zshrc ] && source ~/.zshrc >/dev/null 2>&1; { \(script.command)\n} 2>&1"]
        process.standardInput = FileHandle.nullDevice
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        let record = DeluxRun(label: script.label.isEmpty ? script.command : script.label)
        let id = record.id
        pipe.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            guard !data.isEmpty else { handle.readabilityHandler = nil; return }
            let text = String(decoding: data, as: UTF8.self)
            Task { @MainActor in DeluxMouseService.shared.append(text, to: id) }
        }
        process.terminationHandler = { process in
            let exit = process.terminationStatus
            Task { @MainActor in DeluxMouseService.shared.ended(slot: slot, id: id, exit: exit) }
        }
        runs.insert(record, at: 0)
        runs = Array(runs.prefix(20))
        do {
            try process.run()
            running[slot] = (id, process)
        } catch {
            ended(slot: slot, id: id, exit: -1)
            append(error.localizedDescription, to: id)
        }
    }

    private func append(_ text: String, to id: UUID) {
        guard let index = runs.firstIndex(where: { $0.id == id }) else { return }
        runs[index].output = String((runs[index].output + text).suffix(16_000))
    }

    private func ended(slot: Int, id: UUID, exit: Int32) {
        if running[slot]?.id == id { running[slot] = nil }
        if let index = runs.firstIndex(where: { $0.id == id }) { runs[index].exit = exit }
    }

    /// No script outlives the app: each shell and what it started is signalled.
    func stopScripts() {
        for (_, process) in running.values where process.isRunning {
            let children = Process()
            children.executableURL = URL(fileURLWithPath: "/usr/bin/pkill")
            children.arguments = ["-TERM", "-P", String(process.processIdentifier)]
            if (try? children.run()) != nil { children.waitUntilExit() }
            process.terminate()
        }
        running = [:]
    }
}
