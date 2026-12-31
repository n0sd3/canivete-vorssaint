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
    private var known: Set<String> = []
    private var started = false
    private var ready = false
    private let volumeHotkeys = (0..<3).map { QuickToolHotkey(id: UInt32(300 + $0)) }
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
        displaysWatch = BrightnessService.shared.$displays.receive(on: DispatchQueue.main)
            .sink { [weak self] displays in
                MainActor.assumeIsolated { self?.follow(displays) }
            }
        sync()
        // The brightness routes and the screen list need a moment at launch.
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [self] in
            MonitorMemory.restoreVirtualScreens()
            MonitorMemory.restoreScreens()
            disconnectRemembered()
            ready = true
            screensChanged()
        }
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
                CGEventSource(stateID: .combinedSessionState)?.localEventsSuppressionInterval = 0
                CGWarpMouseCursorPosition(target)
            }
        }
    }

    // MARK: - Linked brightness

    private func follow(_ displays: [BrightnessDisplay]) {
        rememberOff(displays)
        let previous = levels
        levels = Dictionary(displays.filter(\.isActive).map { ($0.id, $0.brightness) },
                            uniquingKeysWith: { $1 })
        let link = Link(rawValue: defaults.string(forKey: Self.linkKey) ?? "") ?? .off
        guard ready, link != .off else { return }
        let changed = displays.first { display in
            guard link == .all || display.isBuiltIn, let before = previous[display.id] else { return false }
            return abs(before - display.brightness) > 0.004
        }
        guard let source = changed else { return }
        for display in displays where display.id != source.id && display.isActive && display.method != nil
            && abs(display.brightness - source.brightness) > 0.004 {
            levels[display.id] = source.brightness
            BrightnessService.shared.setBrightness(source.brightness, for: display.id, announces: false)
        }
    }

    // MARK: - Displays kept off

    private func rememberOff(_ displays: [BrightnessDisplay]) {
        guard ready, defaults.bool(forKey: Self.keepOffKey) else { return }
        var off = Set(defaults.stringArray(forKey: Self.offListKey) ?? [])
        for display in displays {
            guard let key = display.nameKey else { continue }
            if display.isActive { off.remove(key) } else { off.insert(key) }
        }
        defaults.set(Array(off), forKey: Self.offListKey)
    }

    private func disconnectRemembered() {
        guard defaults.bool(forKey: Self.keepOffKey) else { return }
        let off = Set(defaults.stringArray(forKey: Self.offListKey) ?? [])
        for display in BrightnessService.shared.displays
        where display.isActive && display.nameKey.map(off.contains) == true
            && BrightnessService.shared.canToggleDisplay(display) {
            BrightnessService.shared.toggleDisplay(display)
        }
    }

    private func screensChanged() {
        syncNotch()
        guard ready else { return }
        let now = Set(MonitorControl.screens().map(\.uuid))
        if now != known {
            known = now
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { MonitorMemory.restoreScreens() }
        }
        guard defaults.bool(forKey: Self.dockedKey) else { return }
        let service = BrightnessService.shared
        let external = service.displays.contains { !$0.isBuiltIn && $0.isActive }
        if let panel = service.displays.first(where: \.isBuiltIn), panel.isActive == external,
           service.canToggleDisplay(panel) {
            service.toggleDisplay(panel)
        }
    }

    // MARK: - Notch

    /// A black strip behind the menu bar of a screen with a notch.
    private func syncNotch() {
        notchWindows.forEach { $0.orderOut(nil) }
        notchWindows = []
        guard defaults.bool(forKey: Self.notchKey) else { return }
        for screen in NSScreen.screens where screen.safeAreaInsets.top > 0 {
            let height = screen.safeAreaInsets.top
            let window = NSWindow(contentRect: NSRect(x: screen.frame.minX, y: screen.frame.maxY - height,
                                                      width: screen.frame.width, height: height),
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
            let hotkey = QuickToolHotkey(id: UInt32(320 + index))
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
