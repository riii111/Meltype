// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Meltype Contributors
import Foundation

struct Composition {
    private static let japanese = Dictionary(uniqueKeysWithValues: zip(",.[]!?()~:;", "、。「」！？（）〜：；"))
    private var prefix = ""
    private var raw = ""
    private var suffix = ""
    private var word = ""
    private var literal = false
    var selection: Selection?
    private var afterDigit = false

    init(afterDigit: Bool = false) {
        self.afterDigit = afterDigit
    }

    var isEmpty: Bool { prefix.isEmpty && raw.isEmpty && suffix.isEmpty }
    private var body: String { selection?.text ?? word }
    private var japanese: Bool {
        body.unicodeScalars.contains { scalar in
            switch scalar.value {
            case 0x3040...0x30ff, 0x3400...0x9fff, 0x20000...0x323af: return true
            default: return false
            }
        }
    }

    private var useJapaneseMarks: Bool {
        if !raw.isEmpty { return japanese }
        if literal || afterDigit { return false }
        // A second mark can reveal a path or operator such as ~/ or !=.
        return !suffix.contains { "/@_=+*%&|^<>{}".contains($0) }
    }

    var text: String {
        let value = body
        guard !prefix.isEmpty || !suffix.isEmpty else { return value }
        guard useJapaneseMarks else { return prefix + value + suffix }
        func mapped(_ marks: String) -> String {
            String(marks.map { Self.japanese[$0] ?? $0 })
        }
        return mapped(prefix) + value + mapped(suffix)
    }

    var range: NSRange {
        guard let selection else { return NSRange(location: text.utf16.count, length: 0) }
        var range = selection.range
        range.location += prefix.utf16.count
        return range
    }

    mutating func startSelection(space: Bool) -> Bool {
        guard !literal, let state = Selection(raw, preview: word),
              !space || NSMaxRange(state.range) == word.utf16.count else { return false }
        selection = state
        return true
    }

    // The caller inserts the completed segment and marks the new one in the same key event.
    mutating func append(_ ch: Character) -> String? {
        var completed: String?
        let letter = ch.isLetter || (ch == "-" && !raw.isEmpty && suffix.isEmpty)
        let boundary = letter && (selection != nil || !suffix.isEmpty)
        if boundary || prefix.count + raw.count + suffix.count >= 128 {
            // A digit is delivered directly, so an operator may start a new segment.
            let keepASCII = !useJapaneseMarks && (literal || !suffix.isEmpty)
            // A leading period becomes part of a path once a letter follows it.
            let dot = raw.isEmpty && prefix.isEmpty && suffix == "."
            completed = dot ? "." : text
            self = Composition()
            literal = keepASCII || dot
        }
        if letter {
            afterDigit = false
            raw.append(ch)
            word = literal ? raw : convert(raw)
        } else if raw.isEmpty && suffix.isEmpty && "[(".contains(ch) {
            prefix.append(ch)
        } else {
            suffix.append(ch)
        }
        return completed
    }

    var hasSuffix: Bool { !suffix.isEmpty || (raw.isEmpty && !prefix.isEmpty) }

    mutating func prepareForDigit() {
        if raw.isEmpty && (suffix.isEmpty || suffix == ".") { afterDigit = true }
    }

    mutating func backspace() {
        if !suffix.isEmpty {
            suffix.removeLast()
        } else if !raw.isEmpty {
            raw.removeLast()
            word = raw.isEmpty || literal ? raw : convert(raw)
        } else if !prefix.isEmpty {
            prefix.removeLast()
        }
        if isEmpty { self = Composition() }
    }
}

func checkComposition() {
    func input(_ keys: String, _ expected: String) -> Composition {
        var state = Composition()
        var committed = ""
        for ch in keys { committed += state.append(ch) ?? "" }
        precondition(committed + state.text == expected && !state.isEmpty)
        return state
    }
    for (keys, expected) in [("kyouha.", "今日は。"), ("kyouha,!?~:;", "今日は、！？〜：；"),
                             ("[kanji]", "「感じ」"), ("(kinou)", "（昨日）"),
                             ("hello!", "hello!"), ("array[i]", "array[i]"),
                             ("hello=kyouha.", "hello=kyouha."), ("+kyouha", "+kyouha"),
                             ("hello,kyouha.", "hello,kyouha."), ("foo;kyouha.", "foo;kyouha."),
                             ("https://example.com/a", "https://example.com/a"),
                             ("kyouhaharnexus.", "今日はharnexus。"), ("[]", "「」"),
                             ("[hello]", "[hello]"), ("array[]", "array[]"),
                             ("!=", "!="), ("~/", "~/"), (".env", ".env")] {
        _ = input(keys, expected)
    }
    for (key, mark) in zip(",.[]!?()~:;", "、。「」！？（）〜：；") {
        var single = input(String(key), String(mark))
        precondition(single.hasSuffix)
        single.backspace()
        precondition(single.isEmpty)
    }
    var index = Composition(afterDigit: true)
    precondition(index.append("]") == nil && index.text == "]")
    var picked = input("[kanji", "「感じ")
    precondition(picked.startSelection(space: true))
    picked.selection?.cycle(1)
    precondition(picked.range == NSRange(location: 1, length: 2))
    precondition(picked.append("]") == nil && picked.text == "「漢字」")
    picked.backspace()
    precondition(picked.text == "「漢字")
}
