// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import SwiftUI

struct MonitorPictureRows: View {
    let id: CGDirectDisplayID
    let confirm: (() -> Bool, @escaping () -> Void) -> Void
    @State private var adjustment: PictureAdjustment

    init(id: CGDirectDisplayID, confirm: @escaping (() -> Bool, @escaping () -> Void) -> Void) {
        self.id = id
        self.confirm = confirm
        _adjustment = State(initialValue: PictureAdjuster.shared.adjustment(for: id))
    }

    var body: some View {
        if let hdr = MonitorControl.hdr(id) {
            Toggle("HDR", isOn: Binding(get: { hdr }, set: { wanted in
                confirm({ MonitorControl.setHDR(wanted, for: id) }, { _ = MonitorControl.setHDR(hdr, for: id) })
            }))
        }
        if let formats = MonitorControl.colorFormats(id) {
            Menu(ForkText.pick("Modo de cor: ", "Colour mode: ")
                 + (formats.all.first { $0.id == formats.current }?.title ?? "?")) {
                ForEach(formats.all) { format in
                    Button(format.title) {
                        guard format.id != formats.current else { return }
                        // Nothing to go back to means nothing to risk.
                        let before = formats.all.first { $0.id == formats.current }
                        let remembered = MonitorMemory.colorFormat(for: id)
                        confirm({
                            guard before != nil, MonitorControl.setColorFormat(format) else { return false }
                            MonitorMemory.remember(colorFormat: format.title, for: id)
                            return true
                        },
                                {
                                    // First, or the next wake would bring it back.
                                    MonitorMemory.remember(colorFormat: remembered, for: id)
                                    if let before { MonitorControl.restoreColorFormat(before, for: id) }
                                })
                    }
                }
            }
        }
        if !BrightnessService.shared.forkDimsWithGamma(id) {
            DisclosureGroup(ForkText.pick("Ajuste de imagem", "Picture adjustment")) {
                slider(ForkText.pick("Contraste", "Contrast"), \.contrast, -50...50)
                slider("Gamma", \.gamma, -50...50)
                slider(ForkText.pick("Ganho", "Gain"), \.gain, -40...40)
                slider(ForkText.pick("Tom quente", "Warmth"), \.warmth, 0...100)
                Toggle(ForkText.pick("Inverter cores", "Invert colours"), isOn: $adjustment.inverted)
                Button(ForkText.pick("Restaurar", "Reset")) { adjustment = PictureAdjustment() }
            }
            .onChange(of: adjustment) { _, value in
                value.apply(to: id)
                MonitorMemory.remember(picture: value, for: id)
            }
        }
    }

    private func slider(_ name: String, _ key: WritableKeyPath<PictureAdjustment, Double>,
                        _ range: ClosedRange<Double>) -> some View {
        HStack {
            Text(name).frame(width: 90, alignment: .leading)
            Slider(value: Binding(get: { adjustment[keyPath: key] }, set: { adjustment[keyPath: key] = $0 }),
                   in: range)
        }
    }
}
