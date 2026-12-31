// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import Carbon.HIToolbox

/// Fork addition: one more press below the lowest brightness turns a screen
/// completely black, and raising it brings the picture back.
///
/// The picture is zeroed in the gamma table, so windows and the pointer go
/// black too and nothing is moved or closed. macOS drops the table when the
/// process ends, so a crash cannot leave a screen dark.
final class ScreenBlackout {
    static let shared = ScreenBlackout()

    private var tables: [CGDirectDisplayID: (red: [CGGammaValue], green: [CGGammaValue],
                                            blue: [CGGammaValue])] = [:]
    private let escape = QuickToolHotkey(id: 92)
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []

    /// True when the press belongs to the blackout and must go no further.
    /// Main thread only.
    func handle(increase: Bool, isRepeat: Bool, level: Double?, display: CGDirectDisplayID) -> Bool {
        guard UserDefaults.standard.bool(forKey: DefaultsKey.screenBlackoutEnabled) else { return false }
        switch ScreenBlackoutRule.action(increase: increase, isRepeat: isRepeat, level: level,
                           isBlack: tables[display] != nil) {
        case .pass: return false
        case .swallow: return true
        case .blackOut: return blackOut(display)
        case .restore:
            restore(display)
            return true
        }
    }

    private func blackOut(_ display: CGDirectDisplayID) -> Bool {
        let capacity = CGDisplayGammaTableCapacity(display)
        var red = [CGGammaValue](repeating: 0, count: Int(capacity))
        var green = red, blue = red
        var count: UInt32 = 0
        guard capacity > 0,
              CGGetDisplayTransferByTable(display, capacity, &red, &green, &blue, &count) == .success,
              CGSetDisplayTransferByFormula(display, 0, 0, 1, 0, 0, 1, 0, 0, 1) == .success
        else { return false }
        tables[display] = (Array(red.prefix(Int(count))), Array(green.prefix(Int(count))),
                           Array(blue.prefix(Int(count))))
        watch()
        return true
    }

    private func restore(_ display: CGDirectDisplayID) {
        guard let table = tables.removeValue(forKey: display) else { return }
        CGSetDisplayTransferByTable(display, UInt32(table.red.count), table.red, table.green, table.blue)
        if tables.isEmpty { unwatch() }
    }

    func restoreAll() {
        for display in Array(tables.keys) { restore(display) }
    }

    // Escape, sleep, wake, a session switch or a changed set of screens all
    // bring the picture back: a dark screen must never be a trap.
    private func watch() {
        guard observers.isEmpty else { return }
        escape.onPress = { [weak self] in self?.restoreAll() }
        escape.sync(enabled: true, shortcut: GlobalShortcut(keyCode: Int64(kVK_Escape), modifiers: []),
                    storageKey: "screenBlackoutEscape")
        let workspace = NSWorkspace.shared.notificationCenter
        let sources: [(NotificationCenter, Notification.Name)] = [
            (.default, NSApplication.didChangeScreenParametersNotification),
            (workspace, NSWorkspace.willSleepNotification),
            (workspace, NSWorkspace.didWakeNotification),
            (workspace, NSWorkspace.screensDidWakeNotification),
            (workspace, NSWorkspace.sessionDidResignActiveNotification),
        ]
        observers = sources.map { center, name in
            (center, center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.restoreAll()
            })
        }
    }

    private func unwatch() {
        escape.unregister()
        for (center, observer) in observers { center.removeObserver(observer) }
        observers = []
    }
}
