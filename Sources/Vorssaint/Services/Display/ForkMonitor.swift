// SPDX-License-Identifier: GPL-3.0-or-later
import AppKit
import Combine

/// Fork: the monitor features that need to watch something while the app runs.
/// Ideas from Crisp (MIT), written for this app.
@MainActor
final class ForkMonitor: ObservableObject {
    static let shared = ForkMonitor()

    enum Link: String { case off, all, followBuiltIn }
    static let linkKey = "forkBrightnessLink"
    static let notchKey = "forkHideNotch"
    static let edgeKey = "forkEdgeCrossing"
    static let dockedKey = "forkBuiltInOffWhenDocked"
    static let keepOffKey = "forkKeepDisplaysOff"
    static let offListKey = "forkDisplaysOff"
    static let volumeAllKey = "forkVolumeAll"
    static let volumeKeys = ["forkVolumeUp", "forkVolumeDown", "forkVolumeMute"]

    private var levels: [CGDirectDisplayID: Double] = [:]
    private var displaysWatch: AnyCancellable?
    private var mouse: Any?
    private var notchWindows: [NSWindow] = []
    private var notchFrames: [NSRect] = []
    /// Whether an external screen was there when docking was last decided.
    private var docked: Bool?
    private var turnedPanelOff = false
    private var known: Set<String> = []
    private var started = false
    private var ready = false
    private var attemptedOff = Set<String>()
    private var applyingPreset = false

    func presetStarted() { applyingPreset = true }

    func presetFinished() {
        applyingPreset = false
        // Ignore queued publications from applying individual brightness levels.
        let displays = BrightnessService.shared.displays
        levels = Dictionary(displays.filter(\.isActive).map { ($0.id, $0.brightness) },
                            uniquingKeysWith: { $1 })
        docked = hasExternal
    }
    private let volumeHotkeys = (0..<3).map { QuickToolHotkey(id: 0xCA00_0000 + UInt32($0)) }
    private var presetHotkeys: [QuickToolHotkey] = []

    private var defaults: UserDefaults { .standard }

