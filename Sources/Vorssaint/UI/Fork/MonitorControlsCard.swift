// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import SwiftUI

struct MonitorControlsCard: View {
    @AppStorage(DefaultsKey.screenBlackoutEnabled) private var blackout = true
    @ObservedObject private var virtual = VirtualScreens.shared
    @State private var screens: [MonitorControl.Screen] = []
    @State private var presets = MonitorPreset.all()
    @State private var presetName = ""
    @State private var nightShift = false
    @State private var trueTone = false
    @State private var failure = false
    @State private var mirroring = false

    var body: some View {
        SettingsCard {
            Text(ForkText.pick("Controles de monitor", "Monitor controls")).font(.headline)
            Toggle(ForkText.pick("Tela preta abaixo do brilho mínimo", "Black screen below minimum brightness"),
                   isOn: $blackout)
                .onChange(of: blackout) { _, on in
                    if !on { ScreenBlackout.shared.restoreAll() }
                    BrightnessService.shared.syncWithPreferences()
                }
            Text(ForkText.pick("No mínimo, toque mais uma vez para baixar. Aumentar o brilho ou Esc traz a imagem de volta. Precisa do controle de brilho ligado e, para as teclas, da permissão de Acessibilidade.",
                               "At the minimum, press down once more. Raising brightness or Esc brings the picture back. Needs brightness control on and, for the keys, the Accessibility permission."))
                .font(.caption).foregroundStyle(.secondary)
            ForEach(screens) { screen in
                Divider()
                ScreenRow(screen: screen, others: screens.filter { $0.id != screen.id }, confirm: confirmed)
            }
            if mirroring {
                Button(ForkText.pick("Parar espelhamento", "Stop mirroring")) {
                    for id in MonitorControl.mirrored() {
                        if !MonitorControl.mirror(id, of: kCGNullDirectDisplay) { failure = true }
                    }
                    reload()
                }
            }
            Divider()
            if MonitorControl.nightShift != nil {
                Toggle("Night Shift", isOn: Binding(get: { nightShift },
                                                    set: { nightShift = $0; MonitorControl.setNightShift($0) }))
            }
            if MonitorControl.trueTone != nil {
                Toggle("True Tone", isOn: Binding(get: { trueTone },
                                                  set: { trueTone = $0; MonitorControl.setTrueTone($0) }))
            }
            MonitorExtrasRows(screens: screens)
            Divider()
            presetRows
            if virtual.available { virtualRows }
            if failure {
                Text(ForkText.pick("O monitor não aceitou a mudança.", "The display refused the change."))
                    .font(.caption).foregroundStyle(.red)
            }
        }
        .onAppear(perform: reload)
        .onReceive(NotificationCenter.default.publisher(
            for: NSApplication.didChangeScreenParametersNotification)) { _ in reload() }
    }

    @ViewBuilder private var presetRows: some View {
        Text(ForkText.pick("Predefinições", "Presets"))
        ForEach(presets) { preset in
            HStack {
                Image(systemName: preset.symbol ?? "display")
                Text(preset.name)
                Spacer()
                PresetOptions(preset: preset, presets: $presets)
                Button(ForkText.pick("Aplicar", "Apply")) {
                    let before = MonitorPreset.capture(name: "")
                    confirmed({ preset.apply(); return true }, { before.apply() })
                }
                Button(ForkText.pick("Apagar", "Delete")) {
                    presets.removeAll { $0.id == preset.id }
                    MonitorPreset.store(presets)
                    ForkMonitor.shared.sync()
                }
            }
        }
        HStack {
            TextField(ForkText.pick("Nome", "Name"), text: $presetName)
            Button(ForkText.pick("Salvar atual", "Save current")) {
                presets.append(.capture(name: presetName))
                MonitorPreset.store(presets)
                presetName = ""
            }
            .disabled(presetName.trimmingCharacters(in: .whitespaces).isEmpty)
        }
    }

    @ViewBuilder private var virtualRows: some View {
        Menu(ForkText.pick("Criar tela virtual", "Create virtual display")) {
            ForEach([(1280, 720), (1920, 1080), (2560, 1440)], id: \.0) { width, height in
                Menu("\(width) × \(height)") {
                    ForEach([50.0, 60, 100, 120, 144], id: \.self) { rate in
                        Button("\(Int(rate)) Hz") {
                            failure = !virtual.add(width: width, height: height, refresh: rate)
                            MonitorMemory.rememberVirtualScreens()
                        }
                    }
                }
            }
        }
        ForEach(virtual.items) { item in
            HStack {
                Text(item.name)
                Spacer()
                Button(ForkText.pick("Remover", "Remove")) { virtual.remove(item.id); MonitorMemory.rememberVirtualScreens() }
            }
        }
    }

    private func reload() {
        screens = MonitorControl.screens()
        mirroring = !MonitorControl.mirrored().isEmpty
        nightShift = MonitorControl.nightShift ?? false
        trueTone = MonitorControl.trueTone ?? false
    }

