// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI

struct MonitorExtrasRows: View {
    let screens: [MonitorControl.Screen]
    @AppStorage(ForkMonitor.linkKey) private var link = ForkMonitor.Link.off.rawValue
    @AppStorage(ForkMonitor.notchKey) private var notch = false
    @AppStorage(ForkMonitor.edgeKey) private var edge = false
    @AppStorage(ForkMonitor.dockedKey) private var docked = false
    @AppStorage(ForkMonitor.keepOffKey) private var keepOff = false
    @AppStorage(ForkMonitor.volumeAllKey) private var volumeAll = false
    @State private var installed = CommandLineTool.isInstalled

    var body: some View {
        Picker(ForkText.pick("Brilho entre telas", "Brightness across screens"), selection: $link) {
            Text(ForkText.pick("Independente", "Independent")).tag("off")
            Text(ForkText.pick("Todas juntas", "All together")).tag("all")
            Text(ForkText.pick("Seguir a tela interna", "Follow the built-in screen")).tag("followBuiltIn")
        }
        ForEach(screens) { screen in
            if let on = ForkMonitor.ambient(screen.id) {
                Toggle(ForkText.pick("Brilho automático do macOS: ", "macOS auto brightness: ") + screen.name,
                       isOn: Binding(get: { on }, set: { ForkMonitor.setAmbient($0, for: screen.id) }))
            }
        }
        if screens.count > 1 {
            ArrangementCanvas(screens: screens)
            Toggle(ForkText.pick("Ponteiro cruza bordas desalinhadas", "Pointer crosses uneven edges"), isOn: $edge)
                .onChange(of: edge) { _, _ in ForkMonitor.shared.sync() }
        }
        Toggle(ForkText.pick("Manter telas desconectadas ao reiniciar", "Keep displays off across restarts"),
               isOn: $keepOff)
            .onChange(of: keepOff) { _, enabled in ForkMonitor.shared.keepOffChanged(enabled) }
        if NSScreen.screens.contains(where: { $0.safeAreaInsets.top > 0 }) {
            Toggle(ForkText.pick("Esconder o notch", "Hide the notch"), isOn: $notch)
                .onChange(of: notch) { _, _ in ForkMonitor.shared.sync() }
        }
        if BrightnessService.shared.displays.contains(where: \.isBuiltIn) {
            Toggle(ForkText.pick("Desligar a tela interna com monitor externo",
                                 "Turn the built-in screen off while docked"), isOn: $docked)
                .onChange(of: docked) { _, _ in ForkMonitor.shared.dockedOptionChanged() }
        }
        Text(ForkText.pick("Atalhos de volume do monitor", "Monitor volume shortcuts"))
        VolumeShortcut(title: ForkText.pick("Aumentar", "Up"), key: ForkMonitor.volumeKeys[0])
        VolumeShortcut(title: ForkText.pick("Diminuir", "Down"), key: ForkMonitor.volumeKeys[1])
        VolumeShortcut(title: ForkText.pick("Silenciar", "Mute"), key: ForkMonitor.volumeKeys[2])
        Toggle(ForkText.pick("Aplicar a todos os monitores", "Apply to every monitor"), isOn: $volumeAll)
        HStack {
            Text(ForkText.pick("Linha de comando: canivetectl", "Command line: canivetectl"))
            Spacer()
            Button(installed ? ForkText.pick("Instalado em ~/.local/bin", "Installed in ~/.local/bin")
                             : ForkText.pick("Instalar", "Install")) {
                installed = CommandLineTool.install()
            }
            .disabled(installed)
        }
    }
}

private struct VolumeShortcut: View {
    let title: String
    let key: String
    @State private var value: String

    init(title: String, key: String) {
        self.title = title
        self.key = key
        _value = State(initialValue: UserDefaults.standard.string(forKey: key) ?? "")
    }

