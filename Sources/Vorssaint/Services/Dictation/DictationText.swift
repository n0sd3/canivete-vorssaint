// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

/// Fork addition: the text clean-up between the transcriber and the paste.
/// Behaviour follows Handy (MIT, Copyright (c) 2025 CJ Pais); the code is new.
enum DictationText {
    /// One rule per line, `heard=written`. Blank and malformed lines are skipped.
    static func replacements(from raw: String) -> [(heard: String, written: String)] {
        raw.split(whereSeparator: \.isNewline).compactMap { line in
            guard let cut = line.firstIndex(of: "=") else { return nil }
            let heard = line[..<cut].trimmingCharacters(in: .whitespaces)
            let written = line[line.index(after: cut)...].trimmingCharacters(in: .whitespaces)
            return heard.isEmpty ? nil : (heard, written)
        }
    }

    static func clean(_ text: String, rules: String, removingFillers: Bool) -> String {
        var result = text
        if removingFillers {
            // "um" and "é" are ordinary Portuguese words and stay.
            result = replace(#"(?<![\p{L}\p{N}])(hum+|hmm+|hã+|ahn+|uhm+|uh+|ééé*h+|ééé+)(?![\p{L}\p{N}])[,.]?"#,
                             in: result, with: "")
        }
        for rule in replacements(from: rules) {
            let word = NSRegularExpression.escapedPattern(for: rule.heard)
            result = replace("(?<![\\p{L}\\p{N}])\(word)(?![\\p{L}\\p{N}])", in: result,
                             with: NSRegularExpression.escapedTemplate(for: rule.written))
        }
        result = replace(#"[ \t]{2,}"#, in: result, with: " ")
        result = replace(#" +([,.;:!?])"#, in: result, with: "$1")
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func replace(_ pattern: String, in text: String, with template: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive)
        else { return text }
        return regex.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text),
                                              withTemplate: template)
    }
}
