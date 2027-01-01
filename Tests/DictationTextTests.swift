// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

/// Fork addition: dictation text clean-up.
enum DictationTextTests {
    static func run(_ suite: TestSuite) {
        suite.expect(DictationSafety.mayPaste(windowMatches: nil) && DictationSafety.mayPaste(windowMatches: true),
                     "an app that exposes no window still gets the text")
        suite.expect(!DictationSafety.mayPaste(windowMatches: false), "another window blocks the paste")
        suite.expect(DictationSafety.mayPressReturn(windowMatches: true, elementMatches: nil)
                     && !DictationSafety.mayPressReturn(windowMatches: true, elementMatches: false),
                     "another field holds Return back")
        func clean(_ text: String, rules: String = "", fillers: Bool = true) -> String {
            DictationText.clean(text, rules: rules, removingFillers: fillers)
        }
        suite.expect(DictationText.droppingFinalPeriod("oi.") == "oi"
                     && DictationText.droppingFinalPeriod("oi...") == "oi..."
                     && DictationText.droppingFinalPeriod("oi?") == "oi?", "only a lone final stop goes")
        suite.expect(DictationText.join("eu quero.", " Que isso funcione") == "eu quero que isso funcione",
                     "a pause does not end the sentence")
        suite.expect(DictationText.join("certo?", " Sim") == "certo? Sim", "questions stay")
        suite.expect(DictationText.join("conheci.", " Maria") == "conheci Maria", "names keep capitals")
        suite.expect(DictationText.join("vi.", " NASA") == "vi NASA", "acronyms keep capitals")
        suite.expect(DictationText.join("", "Olá") == "Olá", "first stretch is untouched")
        suite.expect(clean("Hum, eu quero um café é isso") == "eu quero um café é isso",
                     "fillers go, the words um and é stay")
        suite.expect(clean("hum, ok", fillers: false) == "hum, ok", "fillers stay when asked")
        suite.expect(clean("abra o vorsaint agora", rules: "vorsaint=Vorssaint") == "abra o Vorssaint agora",
                     "custom words replace whole words")
        suite.expect(clean("cartas", rules: "carta=x") == "cartas", "no replacement inside a word")
        suite.expect(clean("preço", rules: "preço=R$1") == "R$1", "replacement is literal")
        suite.expect(DictationText.replacements(from: "sem igual\n=vazio\n a = b ").count == 1,
                     "malformed rules are skipped")
    }
}
