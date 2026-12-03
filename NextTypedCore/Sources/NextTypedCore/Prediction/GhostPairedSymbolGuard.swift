/// Output filter for a ghost that opens a quote or bracket it never closes. A base model often
/// stops mid-clause inside `(siehe Anhang` or `„Heimat`; accepting that leaves the user with an
/// open symbol to close by hand.
///
/// The guard seeds a stack with the symbols the prefix left open, then walks the ghost. A ghost
/// closer that matches the top of the stack pops it, so a ghost that closes what the prefix opened
/// is kept. An opener the ghost pushes and never closes cuts the ghost back to the text before that
/// opener, minus trailing whitespace. A stray closer and the apostrophe are ignored. A ghost left
/// without a word character is returned empty.
public enum GhostPairedSymbolGuard {
    public struct Verdict: Equatable, Sendable {
        public var text: String
        /// Characters removed; `nil` when nothing changed. Logged as `[gate]: ghost-unbalanced cut=<n>`.
        public var cut: Int?

        public init(text: String, cut: Int? = nil) {
            self.text = text
            self.cut = cut
        }
    }

    /// Opener to its accepted closers. The straight quote is its own opener and closer.
    private static let closers: [Character: [Character]] = [
        "(": [")"], "[": ["]"], "{": ["}"], "„": ["“", "”"], "“": ["”"],
    ]
    private static let straightQuote: Character = "\""

    /// How much of the prefix is read to find the open symbols.
    private static let prefixWindow = 4000

    private struct Open {
        let symbol: Character
        /// Offset in the continuation; `nil` for a symbol the prefix opened.
        let offset: Int?
    }

    public static func apply(to continuation: String, textBeforeCaret: String) -> Verdict {
        guard !continuation.isEmpty else { return Verdict(text: continuation) }

        var stack: [Open] = []
        var previous: Character?
        for c in textBeforeCaret.suffix(prefixWindow) {
            step(c, after: previous, offset: nil, &stack)
            previous = c
        }
        // The prefix's straight-quote parity is unreliable: the window can start inside a quoted
        // span, and a stray quote may be an unpaired mark. A ghost whose own straight quotes pair
        // up and whose first quote looks like an opener (after whitespace) is judged on its own, so
        // the prefix's open quote is dropped before the walk. A first quote glued to the previous
        // word looks like the closer of the prefix's quote and keeps the prefix quote on the stack.
        let (count, firstLooksLikeOpener) = ghostStraightQuotes(continuation, after: textBeforeCaret.last)
        if count > 0, count.isMultiple(of: 2), firstLooksLikeOpener {
            stack.removeAll { $0.symbol == straightQuote && $0.offset == nil }
        }
        previous = textBeforeCaret.last
        for (offset, c) in continuation.enumerated() {
            step(c, after: previous, offset: offset, &stack)
            previous = c
        }

        guard let cutAt = stack.compactMap(\.offset).min() else { return Verdict(text: continuation) }

        let kept = String(continuation.prefix(cutAt))
        let trimmed = String(kept.reversed().drop { $0.isWhitespace }.reversed())
        guard SuggestionValueGate.isRenderable(trimmed) else {
            return Verdict(text: "", cut: continuation.count)
        }
        return Verdict(text: trimmed, cut: continuation.count - trimmed.count)
    }

    /// A straight quote right after a digit is an inch or seconds mark (`27"`), not a quote,
    /// unless it closes an open straight quote (`"42"`).
    private static func isQuote(_ c: Character, after previous: Character?, closesOpen: Bool) -> Bool {
        guard c == straightQuote else { return false }
        return previous?.isNumber != true || closesOpen
    }

    private static func ghostStraightQuotes(_ text: String, after previous: Character?) -> (count: Int, firstLooksLikeOpener: Bool) {
        var count = 0
        var firstOpener = false
        var before = previous
        var open = false
        for c in text {
            if isQuote(c, after: before, closesOpen: open) {
                if count == 0 { firstOpener = before?.isWhitespace ?? true }
                count += 1
                open.toggle()
            }
            before = c
        }
        return (count, firstOpener)
    }

    private static func step(_ c: Character, after previous: Character?, offset: Int?, _ stack: inout [Open]) {
        let closesOpen = stack.last?.symbol == straightQuote
        if c == straightQuote, !isQuote(c, after: previous, closesOpen: closesOpen) { return }
        if let top = stack.last {
            if c == straightQuote, top.symbol == straightQuote {
                stack.removeLast()
                return
            }
            if closers[top.symbol]?.contains(c) == true {
                stack.removeLast()
                return
            }
        }
        if c == straightQuote || closers[c] != nil {
            stack.append(Open(symbol: c, offset: offset))
        }
    }
}
