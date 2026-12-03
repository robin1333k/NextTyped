/// Drops a spelling correction for a word the user already wrote earlier in the same text.
///
/// A name, a term or a product that occurs earlier is far more likely meant than mistyped, so the
/// dictionary's guess would be the first wrong strike. The match is exact (case-sensitive) and on
/// whole words. The occurrence must lie outside the word being typed, so the word never vetoes
/// itself, and a word of one or two letters is never vetoed. Nothing is stored: this is a gate.
public enum SpellVeto {
    /// The correction to show, or `nil` when the corrected word occurs earlier in `prefix` or in
    /// `windowContext`. `prefix` is the text before the caret with the typed word at its end.
    public static func apply(correction: Correction, prefix: String, windowContext: String?) -> Correction? {
        let word = correction.original
        guard word.count >= 3 else { return correction }
        let earlier = String(prefix.dropLast(correction.charactersBackFromCaret))
        if containsWholeWord(word, in: earlier) { return nil }
        if let window = windowContext, containsWholeWord(word, in: window) { return nil }
        return correction
    }

    private static func containsWholeWord(_ word: String, in text: String) -> Bool {
        var searchStart = text.startIndex
        while let range = text.range(of: word, options: .literal, range: searchStart..<text.endIndex) {
            let before = range.lowerBound == text.startIndex ? nil : text[text.index(before: range.lowerBound)]
            let after = range.upperBound == text.endIndex ? nil : text[range.upperBound]
            if !(before.map(isWordCharacter) ?? false) && !(after.map(isWordCharacter) ?? false) { return true }
            searchStart = text.index(after: range.lowerBound)
        }
        return false
    }

    private static func isWordCharacter(_ c: Character) -> Bool { c.isLetter || c.isNumber }
}
