// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

/// Fork addition: which input source to select as a keyboard comes and goes.
enum KeyboardAutoInputRule {
    /// Nothing is selected unless the keyboard's presence changed. `previous`
    /// is what to remember for the way back.
    /// - Parameters:
    ///   - was: nil on the first look after the app starts.
    ///   - back: the source for when it leaves; empty means the remembered one.
    static func decide(present: Bool, was: Bool?, external: String, back: String,
                       current: String?, previous: String?, enabled: [String]) -> (select: String?, previous: String?) {
        guard present != was else { return (nil, previous) }
        if present {
            guard enabled.contains(external), !external.isEmpty else { return (nil, previous) }
            return (current == external ? nil : external, current == external ? previous : current)
        }
        // Starting without the keyboard only undoes a switch left behind.
        if was == nil, (current != external || previous == nil) { return (nil, nil) }
        let wanted = back.isEmpty ? previous : back
        let select = wanted.flatMap { $0 != external && enabled.contains($0) ? $0 : nil }
            ?? enabled.first { $0 != external }
        return (select, nil)
    }
}
