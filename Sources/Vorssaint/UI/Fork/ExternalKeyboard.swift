// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import Carbon.HIToolbox
import IOKit.hid
import SwiftUI

/// Fork addition: selects an input source while an external keyboard is
/// connected. It only watches the devices appear; it never opens or reads them.
@MainActor
final class ExternalKeyboardService: ObservableObject {
    static let shared = ExternalKeyboardService()

    struct Keyboard: Identifiable, Equatable {
        let id: String
        let name: String
    }

    @Published private(set) var keyboards: [Keyboard] = []
    @Published private(set) var failed = false

    private var manager: IOHIDManager?
    private var present: Bool?
    private var pending: DispatchWorkItem?
    private var sleeping = false
    private var observers: [NSObjectProtocol] = []

    private var defaults: UserDefaults { .standard }

    /// Follows the device list while the app runs, and applies the settings.
    func sync(reset: Bool = false) {
        if reset { present = nil }
        if !defaults.bool(forKey: DefaultsKey.externalKeyboardEnabled) {
            defaults.removeObject(forKey: DefaultsKey.externalKeyboardPreviousSource)
            failed = false
        }
        if manager == nil {
            let new = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
            IOHIDManagerSetDeviceMatching(new, [kIOHIDDeviceUsagePageKey: kHIDPage_GenericDesktop,
                                                kIOHIDDeviceUsageKey: kHIDUsage_GD_Keyboard] as CFDictionary)
            let changed: IOHIDDeviceCallback = { _, _, _, _ in
                MainActor.assumeIsolated { ExternalKeyboardService.shared.schedule() }
            }
            IOHIDManagerRegisterDeviceMatchingCallback(new, changed, nil)
            IOHIDManagerRegisterDeviceRemovalCallback(new, changed, nil)
            IOHIDManagerScheduleWithRunLoop(new, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
            manager = new
            let center = NSWorkspace.shared.notificationCenter
            observers.append(center.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated {
                    ExternalKeyboardService.shared.sleeping = true
                    ExternalKeyboardService.shared.pending?.cancel()
                }
            })
            observers.append(center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated {
                    ExternalKeyboardService.shared.sleeping = false
                    ExternalKeyboardService.shared.schedule()
                }
            })
        }
        schedule()
    }

    /// A keyboard arrives as several devices; wait for the list to settle.
    private func schedule() {
        pending?.cancel()
        guard !sleeping else { return }
        let work = DispatchWorkItem { MainActor.assumeIsolated { ExternalKeyboardService.shared.apply() } }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: work)
    }

    private func connected() -> [Keyboard] {
        guard let manager, let devices = IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice> else { return [] }
        var found: [String: Keyboard] = [:]
        for device in devices {
            func property(_ key: String) -> Any? { IOHIDDeviceGetProperty(device, key as CFString) }
            let vendor = property(kIOHIDVendorIDKey) as? Int ?? 0
            let product = property(kIOHIDProductIDKey) as? Int ?? 0
            let transport = property(kIOHIDTransportKey) as? String ?? ""
            // The Mac's own keyboard, software keyboards, and the Delux mouse,
            // which announces itself as a keyboard for its macros.
            guard property(kIOHIDBuiltInKey) as? Bool != true, vendor != 0, vendor != 0x1D57,
                  !transport.localizedCaseInsensitiveContains("virtual") else { continue }
            let id = "\(vendor):\(product)"
            let name = property(kIOHIDProductKey) as? String ?? id
            found[id] = Keyboard(id: id, name: name)
        }
        return found.values.sorted { $0.name < $1.name }
    }

    private func apply() {
        keyboards = connected()
        guard defaults.bool(forKey: DefaultsKey.externalKeyboardEnabled) else { present = nil; return }
        let wanted = defaults.string(forKey: DefaultsKey.externalKeyboardDevice) ?? ""
        let now = keyboards.contains { wanted.isEmpty || $0.id == wanted }
        let external = defaults.string(forKey: DefaultsKey.externalKeyboardSource) ?? ""
        let decision = KeyboardAutoInputRule.decide(
            present: now, was: present, external: external,
            back: defaults.string(forKey: DefaultsKey.externalKeyboardReturnSource) ?? "",
            current: InputSourceSelection.currentSourceID(),
            previous: defaults.string(forKey: DefaultsKey.externalKeyboardPreviousSource),
            enabled: Self.sources().map(\.id))
        present = now
        if let select = decision.select {
            failed = !InputSourceSelection.select(sourceID: select)
            if !failed { defaults.set(decision.previous, forKey: DefaultsKey.externalKeyboardPreviousSource) }
        } else {
            defaults.set(decision.previous, forKey: DefaultsKey.externalKeyboardPreviousSource)
        }
    }

    /// The input sources enabled in System Settings, as the menu names them.
    static func sources() -> [Keyboard] {
        InputSourceSelection.selectableInputSources().compactMap { source in
            func string(_ key: CFString) -> String? {
                TISGetInputSourceProperty(source, key).map {
                    Unmanaged<CFString>.fromOpaque($0).takeUnretainedValue() as String
                }
            }
            guard let id = string(kTISPropertyInputSourceID) else { return nil }
            return Keyboard(id: id, name: string(kTISPropertyLocalizedName) ?? id)
        }
    }
}