    func start() {
        guard !started else { return }
        started = true
        ControlSocket.serve { words in MainActor.assumeIsolated { MonitorCommand.run(words) } }
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                               object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { ForkMonitor.shared.screensChanged() }
        }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification,
                                                          object: nil, queue: .main) { _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) { MonitorMemory.restoreScreens() }
        }
        // Recording a shortcut drops every hotkey of the app.
        NotificationCenter.default.addObserver(forName: Notification.Name("VorssaintShortcutCaptureEnded"),
                                               object: nil, queue: .main) { _ in
            MainActor.assumeIsolated {
                ForkMonitor.shared.syncVolumeHotkeys()
                ForkMonitor.shared.syncPresetHotkeys()
            }
        }
        displaysWatch = BrightnessService.shared.$displays.receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                MainActor.assumeIsolated { self?.displaysPublished() }
            }
        sync()
        // The brightness routes and the screen list need a moment at launch.
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [self] in
            MonitorMemory.restoreVirtualScreens()
            known = Set(MonitorControl.screens().map(\.uuid))
            MonitorMemory.restoreScreens()
            ready = true
            disconnectRemembered()
            screensChanged()
            syncDocked()
        }
    }

    /// What was published may be older than what is true now, and acting on
    /// an old level would push a slider back while it is being dragged.
    private func displaysPublished() {
        let displays = BrightnessService.shared.displays
        guard !applyingPreset else { return }
        disconnectRemembered()
        follow(displays)
        syncDocked()
    }

    /// Switches screens off, or none of them when that would leave no real
    /// screen lit. The service checks each one again before it acts.
    @discardableResult
    static func turnOff(_ wanted: [BrightnessDisplay]) -> Bool {
        let service = BrightnessService.shared
        let lit = Set(service.displays.filter(\.isActive).map(\.id))
            .intersection(service.drawableDisplays).subtracting(service.pendingDisplayIDs)
        let allowed = ForkMonitorRules.mayTurnOff(wanted.map(\.id), lit: lit,
                                                  virtual: Set(VirtualScreens.shared.items.map(\.id)))
        guard allowed.count == wanted.count, wanted.allSatisfy(service.canToggleDisplay) else { return false }
        wanted.forEach(service.toggleDisplay)
        return true
    }

    /// Applies the current settings.
    func sync() {
        syncVolumeHotkeys()
        syncPresetHotkeys()
        syncNotch()
        if let mouse { NSEvent.removeMonitor(mouse); self.mouse = nil }
        if defaults.bool(forKey: Self.edgeKey) {
            mouse = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged]) { event in
                var count: UInt32 = 0
                var ids = [CGDirectDisplayID](repeating: 0, count: 16)
                guard let point = event.cgEvent?.location,
                      CGGetActiveDisplayList(16, &ids, &count) == .success, count > 1,
                      let target = ForkMonitorRules.crossing(
                          point: point, deltaX: event.deltaX,
                          screens: ids.prefix(Int(count)).map { CGDisplayBounds($0) }) else { return }
                CGWarpMouseCursorPosition(target)
                // Ends the pause macOS puts on the mouse after a warp.
                CGAssociateMouseAndMouseCursorPosition(1)
            }
        }
    }

    // MARK: - Linked brightness

    private func follow(_ displays: [BrightnessDisplay]) {
        let previous = levels
        // A small step is not acted on yet, so the level it started from
        // stays: a slow drag adds up instead of getting lost.
        levels = Dictionary(displays.filter(\.isActive).map { display in
            guard let before = previous[display.id], abs(before - display.brightness) <= Self.step
            else { return (display.id, display.brightness) }
            return (display.id, before)
        }, uniquingKeysWith: { $1 })
        let link = Link(rawValue: defaults.string(forKey: Self.linkKey) ?? "") ?? .off
        guard ready, link != .off else { return }
        let changed = displays.first { display in
            guard display.isActive, link == .all || display.isBuiltIn, let before = previous[display.id] else { return false }
            return abs(before - display.brightness) > Self.step
        }
        guard let source = changed else { return }
        for display in displays where display.id != source.id && display.isActive && display.method != nil
            && abs(display.brightness - source.brightness) > Self.step {
            BrightnessService.shared.setBrightness(source.brightness, for: display.id, announces: false)
        }
        // As they ended up: a level that was refused is not a change to follow.
        for display in BrightnessService.shared.displays where display.isActive {
            levels[display.id] = display.brightness
        }
    }

    /// Above the rounding of a monitor that counts from 0 to 100.
    private static let step = 0.006

    // MARK: - Displays kept off

    func keepOffChanged(_ enabled: Bool) {
        attemptedOff.removeAll()
        let keys = BrightnessService.shared.displays.filter { !$0.isActive }.compactMap(\.nameKey)
        defaults.set(enabled ? keys : [], forKey: Self.offListKey)
    }

    // Discovery and wake can publish transient states. Only a completed
    // transaction changes the choice saved across launches.
    func switched(_ display: BrightnessDisplay, enabled: Bool) {
        guard defaults.bool(forKey: Self.keepOffKey), let key = display.nameKey else { return }
        var off = Set(defaults.stringArray(forKey: Self.offListKey) ?? [])
        if enabled { off.remove(key) } else { off.insert(key) }
        attemptedOff.insert(key)
        defaults.set(Array(off), forKey: Self.offListKey)
    }

    private func disconnectRemembered() {
        guard ready, !applyingPreset, defaults.bool(forKey: Self.keepOffKey) else { return }
        let service = BrightnessService.shared
        let off = Set(defaults.stringArray(forKey: Self.offListKey) ?? [])
        for display in service.displays where display.isActive {
            guard let key = display.nameKey, off.contains(key), !attemptedOff.contains(key),
                  Self.turnOff([display]) else { continue }
            attemptedOff.insert(key)
        }
    }

    private func screensChanged() {
        syncNotch()
        guard ready else { return }
        let now = Set(MonitorControl.screens().map(\.uuid))
        if now != known {
            let added = now.subtracting(known)
            known = now
            guard !added.isEmpty, !applyingPreset else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [self] in
                if !applyingPreset { MonitorMemory.restoreScreens(only: added) }
            }
        }
    }

    // MARK: - Built-in screen while docked

    /// Acts when an external screen comes or goes, never in between, so a
    /// panel the person switched back on stays on.
    private var hasExternal: Bool {
        let service = BrightnessService.shared
        let virtual = Set(VirtualScreens.shared.items.map(\.id))
        return service.displays.contains {
            !$0.isBuiltIn && $0.isActive && service.drawableDisplays.contains($0.id)
                && !service.pendingDisplayIDs.contains($0.id) && !virtual.contains($0.id)
        }
    }

    private func syncDocked() {
        guard ready, !applyingPreset else { return }
        guard defaults.bool(forKey: Self.dockedKey) else { bringPanelBack(); return }
        let service = BrightnessService.shared
        let external = hasExternal
        if !external { bringPanelBack() }
        guard external != docked, let panel = service.displays.first(where: \.isBuiltIn) else { return }
        if external, panel.isActive {
            // Not settled yet: the next publish asks again.
            guard Self.turnOff([panel]) else { return }
            turnedPanelOff = true
        }
        docked = external
    }

    /// The option was switched on or off.
    func dockedOptionChanged() {
        docked = nil
        if defaults.bool(forKey: Self.dockedKey) { syncDocked() } else { bringPanelBack() }
    }

    private func bringPanelBack() {
        let service = BrightnessService.shared
        guard turnedPanelOff, let panel = service.displays.first(where: \.isBuiltIn) else { return }
        guard !service.pendingDisplayIDs.contains(panel.id) else { return }
        if !panel.isActive {
            guard service.canToggleDisplay(panel) else { return }
            service.toggleDisplay(panel)
        }
        turnedPanelOff = false
    }

    // MARK: - Notch

    /// A black strip behind the menu bar of a screen with a notch.
    private func syncNotch() {
        let wanted = !defaults.bool(forKey: Self.notchKey) ? []
            : NSScreen.screens.filter { $0.safeAreaInsets.top > 0 }.map { screen in
                NSRect(x: screen.frame.minX, y: screen.frame.maxY - screen.safeAreaInsets.top,
                       width: screen.frame.width, height: screen.safeAreaInsets.top)
            }
        // HDR and brightness changes notify too, many times over.
        guard wanted != notchFrames else { return }
        notchFrames = wanted
        notchWindows.forEach { $0.orderOut(nil) }
        notchWindows = []
        for frame in wanted {
            let window = NSWindow(contentRect: frame,
                                  styleMask: .borderless, backing: .buffered, defer: false)
            window.backgroundColor = .black
            window.ignoresMouseEvents = true
            window.isReleasedWhenClosed = false
            window.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue - 1)
            window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
            window.orderFrontRegardless()
            notchWindows.append(window)
        }
    }

    // MARK: - Hotkeys

    private func syncVolumeHotkeys() {
        let actions = ["+6", "-6", "mute"]
        for (index, hotkey) in volumeHotkeys.enumerated() {
            let stored = defaults.string(forKey: Self.volumeKeys[index]) ?? ""
            let shortcut = GlobalShortcut(storageValue: stored)
            hotkey.onPress = {
                MainActor.assumeIsolated {
                    let all = UserDefaults.standard.bool(forKey: Self.volumeAllKey)
                    let target = all ? "all"
                        : BrightnessService.shared.displays.first { $0.audio != nil }.map(\.label) ?? "main"
                    _ = MonitorCommand.run(["volume", target, actions[index]])
                }
            }
            hotkey.sync(enabled: shortcut != nil,
                        shortcut: shortcut ?? GlobalShortcut(keyCode: 0, modifiers: []),
                        storageKey: Self.volumeKeys[index])
        }
    }

    private func syncPresetHotkeys() {
        presetHotkeys.forEach {
            $0.sync(enabled: false, shortcut: GlobalShortcut(keyCode: 0, modifiers: []), storageKey: "forkPreset")
        }
        presetHotkeys = MonitorPreset.all().enumerated().compactMap { index, preset in
            guard let shortcut = preset.shortcut.flatMap(GlobalShortcut.init(storageValue:)) else { return nil }
            let hotkey = QuickToolHotkey(id: 0xCA01_0000 + UInt32(index))
            hotkey.onPress = { MainActor.assumeIsolated { preset.apply() } }
            hotkey.sync(enabled: true, shortcut: shortcut, storageKey: "forkPreset.\(preset.id)")
            return hotkey
        }
    }

    // MARK: - macOS automatic brightness

    private typealias AmbientGet = @convention(c) (CGDirectDisplayID) -> Bool
    private typealias AmbientSet = @convention(c) (CGDirectDisplayID, Bool) -> Int32
    private typealias AmbientHas = @convention(c) (CGDirectDisplayID) -> Bool

    private static func services<T>(_ name: String) -> T? {
        guard let handle = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices",
                                  RTLD_LAZY), let pointer = dlsym(handle, name) else { return nil }
        return unsafeBitCast(pointer, to: T.self)
    }

    /// Nil when the screen has no ambient light sensor behind it.
    static func ambient(_ id: CGDirectDisplayID) -> Bool? {
        guard let has: AmbientHas = services("DisplayServicesHasAmbientLightCompensation"), has(id),
              let get: @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Bool>) -> Int32 =
                  services("DisplayServicesAmbientLightCompensationEnabled") else { return nil }
        var on = false
        return get(id, &on) == 0 ? on : nil
    }

    static func setAmbient(_ on: Bool, for id: CGDirectDisplayID) {
        let set: AmbientSet? = services("DisplayServicesEnableAmbientLightCompensation")
        _ = set?(id, on)
    }
}
