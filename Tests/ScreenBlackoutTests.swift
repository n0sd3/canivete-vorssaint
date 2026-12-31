// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

/// Fork addition: when a brightness key turns the screen black.
enum ScreenBlackoutTests {
    static func run(_ suite: TestSuite) {
        suite.expect(ScreenBlackoutRule.dimFactor(0, enabled: true) > 0.001,
                     "minimum software brightness leaves a restorable picture")
        suite.expect(ScreenBlackoutRule.dimFactor(0, enabled: false) == 0,
                     "disabled blackout preserves the original dimming range")
        suite.expect(ScreenBlackoutRule.dimFactor(0.25, enabled: true) == 0.25,
                     "ordinary software brightness remains unchanged")
        func act(_ increase: Bool, _ isRepeat: Bool, _ level: Double?, _ black: Bool) -> ScreenBlackoutRule.Action {
            ScreenBlackoutRule.action(increase: increase, isRepeat: isRepeat, level: level, isBlack: black)
        }
        suite.expect(act(false, false, 0, false) == .blackOut, "a new press at the minimum goes black")
        suite.expect(act(false, true, 0, false) == .pass, "a held key stops at the minimum")
        suite.expect(act(false, false, 0.06, false) == .pass, "one step above still steps down")
        suite.expect(act(false, false, nil, false) == .pass, "an unknown level never goes black")
        suite.expect(act(true, false, 0, false) == .pass, "raising never goes black")
        suite.expect(act(false, true, 0, true) == .swallow, "lowering while black does nothing")
        suite.expect(act(true, true, 0, true) == .restore, "raising brings the picture back")
        suite.expect(!ScreenBlackoutRule.showsPicture([0, 0][...], [0, 0][...], [0, 0][...]),
                     "a table dimmed to nothing is not saved as a picture")
        suite.expect(ScreenBlackoutRule.showsPicture([0, 0][...], [0, 0.5][...], [0, 0][...]), "one lit channel is a picture")
    }
}
