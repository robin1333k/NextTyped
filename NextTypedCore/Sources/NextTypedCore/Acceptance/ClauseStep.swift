/// Where "accept to the end of the clause" cuts the continuation buffer.
///
/// The cut sits after the first comma, semicolon, colon, `.`, `!` or `?` that follows a word
/// character and is followed by whitespace or the end of the text, the same shape of boundary the
/// clause stop uses. That rule keeps `3,5`, `3.500`, `12:30` and `a.b` whole. A boundary inside a
/// quotation the buffer itself opened does not count, so `"Ja, gern" sagte er.` is cut after `er.`.
/// A closing quote right behind the boundary stays with the accepted text.
public enum ClauseStep {
    private static let boundaries: Set<Character> = [",", ";", ":", ".", "!", "?"]
    private static let closingQuotes: Set<Character> = ["\"", "\u{201D}", "\u{00BB}", "\u{2019}"]
    private static let openingQuotes: Set<Character> = ["\u{201C}", "\u{00AB}"]

    /// The index just after the first clause boundary of `text`, including a closing quote that follows
    /// it, or nil when the text holds no boundary.
    public static func cutIndex(in text: String) -> String.Index? {
        var seenContent = false
        var openQuote = false
        var i = text.startIndex
        while i < text.endIndex {
            let c = text[i]
            let next = text.index(after: i)
            if c == "\"" { openQuote.toggle() }
            else if openingQuotes.contains(c) { openQuote = true }
            else if closingQuotes.contains(c) { openQuote = false }
            if c.isWordCharacter { seenContent = true }
            else if seenContent, !openQuote, boundaries.contains(c) {
                var end = next
                if end < text.endIndex, closingQuotes.contains(text[end]) { end = text.index(after: end) }
                if end == text.endIndex || text[end].isWhitespace { return end }
            }
            i = next
        }
        return nil
    }

    /// The accepted head and the remainder that stays in the buffer, or nil when `text` holds no
    /// boundary (the caller then accepts everything). With `holdingBackPunctuation` the boundary
    /// punctuation stays in the remainder instead of the head, as the full accept does under the
    /// trailing punctuation picker.
    public static func split(_ text: String, holdingBackPunctuation: Bool)
        -> (accepted: String, remainder: String)? {
        guard let cut = cutIndex(in: text) else { return nil }
        let head = String(text[..<cut])
        let tail = String(text[cut...])
        guard holdingBackPunctuation else { return (head, tail) }
        let (word, held) = WordTokenizer.splitTrailingPunctuation(from: head)
        return (word, held + tail)
    }
}
