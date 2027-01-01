// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

/// Fork addition: the external keyboard's input source switching.
enum KeyboardAutoInputTests {
    static func run(_ suite: TestSuite) {
        func decide(_ present: Bool, was: Bool?, back: String = "", current: String, previous: String? = nil)
            -> (select: String?, previous: String?) {
            KeyboardAutoInputRule.decide(present: present, was: was, external: "abnt", back: back,
                                         current: current, previous: previous, enabled: ["br", "us", "abnt"])
        }
        let plugged = decide(true, was: false, current: "us")
        suite.expect(plugged.select == "abnt" && plugged.previous == "us", "connecting remembers the old source")
        suite.expect(decide(false, was: true, current: "abnt", previous: "us").select == "us", "leaving restores it")
        suite.expect(decide(false, was: true, back: "br", current: "abnt", previous: "us").select == "br",
                     "a chosen source wins over the remembered one")
        suite.expect(decide(false, was: nil, current: "us").select == nil, "starting without it changes nothing")
        suite.expect(decide(false, was: nil, current: "abnt", previous: "us").select == "us", "a switch left behind is undone")
        suite.expect(decide(false, was: nil, current: "abnt").select == nil, "starting without a remembered switch changes nothing")
        suite.expect(decide(true, was: true, current: "us").select == nil, "a manual change is left alone")
        suite.expect(decide(true, was: nil, current: "abnt", previous: "us").previous == "us",
                     "restarting while connected keeps the way back")
    }
}
