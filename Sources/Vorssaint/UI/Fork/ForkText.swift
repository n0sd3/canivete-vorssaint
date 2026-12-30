// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

/// Strings of the fork's own additions, Portuguese and English only, kept out
/// of upstream's catalogs so updates never conflict with them.
@MainActor
enum ForkText {
    static func pick(_ portuguese: String, _ english: String) -> String {
        L10n.shared.language.rawValue.hasPrefix("pt") ? portuguese : english
    }
}
