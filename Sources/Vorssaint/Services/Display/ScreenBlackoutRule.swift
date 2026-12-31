// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

/// Fork addition: what a brightness key does around the black screen.
enum ScreenBlackoutRule {
    enum Action { case pass, blackOut, restore, swallow }

    static func action(increase: Bool, isRepeat: Bool, level: Double?, isBlack: Bool) -> Action {
        if isBlack { return increase ? .restore : .swallow }
        // A held key stops at the minimum; going black takes a new press.
        guard !increase, !isRepeat, let level, level <= 0.001 else { return .pass }
        return .blackOut
    }

    /// False for a gamma table that already shows nothing.
    static func showsPicture(_ channels: ArraySlice<Float>...) -> Bool {
        channels.contains { $0.contains { $0 > 0.001 } }
    }
}
