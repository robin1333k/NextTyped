/// Output gate for the user's "Never suggest" list. A ghost that contains a listed word or phrase
/// is cut before that entry; the text in front of it stays exactly as the model wrote it. If the
/// cut leaves nothing renderable, the ghost is hidden.
///
/// Matching is case-folded and whole-word: "Foo" does not match "Football". A phrase matches only
/// when its words follow each other in order. A match that starts in the word fragment already
/// typed (prefix "Fo", ghost "o office") counts, so a half-typed entry is not waved through.
public enum BlockedWordGuard {
    public struct Verdict: Equatable, Sendable {
        /// The continuation to use: unchanged, cut before the entry, or `""`.
        public var text: String
        /// Characters of the continuation kept and removed; `nil` when nothing was changed.
        /// Logged as counts only, never the word.
        public var counts: (kept: Int, cut: Int)?

        public static func == (lhs: Verdict, rhs: Verdict) -> Bool {
            lhs.text == rhs.text && lhs.counts?.kept == rhs.counts?.kept && lhs.counts?.cut == rhs.counts?.cut
        }
    }

    struct Token {
        let text: String
        let start: Int
        let end: Int
    }

    public static func apply(to continuation: String, textBeforeCaret: String,
                             list: BlockedWordList) -> Verdict {
        guard !continuation.isEmpty, !list.isEmpty else { return Verdict(text: continuation) }

        // Enough of the prefix to hold a phrase that straddles the caret.
        let tail = String(textBeforeCaret.suffix(BlockedWordList.maxEntryLength * 2))
        let chars = Array(tail + continuation)
        let tailCount = tail.count
        let tokens = tokenize(chars)
        let phrases = list.entries.map { tokenize(Array($0)).map(\.text) }

        var cutAt: Int?
        for (index, _) in tokens.enumerated() {
            for phrase in phrases where !phrase.isEmpty && index + phrase.count <= tokens.count {
                let window = tokens[index..<(index + phrase.count)]
                guard zip(window, phrase).allSatisfy({ $0.text == $1 }) else { continue }
                guard window.last!.end > tailCount else { continue }
                let start = max(window.first!.start, tailCount) - tailCount
                cutAt = min(cutAt ?? start, start)
            }
        }
        guard let cutAt else { return Verdict(text: continuation) }

        let kept = String(continuation.prefix(cutAt))
        let trimmed = String(kept.reversed().drop { $0.isWhitespace }.reversed())
        let text = SuggestionValueGate.isRenderable(trimmed) ? trimmed : ""
        return Verdict(text: text, counts: (kept: text.count, cut: continuation.count - text.count))
    }

    static func tokenize(_ chars: [Character]) -> [Token] {
        var tokens: [Token] = []
        var i = 0
        while i < chars.count {
            guard chars[i].isLetter || chars[i].isNumber else { i += 1; continue }
            var j = i
            while j < chars.count, chars[j].isLetter || chars[j].isNumber { j += 1 }
            tokens.append(Token(text: String(chars[i..<j]).lowercased(), start: i, end: j))
            i = j
        }
        return tokens
    }
}
