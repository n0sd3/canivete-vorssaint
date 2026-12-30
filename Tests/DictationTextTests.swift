// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

/// Fork addition: dictation text clean-up.
enum DictationTextTests {
    static func run(_ suite: TestSuite) {
        func clean(_ text: String, rules: String = "", fillers: Bool = true) -> String {
            DictationText.clean(text, rules: rules, removingFillers: fillers)
        }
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
