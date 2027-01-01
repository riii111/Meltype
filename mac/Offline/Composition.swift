// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Meltype Contributors
import Foundation

private struct EditTail: Decodable {
    struct Unit: Decodable {
        let length: Int
        let text: String
    }
    let prefix: String
    let japanese: Bool
    var units: [Unit]

    var reading: String { units.map(\.text).joined() }

    static func load(_ raw: String, adjusted: Bool) -> Self? {
        guard let pointer = offline_edit_tail(raw, adjusted ? 1 : 0) else { return nil }
        defer { offline_free(pointer) }
        let decoder = JSONDecoder()
        return try? decoder.decode(Self.self, from: Data(bytes: pointer, count: strlen(pointer)))
    }
}

struct Composition {
    enum Form: Int32 { case hiragana = 6, katakana, halfKana, wideLatin, latin }
    private var form: Form?
    private var formatted: String?
    private var editing: EditTail?
    private static let japanese = Dictionary(uniqueKeysWithValues: zip(",.[]!?()~:;", "、。「」！？（）〜：；"))
    private var prefix = ""
    private var raw = ""
    private var suffix = ""
    private var word = ""
    private var adjusted: String?
    private var literal = false
    enum Continuation { case none, list, checkbox, code }
    private var context: Continuation
    private var inCode: Bool {
        (context == .code) != (suffix.filter { $0 == "`" }.count % 2 == 1)
    }

    var afterSpace: Continuation {
        if inCode { return .code }
        if ["-", "*", "+"].contains(text) { return .list }
        if context == .list && text == "[" { return .checkbox }
        return .none
    }

    var afterNumber: Continuation { inCode ? .code : .none }

    private var markdown: Bool {
        context == .code || suffix.contains("`") || prefix == "[[" || prefix == "![" ||
        prefix == "~~" || suffix.contains("](") || suffix.contains("~~") ||
        (context == .list && prefix == "[") || (context == .checkbox && suffix.hasPrefix("]"))
    }
    var selection: Selection?
    private var afterDigit = false

    init(afterDigit: Bool = false, context: Continuation = .none) {
        self.context = context
        self.afterDigit = afterDigit
    }

    var isEmpty: Bool { prefix.isEmpty && raw.isEmpty && suffix.isEmpty }
    private var body: String { selection?.text ?? formatted ?? adjusted ?? word }
    private var japanese: Bool {
        body.unicodeScalars.contains { scalar in
            switch scalar.value {
            case 0x3040...0x30ff, 0x3400...0x9fff, 0x20000...0x323af: return true
            default: return false
            }
        }
    }

