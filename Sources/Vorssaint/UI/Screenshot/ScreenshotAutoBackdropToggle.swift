// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Fork addition. Its strings live here, Portuguese and English only, so an
/// upstream update never conflicts with them.
struct ScreenshotAutoBackdropToggle: View {
    @AppStorage(DefaultsKey.screenshotBackdropOnCapture) private var isOn = false

    private var portuguese: Bool { L10n.shared.language.rawValue.hasPrefix("pt") }

    var body: some View {
        Toggle(portuguese ? "Aplicar o fundo ao capturar" : "Apply backdrop on capture",
               isOn: $isOn)
        if isOn { ScreenshotBackdropSettings(portuguese: portuguese) }
    }
}

/// The same saved style the editor's backdrop button edits.
private struct ScreenshotBackdropSettings: View {
    let portuguese: Bool
    @AppStorage(DefaultsKey.screenshotBackdropStyle) private var stored = ""

    private typealias Style = ScreenshotSupport.BackdropStyle

    private var style: Style { Style.decoded(stored).sanitized() }

    private func text(_ pt: String, _ en: String) -> String { portuguese ? pt : en }

    var body: some View {
        Picker(text("Fundo", "Backdrop"), selection: Binding(get: { style.kind }, set: choose)) {
            Text(text("Nenhum", "None")).tag(Style.Kind.none)
            Text(text("Modelo", "Preset")).tag(Style.Kind.preset)
            Text(text("Cor", "Colour")).tag(Style.Kind.solid)
            Text(text("Degradê", "Gradient")).tag(Style.Kind.gradient)
            Text(text("Imagem", "Picture")).tag(Style.Kind.image)
        }
        switch style.kind {
        case .preset:
            Picker(text("Modelo", "Preset"), selection: Binding(
                get: { style.presetID ?? "" }, set: { id in change { $0.presetID = id } })) {
                ForEach(ScreenshotSupport.BackdropID.allCases.filter { $0 != .none }, id: \.rawValue) {
                    Text($0.rawValue.capitalized).tag($0.rawValue)
                }
            }
        case .solid:
            ColorPicker(text("Cor", "Colour"), selection: color(0), supportsOpacity: false)
        case .gradient:
            ColorPicker(text("Cor inicial", "First colour"), selection: color(0), supportsOpacity: false)
            ColorPicker(text("Cor final", "Second colour"), selection: color(1), supportsOpacity: false)
        case .image:
            HStack {
                Text(style.imagePath.map { ($0 as NSString).lastPathComponent }
                     ?? text("Nenhuma imagem", "No picture"))
                    .lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
                Spacer()
                Button(text("Escolher…", "Choose…"), action: choosePicture)
            }
            if ScreenshotAutoBackdrop.isPictureMissing() {
                Text(text("A imagem não foi encontrada. Escolha outra para o fundo voltar.",
                          "The picture was not found. Choose another to bring the backdrop back."))
                    .font(.caption).foregroundStyle(.orange)
            }
        case .none:
            EmptyView()
        }
        if style.kind != .none {
            slider(text("Margem", "Padding"), \.padding)
            slider(text("Cantos", "Corners"), \.cornerRadius)
            slider(text("Desfoque", "Blur"), \.blur)
        }
    }

    private func change(_ edit: (inout Style) -> Void) {
        var next = style
        edit(&next)
        stored = next.sanitized().encoded()
    }

    private func choose(_ kind: Style.Kind) {
        if kind == .image, style.imagePath?.isEmpty != false {
            choosePicture()
            return
        }
        change { next in
            next.kind = kind
            if kind == .preset, next.presetID == nil { next.presetID = "ocean" }
            if kind == .solid { next.colors = [next.colors?.first ?? [0.2, 0.47, 0.96]] }
            if kind == .gradient, (next.colors?.count ?? 0) < 2 {
                next.colors = [next.colors?.first ?? [0.2, 0.47, 0.96], [0.45, 0.83, 0.98]]
            }
        }
    }

    private func color(_ index: Int) -> Binding<Color> {
        Binding(get: {
            let parts = style.colors.flatMap { $0.indices.contains(index) ? $0[index] : nil } ?? [0, 0, 0]
            guard parts.count == 3 else { return .black }
            return Color(.sRGB, red: parts[0], green: parts[1], blue: parts[2])
        }, set: { new in
            guard let value = NSColor(new).usingColorSpace(.sRGB) else { return }
            change {
                guard $0.colors?.indices.contains(index) == true else { return }
                $0.colors?[index] = [Double(value.redComponent), Double(value.greenComponent), Double(value.blueComponent)]
            }
        })
    }

    private func slider(_ name: String, _ key: WritableKeyPath<Style, Double>) -> some View {
        HStack {
            Text(name).frame(width: 90, alignment: .leading)
            Slider(value: Binding(get: { style[keyPath: key] },
                                  set: { value in change { $0[keyPath: key] = value } }), in: 0...1)
        }
    }

    private func choosePicture() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.begin { result in
            guard result == .OK, let url = panel.url else { return }
            _ = ScreenshotAutoBackdrop.keptPicture(at: url.path)
            change {
                $0.kind = .image
                $0.imagePath = url.path
            }
        }
    }
}
