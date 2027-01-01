// SPDX-License-Identifier: GPL-3.0-or-later
// The Delux mouse's page in Settings.

import AppKit
import SwiftUI

@MainActor private func T(_ pt: String, _ en: String) -> String { ForkText.pick(pt, en) }

struct DeluxMouseCard: View {
    @AppStorage(DefaultsKey.deluxMouseEnabled) private var enabled = false
    @AppStorage(DefaultsKey.deluxMouseSeparateIcon) private var separateIcon = false

    var body: some View {
        SettingsCard {
            Text("Mouse Delux M900 PRO").font(.headline)
            Toggle(T("Controlar o mouse e mostrar a bateria", "Control the mouse and show its battery"), isOn: $enabled)
                .onChange(of: enabled) { _, _ in DeluxMouseService.shared.sync() }
            if enabled {
                Picker(T("Bateria na barra de menus", "Battery in the menu bar"), selection: $separateIcon) {
                    Text(T("Junto do ícone do app", "With the app's icon")).tag(false)
                    Text(T("Em um ícone separado", "In its own icon")).tag(true)
                }
                .onChange(of: separateIcon) { _, _ in DeluxMouseService.shared.sync() }
            }
        }
    }
}

/// The mouse's page in Settings: the card that turns it on, then its profile.
struct DeluxMouseSettings: View {
    @AppStorage(DefaultsKey.deluxMouseEnabled) private var enabled = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                DeluxMouseCard()
                    .settingsSectionAnchor(.deluxMouse, cornerRadius: 16)
                if enabled { DeluxMouseView() }
            }
            .frame(maxWidth: 760)
            .frame(maxWidth: .infinity)
            .padding(22)
        }
    }
}

@MainActor
enum DeluxMouseWindow {
    /// Opens the app's Settings on the mouse's page.
    static func show() {
        SettingsRouter.shared.request(FeatureSettingsDestination(.mouse, sectionAnchor: .deluxMouse))
        (NSApp.delegate as? AppDelegate)?.openSettingsWindow()
    }
}

/// A titled group of a tab. A grouped Form cannot sit inside the page's scroll.
private struct DeluxBlock<Content: View>: View {
    let title: String
    let content: Content
    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline)
            content
        }
        .padding(.bottom, 8)
    }
}

private let slotNames: [Int: (String, String)] = [
    0: ("Clique esquerdo", "Left click"), 1: ("Clique direito", "Right click"), 2: ("Clique do meio", "Middle click"),
    3: ("Botão DPI", "DPI button"), 6: ("Lateral da frente", "Front side button"),
    7: ("Lateral de trás", "Back side button"), 16: ("Scroll para cima", "Scroll up"), 17: ("Scroll para baixo", "Scroll down"),
]

@MainActor private func slotName(_ slot: Int) -> String { slotNames[slot].map { T($0.0, $0.1) } ?? "\(slot)" }