    private var useJapaneseMarks: Bool {
        if markdown { return false }
        if let form { return form == .hiragana || form == .katakana }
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

    mutating func apply(_ target: Form) -> Bool {
        guard !raw.isEmpty, !literal else { return false }
        if target == .latin {
            formatted = raw
        } else {
            let tail = target != .wideLatin && editing?.japanese == true ? editing : nil
            guard let output = offline_form(tail?.reading ?? raw, target.rawValue, tail == nil ? 0 : 1) else { return false }
            defer { offline_free(output) }
            formatted = (tail?.prefix ?? "") + String(cString: output)
        }
        selection = nil
        form = target
        return true
    }

    private mutating func clearForm() {
        form = nil
        formatted = nil
    }

    private mutating func updateWord() {
        clearForm()
        editing = nil
        adjusted = nil
        word = raw.isEmpty || literal ? raw : convert(raw)
        // Keep raw intact so the next letter can still turn the whole word into English.
        guard !literal, raw.count >= 5, word == raw, let display = offline_preview(raw) else { return }
        defer { offline_free(display) }
        adjusted = String(cString: display)
    }

    var range: NSRange {
        guard let selection else { return NSRange(location: text.utf16.count, length: 0) }
        var range = selection.range
        range.location += prefix.utf16.count
        return range
    }

    mutating func startSelection(space: Bool) -> Bool {
        if let form {
            var copy = self
            guard form == .hiragana || form == .katakana || form == .halfKana,
                  copy.apply(.hiragana), let kana = copy.formatted,
                  !kana.unicodeScalars.contains(where: { $0.isASCII }),
                  let state = Selection(raw, preview: kana, kanaPrefix: "") else { return false }
            selection = state
            return true
        }
        guard !literal, editing?.japanese != false,
              let state = Selection(raw, preview: word, adjusted: adjusted, kanaPrefix: editing?.prefix),
              !space || NSMaxRange(state.range) == body.utf16.count else { return false }
        selection = state
        return true
    }

    // The caller inserts the completed segment and marks the new one in the same key event.
    mutating func append(_ ch: Character) -> String? {
        var completed: String?
        if inCode && suffix.count < 128 {
            suffix.append(ch)
            return nil
        }
        if raw.isEmpty && prefix.isEmpty && ((suffix == "!" && ch == "[") || (suffix == "~" && ch == "~")) {
            prefix = suffix + String(ch)
            suffix = ""
            return nil
        }
        // Keep Japanese punctuation outside a code span independent of its contents.
        if !isEmpty && !inCode && ((ch == "`") != suffix.hasSuffix("`")) {
            let previous = text
            self = Composition()
            _ = append(ch)
            return previous
        }
        let letter = ch.isLetter || (ch == "-" && !raw.isEmpty && suffix.isEmpty)
        let boundary = letter && (selection != nil || form != nil || !suffix.isEmpty)
        if boundary || prefix.count + raw.count + suffix.count >= 128 {
            // A digit is delivered directly, so an operator may start a new segment.
            let keepASCII = !useJapaneseMarks && (literal || !suffix.isEmpty)
            let next: Continuation = inCode ? .code : .none
            completed = text
            self = Composition(context: next)
            literal = keepASCII
            if inCode { suffix.append(ch); return completed }
        }
        if letter {
            afterDigit = false
            raw.append(ch)
            updateWord()
        } else if raw.isEmpty && suffix.isEmpty && "[(.".contains(ch) {
            prefix.append(ch)
        } else {
            suffix.append(ch)
        }
        return completed
    }

    var hasSuffix: Bool { !suffix.isEmpty || (raw.isEmpty && !prefix.isEmpty) }

    mutating func prepareForDigit() {
        if raw.isEmpty && suffix.isEmpty { afterDigit = true }
    }

    mutating func backspace() {
        if !suffix.isEmpty {
            suffix.removeLast()
        } else if !raw.isEmpty {
            if !literal && editing == nil { editing = EditTail.load(raw, adjusted: adjusted != nil) }
            clearForm()
            if let unit = editing?.units.popLast(), let tail = editing, unit.length > 0, unit.length <= raw.count {
                raw.removeLast(unit.length)
                adjusted = nil
                word = tail.prefix + tail.reading
                if tail.units.isEmpty { editing = nil }
            } else {
                raw.removeLast()
                updateWord()
            }
        } else if !prefix.isEmpty {
            prefix.removeLast()
            if prefix == "!" || prefix == "~" { suffix = prefix; prefix = "" }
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
                             ("kyouha.`kanji`kinou.", "今日は。`kanji`昨日。"),
                             ("`kyouha`", "`kyouha`"), ("```rust", "```rust"), ("![]()", "![]()"),
                             ("[[kanji]]", "[[感じ]]"), ("[kanji](url)", "[感じ](url)"),
                             ("~~kanji~~", "~~感じ~~"), ("!=", "!="), ("~/", "~/"), (".env", ".env"), (".kyouha", "。今日は")] {
        _ = input(keys, expected)
    }
    for (key, mark) in zip(",.[]!?()~:;", "、。「」！？（）〜：；") {
        var single = input(String(key), String(mark))
        precondition(single.hasSuffix)
        single.backspace()
        precondition(single.isEmpty)
    }
    var typing = Composition()
    let frames = ["入", "入r", "入ry", "入りょ", "入りょk", "入力", "入力c", "入力ch", "入力ちゅ", "入力中"]
    for (index, key) in "nyuuryokuchuu".enumerated() {
        _ = typing.append(key)
        if index >= 3 { precondition(typing.text == frames[index - 3]) }
    }
    typing.backspace()
    precondition(typing.text == "にゅうりょくちゅ")
    for (raw, first, next) in [("utta", "売った", "打った"), ("itta", "言った", "行った"),
                               ("katta", "買った", "勝った"), ("kitte", "切って", "切手")] {
        var state = input(raw, first)
        precondition(state.startSelection(space: true))
        precondition(state.selection?.choice == first)
        state.selection?.cycle(1)
        precondition(state.text == next)
    }
    var edit = input("sakujo", "削除")
    edit.backspace()
    precondition(edit.text == "さく" && edit.startSelection(space: true))
    edit.selection?.cycle(1)
    precondition(edit.text == "咲く")
    edit.selection = nil
    for key in "jo" { _ = edit.append(key) }
    precondition(edit.text == "削除")
    for expected in ["さく", "さ", ""] {
        edit.backspace()
        precondition(edit.text == expected)
    }
    var mixedEdit = input("harnexusnosakujo", "harnexusの削除")
    for expected in ["harnexusのさく", "harnexusのさ", "harnexusの", "harnexus", "harnexu"] {
        mixedEdit.backspace()
        precondition(mixedEdit.text == expected)
    }
    var doubled = input("utta", "売った")
    doubled.backspace()
    precondition(doubled.text == "うっ")
    doubled.backspace()
    precondition(doubled.text == "う")
    for key in ["monitor", "dinner", "garageband", "harnexus", "sabiql", "Neovim", "useEffect", "task-dispatch"] {
        var english = Composition()
        for (index, ch) in key.enumerated() {
            _ = english.append(ch)
            precondition(english.text == convert(String(key.prefix(index + 1))))
        }
        precondition(english.text == key)
        for removed in 1...key.count {
            english.backspace()
            precondition(english.text == String(key.dropLast(removed)))
        }
    }
    var compound = input("nihongo", "日本語")
    for key in "nyuuryoku" {
        _ = compound.append(key)
        precondition(compound.text.hasPrefix("日本語"))
    }
    precondition(compound.text == "日本語入力")
    for (keys, expected) in [("nyuuryo.", "入りょ。"), ("[nyuuryo]", "「入りょ」"),
                             ("nyuuryo,kyouha.", "入りょ、今日は。"), ("monitor.", "monitor.")] {
        _ = input(keys, expected)
    }
    var partial = input("nyuuryo", "入りょ")
    precondition(partial.startSelection(space: true) && partial.text == "入りょ")
    precondition(partial.selection?.range == NSRange(location: 0, length: 3))
    partial.selection?.cycle(-1)
    precondition(partial.text == "nyuuryo")
    partial.selection?.cycle(1)
    partial.selection?.cycle(1)
    precondition(partial.text != "入りょ" && partial.text != "nyuuryo")
    partial.selection = nil
    precondition(partial.text == "入りょ")
    _ = partial.append("k")
    _ = partial.append("u")
    precondition(partial.text == "入力")
    var forms = input("sakujo", "削除")
    for (target, expected) in [(Composition.Form.hiragana, "さくじょ"), (.katakana, "サクジョ"),
                               (.halfKana, "ｻｸｼﾞｮ"), (.wideLatin, "ｓａｋｕｊｏ"), (.latin, "sakujo")] {
        precondition(forms.apply(target) && forms.text == expected)
    }
    precondition(forms.apply(.katakana) && forms.startSelection(space: true))
    forms.selection?.cycle(1)
    precondition(forms.text == "削除")
    precondition(forms.apply(.hiragana) && forms.text == "さくじょ")
    var formMixed = input("harnexusnosakujo", "harnexusの削除")
    precondition(formMixed.apply(.katakana) && formMixed.text == "harnexusノサクジョ")
    var box = Composition(context: input("-", "-").afterSpace)
    _ = box.append("[")
    precondition(box.text == "[")
    box = Composition(context: box.afterSpace)
    _ = box.append("]")
    precondition(box.text == "]")
    precondition(offline_terminal_prose("ls -la") == 0 && offline_terminal_prose("git --help") == 0)
    precondition(offline_terminal_prose("› ") == 1 && offline_terminal_prose("// ") == 1)
    precondition(offline_terminal_prose("let s = \"") == 1)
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