    var body: some View {
        HStack {
            Text(title)
            Spacer()
            ShortcutRecorderButton(
                shortcut: GlobalShortcut(storageValue: value) ?? GlobalShortcut(keyCode: 0, modifiers: []),
                isEnabled: true, waitingTitle: ForkText.pick("Pressione…", "Press…"),
                emptyTitle: value.isEmpty ? ForkText.pick("Nenhum", "None") : nil,
                invalidAction: {}, captureAction: { store($0.storageValue) })
                .frame(width: 140)
            Button(ForkText.pick("Limpar", "Clear")) { store("") }.disabled(value.isEmpty)
        }
    }

    private func store(_ new: String) {
        value = new
        UserDefaults.standard.set(new, forKey: key)
        ForkMonitor.shared.sync()
    }
}

/// The icon and the shortcut of one preset.
struct PresetOptions: View {
    let preset: MonitorPreset
    @Binding var presets: [MonitorPreset]

    var body: some View {
        Menu(ForkText.pick("Ícone", "Icon")) {
            ForEach(["display", "sun.max", "moon", "gamecontroller", "film", "briefcase", "house"], id: \.self) { name in
                Button { change { $0.symbol = name } } label: { Image(systemName: name) }
            }
        }
        .frame(width: 80)
        ShortcutRecorderButton(
            shortcut: preset.shortcut.flatMap(GlobalShortcut.init(storageValue:))
                ?? GlobalShortcut(keyCode: 0, modifiers: []),
            isEnabled: true, waitingTitle: ForkText.pick("Pressione…", "Press…"),
            emptyTitle: preset.shortcut == nil ? ForkText.pick("Atalho", "Shortcut") : nil,
            invalidAction: {}, captureAction: { shortcut in change { $0.shortcut = shortcut.storageValue } })
            .frame(width: 100)
    }

    private func change(_ edit: (inout MonitorPreset) -> Void) {
        guard let index = presets.firstIndex(where: { $0.id == preset.id }) else { return }
        edit(&presets[index])
        MonitorPreset.store(presets)
        ForkMonitor.shared.sync()
    }
}

/// Drag a screen to where it sits on the desk.
struct ArrangementCanvas: View {
    let screens: [MonitorControl.Screen]
    @State private var dragged: (id: CGDirectDisplayID, offset: CGSize)?

    var body: some View {
        GeometryReader { space in
            let frames = screens.map { CGDisplayBounds($0.id) }
            let union = frames.dropFirst().reduce(frames.first ?? .zero) { $0.union($1) }
            let scale = min(space.size.width / max(union.width, 1), space.size.height / max(union.height, 1)) * 0.6
            ZStack(alignment: .topLeading) {
                ForEach(Array(zip(screens, frames)), id: \.0.id) { screen, frame in
                    let shift = dragged?.id == screen.id ? dragged!.offset : .zero
                    Text(screen.name)
                        .font(.caption2).lineLimit(1)
                        .frame(width: frame.width * scale, height: frame.height * scale)
                        .background(screen.id == CGMainDisplayID() ? Color.accentColor.opacity(0.35)
                                                                   : Color.secondary.opacity(0.25))
                        .border(Color.secondary)
                        .offset(x: (frame.minX - union.minX) * scale + space.size.width * 0.2 + shift.width,
                                y: (frame.minY - union.minY) * scale + space.size.height * 0.2 + shift.height)
                        .gesture(DragGesture()
                            .onChanged { dragged = (screen.id, $0.translation) }
                            .onEnded { drop in
                                dragged = nil
                                drop_(screen.id, by: CGSize(width: drop.translation.width / scale,
                                                            height: drop.translation.height / scale))
                            })
                }
            }
        }
        .frame(height: 160)
    }

    /// The main screen stays at the origin, so moving it moves the others
    /// the opposite way. macOS closes any gap or overlap itself.
    private func drop_(_ id: CGDirectDisplayID, by delta: CGSize) {
        let main = CGMainDisplayID()
        var origins = screens.map { screen in
            var origin = CGDisplayBounds(screen.id).origin
            if screen.id == id {
                origin.x += delta.width
                origin.y += delta.height
            }
            return (id: screen.id, origin: origin)
        }
        if let zero = origins.first(where: { $0.id == main })?.origin {
            origins = origins.map { ($0.id, CGPoint(x: $0.origin.x - zero.x, y: $0.origin.y - zero.y)) }
        }
        MonitorControl.arrange(origins)
    }
}