/// Firmware functions offered for a button. Keyboard shortcuts are the Mac
/// ones (HID modifiers: Ctrl 1, Shift 2, Option 4, Command 8).
@MainActor private var actions: [(String, DeluxAction)] {
    [(T("Clique esquerdo", "Left click"), .left), (T("Clique direito", "Right click"), .right),
     (T("Clique do meio", "Middle click"), .middle), (T("Voltar", "Back"), .back), (T("Avançar", "Forward"), .forward),
     (T("Duplo clique", "Double click"), .init(code: 0x07)), (T("Clique repetido", "Rapid fire"), .init(code: 0x08)),
     (T("Mira (DPI baixo enquanto segura)", "Sniper (low DPI while held)"), .init(code: 0x10, b1: 0, b2: 3)),
     (T("Scroll para cima", "Scroll up"), .scrollUp), (T("Scroll para baixo", "Scroll down"), .scrollDown),
     (T("Scroll para a esquerda", "Scroll left"), .init(code: 0x0B)), (T("Scroll para a direita", "Scroll right"), .init(code: 0x0C)),
     (T("Desativado", "Disabled"), .disabled),
     (T("Trocar DPI", "Cycle DPI"), .dpiCycle), ("DPI +", .init(code: 0x0E)), ("DPI −", .init(code: 0x0F)),
     (T("Trocar modo de luz", "Cycle light mode"), .init(code: 0x29, b1: 0, b2: 3)),
     (T("Tocar/Pausar", "Play/Pause"), .media(0x18)), (T("Parar", "Stop"), .media(0x19)),
     (T("Próxima faixa", "Next track"), .media(0x17)), (T("Faixa anterior", "Previous track"), .media(0x16)),
     ("Volume +", .media(0x1B)), ("Volume −", .media(0x1C)), (T("Mudo", "Mute"), .media(0x1A)),
     (T("Página inicial", "Home page"), .media(0x25)), (T("Avançar página", "Page forward"), .media(0x20)),
     (T("Voltar página", "Page back"), .media(0x21)), (T("Parar carregamento", "Stop loading"), .media(0x22)),
     (T("Recarregar", "Reload"), .media(0x24)), (T("Buscar na web", "Web search"), .media(0x26)),
     (T("Copiar ⌘C", "Copy ⌘C"), .key(8, 0x06)), (T("Colar ⌘V", "Paste ⌘V"), .key(8, 0x19)),
     (T("Recortar ⌘X", "Cut ⌘X"), .key(8, 0x1B)), (T("Desfazer ⌘Z", "Undo ⌘Z"), .key(8, 0x1D)),
     (T("Refazer ⇧⌘Z", "Redo ⇧⌘Z"), .key(10, 0x1D)), (T("Selecionar tudo ⌘A", "Select all ⌘A"), .key(8, 0x04)),
     (T("Salvar ⌘S", "Save ⌘S"), .key(8, 0x16)), (T("Buscar ⌘F", "Find ⌘F"), .key(8, 0x09)),
     (T("Fechar janela ⌘W", "Close window ⌘W"), .key(8, 0x1A)), (T("Trocar de app ⌘Tab", "Switch app ⌘Tab"), .key(8, 0x2B)),
     ("Spotlight ⌘Space", .key(8, 0x2C)), ("Mission Control ⌃↑", .key(1, 0x52)),
     (T("Captura de tela ⇧⌘4", "Screenshot ⇧⌘4"), .key(10, 0x21)), (T("Bloquear tela ⌃⌘Q", "Lock screen ⌃⌘Q"), .key(9, 0x14))]
}

/// macOS virtual key code to HID keyboard usage.
private let hidUsage: [UInt16: UInt8] = [
    0: 0x04, 11: 0x05, 8: 0x06, 2: 0x07, 14: 0x08, 3: 0x09, 5: 0x0A, 4: 0x0B, 34: 0x0C, 38: 0x0D, 40: 0x0E,
    37: 0x0F, 46: 0x10, 45: 0x11, 31: 0x12, 35: 0x13, 12: 0x14, 15: 0x15, 1: 0x16, 17: 0x17, 32: 0x18, 9: 0x19,
    13: 0x1A, 7: 0x1B, 16: 0x1C, 6: 0x1D, 18: 0x1E, 19: 0x1F, 20: 0x20, 21: 0x21, 23: 0x22, 22: 0x23, 26: 0x24,
    28: 0x25, 25: 0x26, 29: 0x27, 36: 0x28, 53: 0x29, 51: 0x2A, 48: 0x2B, 49: 0x2C, 27: 0x2D, 24: 0x2E,
    33: 0x2F, 30: 0x30, 42: 0x31, 41: 0x33, 39: 0x34, 50: 0x35, 43: 0x36, 47: 0x37, 44: 0x38,
    122: 0x3A, 120: 0x3B, 99: 0x3C, 118: 0x3D, 96: 0x3E, 97: 0x3F, 98: 0x40, 100: 0x41, 101: 0x42, 109: 0x43,
    103: 0x44, 111: 0x45, 115: 0x4A, 116: 0x4B, 117: 0x4C, 119: 0x4D, 121: 0x4E, 124: 0x4F, 123: 0x50,
    125: 0x51, 126: 0x52,
    59: 0xE0, 56: 0xE1, 58: 0xE2, 55: 0xE3, 62: 0xE4, 60: 0xE5, 61: 0xE6, 54: 0xE7,
]

