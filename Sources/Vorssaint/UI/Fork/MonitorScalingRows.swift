// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI

/// Size slider, extra HiDPI sizes and the reference presets of XDR panels.
struct MonitorScalingRows: View {
    let id: CGDirectDisplayID
    let confirm: (() -> Bool, @escaping () -> Void) -> Void
    @State private var position: Double?
    @State private var state = SmoothScaling.State.available
    @State private var failed = false

    var body: some View {
        let current = MonitorControl.currentMode(id)
        let sizes = Dictionary(grouping: MonitorControl.modes(id).filter {
            $0.isHiDPI && abs($0.refresh - (current?.refresh ?? 0)) < 0.5
        }, by: \.width).compactMap { $0.value.first }.sorted { $0.width < $1.width }
        if sizes.count > 1, let current {
            let index = sizes.firstIndex { $0.width == current.width } ?? sizes.count - 1
            HStack {
                Text(ForkText.pick("Tamanho", "Size"))
                Slider(value: Binding(get: { position ?? Double(index) }, set: { position = $0 }),
                       in: 0...Double(sizes.count - 1), step: 1) { editing in
                    guard !editing, let position else { return }
                    guard sizes.indices.contains(Int(position)) else { self.position = nil; return }
                    let wanted = sizes[Int(position)]
                    self.position = nil
                    guard wanted.width != current.width else { return }
                    confirm({ MonitorControl.apply(wanted, to: id) }, { _ = MonitorControl.apply(current, to: id) })
                }
                Text(sizes[min(max(Int(position ?? Double(index)), 0), sizes.count - 1)].size).font(.caption).monospacedDigit()
            }
        }
        if CGDisplayIsBuiltin(id) == 0 {
            HStack {
                Text(ForkText.pick("Mais tamanhos HiDPI", "More HiDPI sizes"))
                Spacer()
                switch state {
                case .added:
                    Button(ForkText.pick("Remover", "Remove")) { change(SmoothScaling.remove) }
                case .alreadyThere:
                    Text(ForkText.pick("Já ativos por outro app", "Already enabled by another app"))
                        .foregroundStyle(.secondary)
                case .available:
                    Button(ForkText.pick("Ativar (pede senha)", "Enable (asks password)")) {
                        change(SmoothScaling.install)
                    }
                }
            }
            .onAppear { state = SmoothScaling.state(id) }
            Text(failed ? ForkText.pick("Não foi possível gravar.", "Could not write the file.")
                        : ForkText.pick("Vale depois de reconectar o monitor ou reiniciar.",
                                        "Takes effect after reconnecting the monitor or restarting."))
                .font(.caption).foregroundStyle(.secondary)
        }
        if let references = MonitorControl.references(id) {
            Menu(ForkText.pick("Predefinição de referência: ", "Reference preset: ")
                 + (references.all.first { $0.id == references.current }?.name ?? "?")) {
                ForEach(references.all) { preset in
                    Button(preset.name) {
                        guard let before = references.current, before != preset.id else { return }
                        confirm({ MonitorControl.setReference(preset.id, for: id) },
                                { _ = MonitorControl.setReference(before, for: id) })
                    }
                }
            }
        }
    }

    private func change(_ action: @escaping @MainActor (CGDirectDisplayID) async -> Bool) {
        Task { @MainActor in
            failed = await !action(id)
            state = SmoothScaling.state(id)
        }
    }
}