    /// Applies a change that could leave the screen unreadable, and takes it
    /// back unless the person keeps it within fifteen seconds.
    private func confirmed(_ change: () -> Bool, _ revert: @escaping () -> Void) {
        failure = !change()
        guard !failure else { return }
        let alert = NSAlert()
        alert.messageText = ForkText.pick("Manter esta configuração?", "Keep this display setting?")
        alert.informativeText = ForkText.pick("Sem resposta, a anterior volta em 15 segundos.",
                                              "Without an answer the previous one returns in 15 seconds.")
        alert.addButton(withTitle: ForkText.pick("Reverter", "Revert"))
        alert.addButton(withTitle: ForkText.pick("Manter", "Keep"))
        let timer = Timer(timeInterval: 15, repeats: false) { _ in NSApp.abortModal() }
        RunLoop.main.add(timer, forMode: .modalPanel)
        NSApp.activate(ignoringOtherApps: true)
        let answer = alert.runModal()
        timer.invalidate()
        if answer != .alertSecondButtonReturn { revert() }
        reload()
    }
}

private struct ScreenRow: View {
    let screen: MonitorControl.Screen
    let others: [MonitorControl.Screen]
    let confirm: (() -> Bool, @escaping () -> Void) -> Void

    var body: some View {
        let id = screen.id
        let current = MonitorControl.currentMode(id)
        var modes = MonitorControl.modes(id)
        // A hidden mode may read back with a finer refresh; match its number.
        let selected = modes.first { $0 == current } ?? modes.first { $0.hidden != nil && $0.hidden == current?.hidden }
        if selected == nil, let current { modes.insert(current, at: 0) }
        return VStack(alignment: .leading, spacing: 8) {
            Text(screen.name).font(.subheadline.bold())
            Picker(ForkText.pick("Resolução", "Resolution"), selection: Binding(
                get: { selected ?? current },
                set: { wanted in
                    guard let wanted, let current else { return }
                    confirm({ MonitorControl.apply(wanted, to: id) }, { MonitorControl.apply(current, to: id) })
                })) {
                ForEach(modes, id: \.self) {
                    Text("\($0.size) · \($0.refresh.formatted()) Hz").tag(Optional($0))
                }
            }
            HStack {
                if MonitorControl.canRotate {
                    Menu(ForkText.pick("Girar", "Rotate")) {
                        ForEach([0, 90, 180, 270], id: \.self) { degrees in
                            Button("\(degrees)°") {
                                let before = Int(CGDisplayRotation(id))
                                confirm({ MonitorControl.rotate(id, degrees: degrees) },
                                        { _ = MonitorControl.rotate(id, degrees: before) })
                            }
                        }
                    }
                }
                if !others.isEmpty { arrangementMenu }
                Menu(ForkText.pick("Entrada", "Input")) {
                    ForEach(MonitorControl.inputs, id: \.value) { input in
                        Button(input.name) { switchInput(input.value, name: input.name) }
                    }
                }
                Menu(ForkText.pick("Perfil de cor", "Colour profile")) {
                    Button(ForkText.pick("Padrão do monitor", "Factory default")) {
                        _ = MonitorControl.setProfile(nil, for: id)
                    }
                    ForEach(MonitorControl.profiles(), id: \.self) { url in
                        Button(url.deletingPathExtension().lastPathComponent) {
                            _ = MonitorControl.setProfile(url, for: id)
                        }
                    }
                }
            }
            MonitorPictureRows(id: id, confirm: confirm)
            MonitorScalingRows(id: id, confirm: confirm)
        }
    }

    private var arrangementMenu: some View {
        let id = screen.id
        func change(_ apply: () -> Bool) {
            let before = MonitorControl.screens().map { ($0.id, CGDisplayBounds($0.id).origin) }
            confirm(apply, {
                _ = MonitorControl.mirror(id, of: kCGNullDirectDisplay)
                MonitorControl.arrange(before)
            })
        }
        return Menu(ForkText.pick("Organizar", "Arrange")) {
            Button(ForkText.pick("Tornar principal", "Make main")) { change { MonitorControl.makeMain(id) } }
            Button(ForkText.pick("À esquerda da principal", "Left of main")) { change { MonitorControl.place(id, .left) } }
            Button(ForkText.pick("À direita da principal", "Right of main")) { change { MonitorControl.place(id, .right) } }
            Button(ForkText.pick("Acima da principal", "Above main")) { change { MonitorControl.place(id, .above) } }
            Button(ForkText.pick("Abaixo da principal", "Below main")) { change { MonitorControl.place(id, .below) } }
            ForEach(others) { other in
                Button(ForkText.pick("Espelhar \(other.name)", "Mirror \(other.name)")) {
                    change { MonitorControl.mirror(id, of: other.id) }
                }
            }
        }
    }

    // The monitor leaves this Mac, so nothing here could undo it.
    private func switchInput(_ value: UInt16, name: String) {
        let alert = NSAlert()
        alert.messageText = ForkText.pick("Trocar o monitor para \(name)?", "Switch this monitor to \(name)?")
        alert.informativeText = ForkText.pick("Se o Mac não estiver nessa entrada, a tela some. Volte pelos botões do próprio monitor.",
                                              "If this Mac is not on that input the picture goes away. Use the monitor's own buttons to return.")
        alert.addButton(withTitle: ForkText.pick("Cancelar", "Cancel"))
        alert.addButton(withTitle: ForkText.pick("Trocar", "Switch"))
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertSecondButtonReturn else { return }
        BrightnessService.shared.forkSendVCP(0x60, value: value, to: screen.id) { sent in
            if !sent { QuickToolHUD.show(icon: "display.trianglebadge.exclamationmark",
                                         message: ForkText.pick("Este monitor não aceita comandos DDC.", "This monitor takes no DDC commands.")) }
        }
    }
}