private func codeName(_ code: UInt8) -> String {
    let named: [UInt8: String] = [0xE0: "⌃", 0xE1: "⇧", 0xE2: "⌥", 0xE3: "⌘", 0xE4: "⌃", 0xE5: "⇧", 0xE6: "⌥",
                                  0xE7: "⌘", 0x28: "↩", 0x29: "Esc", 0x2A: "⌫", 0x2B: "⇥", 0x2C: "␣",
                                  0x4F: "→", 0x50: "←", 0x51: "↓", 0x52: "↑"]
    if let name = named[code] { return name }
    if (0x04...0x1D).contains(code) { return String(UnicodeScalar(UInt8(ascii: "A") + code - 0x04)) }
    if (0x1E...0x27).contains(code) { return "\((Int(code) - 0x1D) % 10)" }
    if (0x3A...0x45).contains(code) { return "F\(Int(code) - 0x39)" }
    return String(format: "0x%02X", code)
}

private func shortcutName(_ action: DeluxAction) -> String {
    let mods = [(UInt8(0x11), "⌃"), (0x44, "⌥"), (0x22, "⇧"), (0x88, "⌘")]
        .filter { action.b1 & $0.0 != 0 }.map(\.1).joined()
    return mods + codeName(action.b2)
}

/// Captures keys pressed in this window; used for shortcuts and macros.
@MainActor
private final class DeluxRecorder: ObservableObject {
    enum Target: Equatable { case shortcut(Int), macro(Int) }
    @Published var target: Target?
    @Published var steps: [DeluxMacroStep] = []
    private var monitor: Any?
    private var focusObserver: NSObjectProtocol?
    private var held: [UInt8] = []
    private var last = 0.0
    private var onShortcut: ((DeluxAction) -> Void)?

    func start(_ target: Target, onShortcut: ((DeluxAction) -> Void)? = nil) {
        stop()
        guard let window = NSApp.keyWindow else { return }
        focusObserver = NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification,
                                                                object: window, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.stop() }
        }
        self.target = target
        self.onShortcut = onShortcut
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp, .flagsChanged]) { [weak self, weak window] event in
            let captured = MainActor.assumeIsolated {
                guard let self, let window, window.isKeyWindow, event.window === window else { return false }
                self.handle(event)
                return true
            }
            return captured ? nil : event
        }
    }

    private func handle(_ event: NSEvent) {
        guard let code = hidUsage[event.keyCode], let target else { return }
        if case .shortcut = target {
            guard event.type == .keyDown else { return }
            let flags = event.modifierFlags
            var mods: UInt8 = 0
            if flags.contains(.control) { mods |= 1 }
            if flags.contains(.shift) { mods |= 2 }
            if flags.contains(.option) { mods |= 4 }
            if flags.contains(.command) { mods |= 8 }
            if code != 0x29 || mods != 0 { onShortcut?(.key(mods, code)) }
            stop()
            return
        }
        // A modifier's flagsChanged says nothing about direction: toggle it.
        let down: Bool
        if event.type == .flagsChanged {
            guard (0xE0...0xE7).contains(code) else { return }
            let flags: [NSEvent.ModifierFlags] = [.control, .shift, .option, .command]
            down = event.modifierFlags.contains(flags[Int(code & 3)]) && !held.contains(code)
        } else {
            down = event.type == .keyDown
        }
        if event.type == .keyDown, event.isARepeat || held.contains(code) { return }
        if !down, !held.contains(code) { return }
        // Keep room to release everything that is held.
        if down, steps.count + held.count + 2 > 46 { return }
        if !steps.isEmpty {
            steps[steps.count - 1].delayMs = DeluxPacket.snapDelay(Int((event.timestamp - last) * 1000))
        }
        last = event.timestamp
        if down { held.append(code) } else { held.removeAll { $0 == code } }
        steps.append(.init(down: down, code: code, delayMs: 10))
    }

    /// The recorded steps, with every key still down released.
    func finish() -> [DeluxMacroStep] {
        let result = steps + held.reversed().map { DeluxMacroStep(down: false, code: $0, delayMs: 10) }
        stop()
        return result
    }

    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        if let focusObserver { NotificationCenter.default.removeObserver(focusObserver) }
        focusObserver = nil
        target = nil
        onShortcut = nil
        steps = []
        held = []
    }
}

