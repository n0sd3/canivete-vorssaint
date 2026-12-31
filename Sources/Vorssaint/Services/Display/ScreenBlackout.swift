// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import Combine

/// Fork addition: one more press below the lowest brightness turns a screen
/// completely black, and raising it brings the picture back.
///
/// The picture is zeroed in the gamma table, so windows and the pointer go
/// black too and nothing is moved or closed. macOS drops the table when the
/// process ends, so a crash cannot leave a screen dark.
final class ScreenBlackout {
    static let shared = ScreenBlackout()

    private struct Saved {
        let red, green, blue: [CGGammaValue]
        let fingerprint: String
        /// The lowest level published since the screen went black. Anything
        /// above it means the brightness was raised some other way.
        var level = Double.infinity
    }

    private var saved: [CGDirectDisplayID: Saved] = [:]
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private var levels: AnyCancellable?
    private var layout: [CGDirectDisplayID: CGRect] = [:]

    /// True when the press belongs to the blackout and must go no further.
    /// Main thread only.
    func handle(increase: Bool, isRepeat: Bool, level: Double?, display: CGDirectDisplayID) -> Bool {
        // A screen already black answers even with the option off.
        guard saved[display] != nil || UserDefaults.standard.bool(forKey: DefaultsKey.screenBlackoutEnabled)
        else { return false }
        switch ScreenBlackoutRule.action(increase: increase, isRepeat: isRepeat, level: level,
                           isBlack: saved[display] != nil) {
        case .pass: return false
        case .swallow:
            // The system may have put its own table back meanwhile.
            _ = Self.zero(display)
            return true
        case .blackOut: return blackOut(display)
        case .restore:
            restore(display)
            return true
        }
    }

    private static func zero(_ display: CGDirectDisplayID) -> Bool {
        CGSetDisplayTransferByFormula(display, 0, 0, 1, 0, 0, 1, 0, 0, 1) == .success
    }

    private static func fingerprint(_ id: CGDirectDisplayID) -> String {
        "\(CGDisplayVendorNumber(id)):\(CGDisplayModelNumber(id)):\(CGDisplaySerialNumber(id))"
    }

    private static func currentLayout() -> [CGDirectDisplayID: CGRect] {
        var ids = [CGDirectDisplayID](repeating: 0, count: 32)
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(32, &ids, &count) == .success else { return [:] }
        return Dictionary(ids.prefix(Int(count)).map { ($0, CGDisplayBounds($0)) }, uniquingKeysWith: { $1 })
    }

    private func blackOut(_ display: CGDirectDisplayID) -> Bool {
        let capacity = CGDisplayGammaTableCapacity(display)
        var red = [CGGammaValue](repeating: 0, count: Int(capacity))
        var green = red, blue = red
        var count: UInt32 = 0
        guard capacity > 0,
              CGGetDisplayTransferByTable(display, capacity, &red, &green, &blue, &count) == .success,
              // Dimmed in software, the lowest level is black already. Saving
              // that table would make restoring it another black screen.
              ScreenBlackoutRule.showsPicture(red.prefix(Int(count)), green.prefix(Int(count)),
                                              blue.prefix(Int(count))),
              Self.zero(display)
        else { return false }
        saved[display] = Saved(red: Array(red.prefix(Int(count))), green: Array(green.prefix(Int(count))),
                               blue: Array(blue.prefix(Int(count))), fingerprint: Self.fingerprint(display))
        // Only the first display receives an immediate value from the subscription.
        if let current = BrightnessService.shared.displays.first(where: { $0.id == display }) {
            saved[display]?.level = current.brightness
        }
        watch()
        return true
    }

    private func restore(_ display: CGDirectDisplayID) {
        guard let table = saved.removeValue(forKey: display) else { return }
        // A number handed to another monitor gets none of this one's colours.
        if table.fingerprint == Self.fingerprint(display),
           CGSetDisplayTransferByTable(display, UInt32(table.red.count), table.red, table.green,
                                       table.blue) != .success {
            CGSetDisplayTransferByFormula(display, 0, 1, 1, 0, 1, 1, 0, 1, 1)
        }
        if saved.isEmpty { unwatch() }
    }

    func restoreAll() {
        for display in Array(saved.keys) { restore(display) }
    }

    // Escape, sleep, wake, a locked screen, a session switch or a changed set
    // of screens all bring the picture back: a dark screen must never be a trap.
    private func watch() {
        guard observers.isEmpty else { return }
        ForkEscapeKey.hold("blackout") { [weak self] in self?.restoreAll() }
        layout = Self.currentLayout()
        let workspace = NSWorkspace.shared.notificationCenter
        let sources: [(NotificationCenter, Notification.Name)] = [
            (workspace, NSWorkspace.willSleepNotification),
            (workspace, NSWorkspace.didWakeNotification),
            (workspace, NSWorkspace.screensDidWakeNotification),
            (workspace, NSWorkspace.sessionDidResignActiveNotification),
            (DistributedNotificationCenter.default(), Notification.Name("com.apple.screenIsLocked")),
        ]
        observers = sources.map { center, name in
            (center, center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.restoreAll()
            })
        }
        // Also posted in storms by HDR ramps that change nothing.
        observers.append((.default, NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
                guard let self, Self.currentLayout() != self.layout else { return }
                self.restoreAll()
            }))
        levels = BrightnessService.shared.$displays.sink { [weak self] in self?.follow($0) }
    }

    /// A slider, a preset or a lost brightness control ends the blackout too.
    private func follow(_ displays: [BrightnessDisplay]) {
        for (id, table) in saved {
            guard let display = displays.first(where: { $0.id == id }), display.method != nil else {
                restore(id)
                // A scan that ran in the dark found no clean table to dim from.
                DispatchQueue.main.async { BrightnessService.shared.refresh(force: true) }
                continue
            }
            if display.brightness > table.level + 0.001 {
                restore(id)
            } else {
                saved[id]?.level = min(table.level, display.brightness)
            }
        }
    }

    private func unwatch() {
        ForkEscapeKey.release("blackout")
        for (center, observer) in observers { center.removeObserver(observer) }
        observers = []
        levels = nil
    }
}