/// The page in Settings, under the mouse and keyboard group.
struct ExternalKeyboardSettings: View {
    @ObservedObject private var service = ExternalKeyboardService.shared
    @AppStorage(DefaultsKey.externalKeyboardEnabled) private var enabled = false
    @AppStorage(DefaultsKey.externalKeyboardDevice) private var device = ""
    @AppStorage(DefaultsKey.externalKeyboardSource) private var source = ""
    @AppStorage(DefaultsKey.externalKeyboardReturnSource) private var back = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                card.settingsSectionAnchor(.externalKeyboard, cornerRadius: 16)
            }
            .frame(maxWidth: 760)
            .frame(maxWidth: .infinity)
            .padding(22)
        }
        .onAppear { service.sync() }
    }

    private var card: some View {
        let sources = ExternalKeyboardService.sources()
        return SettingsCard {
            Text(ForkText.pick("Teclado externo", "External keyboard")).font(.headline)
            Toggle(ForkText.pick("Trocar a entrada ao conectar um teclado", "Switch input when a keyboard connects"),
                   isOn: $enabled)
                .onChange(of: enabled) { _, _ in service.sync(reset: true) }
            Picker(ForkText.pick("Teclado", "Keyboard"), selection: $device) {
                Text(ForkText.pick("Qualquer teclado externo", "Any external keyboard")).tag("")
                ForEach(service.keyboards) { Text($0.name).tag($0.id) }
                if !device.isEmpty, !service.keyboards.contains(where: { $0.id == device }) {
                    Text(ForkText.pick("O escolhido (desconectado)", "The chosen one (disconnected)")).tag(device)
                }
            }
            .onChange(of: device) { _, _ in service.sync(reset: true) }
            Picker(ForkText.pick("Ao conectar, usar", "When connected, use"), selection: $source) {
                ForEach(sources) { Text($0.name).tag($0.id) }
                if !sources.contains(where: { $0.id == source }) { Text("—").tag(source) }
            }
            .onChange(of: source) { _, _ in service.sync(reset: true) }
            Picker(ForkText.pick("Ao desconectar", "When disconnected"), selection: $back) {
                Text(ForkText.pick("Voltar à entrada anterior", "Return to the previous input")).tag("")
                ForEach(sources) { Text($0.name).tag($0.id) }
            }
            if service.failed {
                Text(ForkText.pick("O macOS recusou a troca. Confira as entradas em Ajustes do Sistema > Teclado.",
                                   "macOS refused the switch. Check the input sources in System Settings > Keyboard."))
                    .font(.caption).foregroundStyle(.orange)
            }
        }
    }
}
