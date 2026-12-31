// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Carbon.HIToolbox
import Foundation

/// Fork addition: Escape, shared by the dictation and the black screen. macOS
/// registers a combination once per app, so two owners of the same key would
/// leave the second one deaf. Main thread only.
enum ForkEscapeKey {
    private static let hotkey = QuickToolHotkey(id: 91)
    private static var holders: [String: () -> Void] = [:]
    private static var captureObserver: NSObjectProtocol?

    static func hold(_ name: String, action: @escaping () -> Void) {
        holders[name] = action
        hotkey.onPress = { for action in Array(holders.values) { action() } }
        if captureObserver == nil {
            // Recording a shortcut drops every hotkey of the app.
            captureObserver = NotificationCenter.default.addObserver(
                forName: Notification.Name("VorssaintShortcutCaptureEnded"), object: nil, queue: .main
            ) { _ in sync() }
        }
        sync()
    }

    static func release(_ name: String) {
        holders[name] = nil
        sync()
    }

    private static func sync() {
        hotkey.sync(enabled: !holders.isEmpty,
                    shortcut: GlobalShortcut(keyCode: Int64(kVK_Escape), modifiers: []),
                    storageKey: "forkEscape")
    }
}