struct DeluxMouseView: View {
    @ObservedObject private var service = DeluxMouseService.shared
    @StateObject private var recorder = DeluxRecorder()
    @ObservedObject private var settingsWindow = SettingsWindowVisibility.shared
    @State private var tab = 0
    @State private var newName = ""
    @State private var confirmingReset = false
    @State private var scriptText: [Int: (label: String, command: String)] = [:]
    @FocusState private var typingSlot: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            Picker("", selection: $tab) {
                ForEach(Array(["Sensor", T("Botões", "Buttons"), "Scripts", "Macros", T("Luz", "Light"),
                               T("Energia", "Power")].enumerated()), id: \.offset) { Text($0.element).tag($0.offset) }
            }
            .pickerStyle(.segmented).labelsHidden()
            SettingsCard {
                switch tab {
                case 0: sensor
                case 1: buttons
                case 2: scripts
                case 3: macros
                case 4: light
                default: power
                }
            }
        }
        // Nothing typed or recorded depends on a button: leaving keeps it.
        .onDisappear { keepEverything() }
        .onChange(of: settingsWindow.isVisible) { _, visible in
            if !visible { keepEverything() }
        }
        .onChange(of: tab) { _, _ in keepEverything() }
        .onChange(of: typingSlot) { _, _ in commitScripts() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
            keepEverything()
        }
        .onChange(of: service.store.active) { _, _ in recorder.stop(); scriptText = [:] }
    }

    private func keepEverything() {
        if case .macro(let slot) = recorder.target, !recorder.steps.isEmpty {
            saveMacro(slot)
        } else {
            recorder.stop()
        }
        commitScripts()
    }

    private func saveMacro(_ slot: Int) {
        let steps = recorder.finish()
        guard !steps.isEmpty else { return }
        var p = service.profile
        let old = p.macros.first { $0.slot == slot }
        p.macros.removeAll { $0.slot == slot }
        p.macros.append(.init(slot: slot, name: "Macro", steps: steps, mode: old?.mode ?? .times(1)))
        p.buttons[slot] = .macro
        service.update(p)
    }

    private func commitScripts() {
        for (slot, typed) in scriptText
        where !typed.command.trimmingCharacters(in: .whitespaces).isEmpty {
            let saved = service.profile.scripts.first { $0.slot == slot }
            if saved?.label != typed.label || saved?.command != typed.command {
                service.bind(slot: slot, label: typed.label, command: typed.command)
            }
        }
    }

    /// A binding that stores the edit and sends it shortly after.
    private func edit<V>(_ path: WritableKeyPath<DeluxProfile, V>) -> Binding<V> {
        Binding(get: { service.profile[keyPath: path] }, set: { value in
            var p = service.profile
            p[keyPath: path] = value
            service.update(p)
        })
    }

    @ViewBuilder private var header: some View {
        let status = service.status
        HStack {
            Text(status.connection == .absent ? T("Mouse não conectado", "Mouse not connected")
                 : status.connection == .asleep ? T("Mouse dormindo — bateria ", "Mouse asleep — battery ") + service.batteryText
                 : (status.wired ? T("Cabo", "Cable") : T("Receptor", "Receiver")) + " — " + T("bateria ", "battery ") + service.batteryText)
            if service.sending { ProgressView().controlSize(.small) }
            Spacer()
            Picker(T("Perfil", "Profile"), selection: Binding(get: { service.store.active }, set: { keepEverything(); service.select($0) })) {
                ForEach(service.store.profiles, id: \.name) { Text($0.name).tag($0.name) }
            }
            .frame(width: 220)
            Button(T("Apagar", "Delete")) { service.deleteActiveProfile() }.disabled(service.store.profiles.count < 2)
        }
        HStack {
            TextField(T("Nome de um novo perfil", "New profile name"), text: $newName).frame(width: 220)
            Button(T("Criar cópia", "Duplicate")) { keepEverything(); service.createProfile(newName); newName = "" }.disabled(newName.isEmpty)
            Spacer()
        }
        if let message = service.message { Text(message).font(.caption).foregroundStyle(.orange) }
        if !service.adopted {
            HStack {
                Text(T("O mouse não informa o que está gravado nele. Enviar substitui tudo pelo perfil abaixo.",
                       "The mouse cannot be read. Sending replaces everything on it with the profile below."))
                    .font(.caption)
                Button(T("Enviar perfil ao mouse", "Send profile to mouse")) { service.applyAll() }
                    .disabled(!service.canWrite)
            }
        } else if !service.pending.isEmpty, !service.sending {
            Text(T("Alterações aguardando o mouse acordar.", "Changes waiting for the mouse to wake.")).font(.caption)
        }
    }

    @ViewBuilder private var sensor: some View {
        DeluxBlock(T("Estágios de DPI", "DPI stages")) {
            ForEach(0..<8, id: \.self) { i in
                HStack {
                    Toggle("\(i + 1)", isOn: Binding(get: { service.profile.stages[i].enabled }, set: { on in
                        var p = service.profile
                        p.stages[i].enabled = on
                        guard let first = p.stages.firstIndex(where: \.enabled) else { return }
                        if !p.stages[p.currentStage - 1].enabled { p.currentStage = first + 1 }
                        service.update(p)
                    }))
                    .frame(width: 50)
                    TextField("DPI", value: Binding(get: { service.profile.stages[i].dpi }, set: { value in
                        edit(\.stages[i].dpi).wrappedValue = min(max((min(value, 26000) + 25) / 50 * 50, 50), 26000)
                    }), format: .number.grouping(.never))
                    .labelsHidden().frame(width: 80)
                    ColorPicker("", selection: color(edit(\.stages[i].color)), supportsOpacity: false).labelsHidden()
                    Spacer()
                    Button(service.profile.currentStage == i + 1 ? T("Atual", "Current") : T("Usar", "Use")) {
                        edit(\.currentStage).wrappedValue = i + 1
                    }
                    .disabled(!service.profile.stages[i].enabled || service.profile.currentStage == i + 1)
                }
            }
        }
        DeluxBlock("Sensor") {
            Picker("Polling rate", selection: edit(\.polling)) {
                ForEach(DeluxProfile.pollingRates, id: \.self) { Text("\($0) Hz").tag($0) }
            }
            if service.status.wired, service.profile.polling > 1000 {
                Text(T("No cabo o mouse fica em 1000 Hz.", "Over the cable the mouse stays at 1000 Hz.")).font(.caption)
            }
            Picker(T("Distância de levantamento", "Lift-off distance"), selection: edit(\.lod)) {
                Text("1 mm").tag(0)
                Text("2 mm").tag(1)
            }
            Toggle("Ripple control", isOn: edit(\.ripple))
            Toggle("Angle snapping", isOn: edit(\.angleSnap))
            Toggle("Motion sync", isOn: edit(\.motionSync))
        }
    }

    private func color(_ binding: Binding<[UInt8]>) -> Binding<Color> {
        Binding(get: {
            let c = binding.wrappedValue
            return Color(.sRGB, red: Double(c[0]) / 255, green: Double(c[1]) / 255, blue: Double(c[2]) / 255)
        }, set: { new in
            guard let c = NSColor(new).usingColorSpace(.sRGB) else { return }
            let value = [c.redComponent, c.greenComponent, c.blueComponent].map { UInt8(min(max($0 * 255, 0), 255).rounded()) }
            if value != binding.wrappedValue { binding.wrappedValue = value }
        })
    }

    @ViewBuilder private var buttons: some View {
        DeluxBlock(T("Função de cada botão (gravada no mouse)", "Button functions (stored in the mouse)")) {
            ForEach([1, 2, 3, 6, 7, 16, 17], id: \.self) { slot in
                let current = service.profile.buttons[slot]
                if service.profile.scripts.contains(where: { $0.slot == slot }) {
                    LabeledContent(slotName(slot), value: T("Script (aba Scripts)", "Script (Scripts tab)"))
                } else if current == .macro {
                    LabeledContent(slotName(slot), value: T("Macro (aba Macros)", "Macro (Macros tab)"))
                } else {
                    HStack {
                        Picker(slotName(slot), selection: edit(\.buttons[slot])) {
                            if !actions.contains(where: { $0.1 == current }) {
                                Text(current.code == 0x11 ? shortcutName(current) : T("Outro", "Other")).tag(current)
                            }
                            ForEach(actions, id: \.1) { Text($0.0).tag($0.1) }
                        }
                        Button(recorder.target == .shortcut(slot) ? T("Pressione…", "Press…") : T("Gravar", "Record")) {
                            recorder.start(.shortcut(slot)) { edit(\.buttons[slot]).wrappedValue = $0 }
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder private var scripts: some View {
        ForEach(DeluxProfile.assignableSlots, id: \.self) { slot in
            if service.profile.buttons[slot] == .macro {
                LabeledContent(slotName(slot), value: T("Macro (aba Macros)", "Macro (Macros tab)"))
            } else {
                scriptFields(slot)
            }
        }
        Text(T("O que você digitar é salvo ao sair do campo.", "What you type is saved when you leave the field."))
            .font(.caption)
        recentRuns
    }

    private func scriptFields(_ slot: Int) -> some View {
        let saved = service.profile.scripts.first { $0.slot == slot }
        let typed = Binding(get: { scriptText[slot] ?? (saved?.label ?? "", saved?.command ?? "") },
                            set: { scriptText[slot] = $0 })
        return DeluxBlock(slotName(slot)) {
            TextField(T("Nome", "Name"), text: typed.label)
                .focused($typingSlot, equals: slot)
            TextField(T("Comando (ex.: open -a Calculator)", "Command (e.g. open -a Calculator)"), text: typed.command)
                .focused($typingSlot, equals: slot)
                .onSubmit { commitScripts() }
            HStack {
                Button(saved == nil ? T("Atribuir", "Assign") : T("Salvar", "Save")) {
                    service.bind(slot: slot, label: typed.wrappedValue.label, command: typed.wrappedValue.command)
                }
                .disabled(typed.wrappedValue.command.isEmpty)
                if saved != nil {
                    Button(T("Remover", "Remove")) { scriptText[slot] = nil; service.unbind(slot: slot) }
                }
            }
        }
    }

    private var recentRuns: some View {
        DeluxBlock(T("Últimas execuções", "Recent runs")) {
            if service.runs.isEmpty { Text(T("Nenhuma ainda.", "None yet.")) }
            ForEach(service.runs.prefix(8)) { run in
                VStack(alignment: .leading) {
                    Text("\(run.started.formatted(date: .omitted, time: .standard)) — \(run.label): "
                         + (run.exit.map { $0 == 0 ? "ok" : "\($0)" } ?? "…"))
                    if !run.output.isEmpty {
                        Text(run.output.suffix(500)).font(.caption.monospaced()).textSelection(.enabled)
                    }
                }
            }
        }
    }

    @ViewBuilder private var macros: some View {
        Text(T("A macro fica gravada no mouse e funciona sem o app. Até 46 ações.",
               "A macro is stored in the mouse and works without the app. Up to 46 actions.")).font(.caption)
        ForEach(DeluxProfile.assignableSlots, id: \.self) { slot in
            DeluxBlock(slotName(slot)) { macro(slot) }
        }
    }

    @ViewBuilder private func macro(_ slot: Int) -> some View {
        if service.profile.scripts.contains(where: { $0.slot == slot }) {
            Text(T("Este botão tem um script.", "This button has a script."))
        } else if recorder.target == .macro(slot) {
            Text(recorder.steps.isEmpty ? T("Pressione as teclas da macro", "Press the macro's keys")
                 : recorder.steps.map { ($0.down ? "↓" : "↑") + codeName($0.code) }.joined(separator: "  "))
            HStack {
                Button(T("Parar e salvar", "Stop and save")) { saveMacro(slot) }
                Button(T("Cancelar", "Cancel")) { recorder.stop() }
            }
        } else if let index = service.profile.macros.firstIndex(where: { $0.slot == slot }) {
            let saved = service.profile.macros[index]
            Text(saved.steps.map { ($0.down ? "↓" : "↑") + codeName($0.code) + " \($0.delayMs)ms" }.joined(separator: "  "))
                .font(.caption.monospaced())
            Picker(T("Repetição", "Repeat"), selection: Binding(
                get: { service.profile.macros.first { $0.slot == slot }?.mode ?? .times(1) },
                set: { mode in
                    var p = service.profile
                    if let i = p.macros.firstIndex(where: { $0.slot == slot }) { p.macros[i].mode = mode }
                    service.update(p)
                })) {
                if case .times(let n) = saved.mode, ![1, 2, 3, 5, 10].contains(n) { Text("\(n)×").tag(saved.mode) }
                ForEach([1, 2, 3, 5, 10], id: \.self) { Text("\($0)×").tag(DeluxRepeat.times($0)) }
                Text(T("Enquanto segura", "While held")).tag(DeluxRepeat.whileHeld)
                Text(T("Até apertar uma tecla", "Until a key is pressed")).tag(DeluxRepeat.untilKeyPressed)
            }
            HStack {
                Button(T("Regravar", "Record again")) { recorder.start(.macro(slot)) }
                Button(T("Remover", "Remove")) {
                    var p = service.profile
                    p.macros.removeAll { $0.slot == slot }
                    p.buttons[slot] = DeluxProfile.factoryButtons[slot]
                    service.update(p)
                }
            }
        } else {
            Button(T("Gravar macro…", "Record macro…")) { recorder.start(.macro(slot)) }
        }
    }

    @ViewBuilder private var light: some View {
        let modes = [T("Desligada", "Off"), T("Estática", "Static"), T("Respiração", "Breathing"), "Neon",
                     T("Respiração colorida", "Colour breathing"), T("Estática colorida", "Colour static"),
                     T("Respiração mista", "Mixed breathing"), T("Onda arco-íris", "Rainbow wave"),
                     T("Relâmpago", "Lightning"), T("Estática mista", "Mixed static"), T("Letreiro", "Marquee"),
                     T("Letreiro 2", "Marquee 2")]
        Picker(T("Modo", "Mode"), selection: edit(\.lightMode)) {
            ForEach(0..<modes.count, id: \.self) { Text(modes[$0]).tag($0) }
        }
        Toggle(T("Acompanhar a cor do estágio de DPI", "Follow the DPI stage colour"), isOn: edit(\.lightFollowsDPI))
        ColorPicker(T("Cor", "Colour"), selection: color(edit(\.color)), supportsOpacity: false)
            .disabled(service.profile.lightFollowsDPI)
        Stepper(T("Brilho: ", "Brightness: ") + "\(service.profile.brightness)", value: edit(\.brightness), in: 1...8)
        Stepper(T("Velocidade: ", "Speed: ") + "\(service.profile.breathSpeed)", value: edit(\.breathSpeed), in: 4...8)
    }

    @ViewBuilder private var power: some View {
        Stepper(T("Dormir após (min): ", "Sleep after (min): ") + "\(service.profile.sleepMinutes)",
                value: edit(\.sleepMinutes), in: 1...20)
        Stepper("Debounce (ms): \(service.profile.debounceMs)", value: edit(\.debounceMs), in: 2...50, step: 2)
        Stepper(T("Avisar bateria abaixo de: ", "Warn below: ") + "\(service.store.lowBattery)%",
                value: Binding(get: { service.store.lowBattery }, set: { service.setLowBattery($0) }), in: 5...100, step: 5)
        Button(T("Restaurar padrão de fábrica…", "Restore factory settings…"), role: .destructive) { confirmingReset = true }
            .disabled(!service.adopted || service.sending || !service.canWrite)
            .confirmationDialog(T("Substituir DPI, botões, luz e energia do mouse pelo padrão de fábrica?",
                                  "Replace the mouse's DPI, buttons, light and power with factory settings?"),
                                isPresented: $confirmingReset) {
                Button(T("Restaurar", "Restore"), role: .destructive) { service.factoryReset() }
            }
    }
}
