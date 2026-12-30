// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import SwiftUI

/// Fork addition. Its strings live here, Portuguese and English only, so an
/// upstream update never conflicts with them.
struct ScreenshotAutoBackdropToggle: View {
    @AppStorage(DefaultsKey.screenshotBackdropOnCapture) private var isOn = false

    private var portuguese: Bool { L10n.shared.language.rawValue.hasPrefix("pt") }

    var body: some View {
        Toggle(portuguese ? "Aplicar o fundo ao capturar" : "Apply backdrop on capture",
               isOn: $isOn)
        Text(portuguese
             ? "Copiar, salvar e compartilhar já saem com o último fundo escolhido no editor."
             : "Copy, save and share use the backdrop last chosen in the editor.")
            .font(.caption)
            .foregroundStyle(.secondary)
    }
}
