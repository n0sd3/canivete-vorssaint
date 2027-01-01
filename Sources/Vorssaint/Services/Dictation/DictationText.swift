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

    /// A single full stop at the very end; an ellipsis, `?` and `!` stay.
    static func droppingFinalPeriod(_ text: String) -> String {
        text.hasSuffix(".") && !text.hasSuffix("..") ? String(text.dropLast()) : text
    }

    /// The transcriber closes a sentence at every pause. Joins two stretches
    /// without that stop, and without the capital it put after it.
    static func join(_ settled: String, _ piece: String) -> String {
        let head = settled.replacingOccurrences(of: #"\s+$"#, with: "", options: .regularExpression)
        let tail = piece.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !tail.isEmpty else { return settled }
        guard head.hasSuffix("."), !head.hasSuffix("..") else { return settled + piece }
        return String(head.dropLast()) + " " + lowercasingStart(tail)
    }

    /// Only lowercase common sentence starters; an unknown word might be a name.
    private static func lowercasingStart(_ text: String) -> String {
        let word = text.prefix { $0.isLetter }
        let common: Set<String> = ["a", "as", "o", "os", "um", "uma", "uns", "umas",
                                   "e", "ou", "mas", "que", "de", "do", "da", "em", "no", "na",
                                   "para", "por", "com", "se", "como", "quando", "porque", "eu",
                                   "você", "ele", "ela", "nós", "isso", "isto", "the", "and", "or",
                                   "but", "that", "this", "we", "you", "it", "to", "in", "for"]
        guard let first = word.first, word.dropFirst().allSatisfy({ !$0.isUppercase }),
              common.contains(word.lowercased()) else { return text }
        return first.lowercased() + text.dropFirst()
    }

    private static func replace(_ pattern: String, in text: String, with template: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive)
        else { return text }
        return regex.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text),
                                              withTemplate: template)
    }
}

/// Many apps (Electron, browsers, terminals) expose no focused element, or a
/// new one on every read, so only a change that can be seen blocks anything.
/// `nil` means unknown.
enum DictationSafety {
    static func mayPaste(windowMatches: Bool?) -> Bool { windowMatches != false }

    /// Return can send a message, so another field also holds it back.
    static func mayPressReturn(windowMatches: Bool?, elementMatches: Bool?) -> Bool {
        windowMatches != false && elementMatches != false
    }
}
