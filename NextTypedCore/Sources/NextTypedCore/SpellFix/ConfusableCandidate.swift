/// A pair word the model may score against its partner, with everything the scoring and the strike need.
public struct ConfusableCandidate: Equatable, Sendable {
    public let pair: ConfusablePair
    /// Up to 40 words before the pair word, as typed.
    public let leftContext: String
    /// The pair word and the four words after it, as typed.
    public let typedWindow: String
    /// The same window with the pair word swapped for its partner, case kept.
    public let swappedWindow: String
    /// What accepting writes: `original` is the pair word, `replacement` its partner, and `typedAfter`
    /// holds everything typed after the pair word, so a replace leaves it unchanged.
    public let correction: Correction

    public init(pair: ConfusablePair, leftContext: String, typedWindow: String, swappedWindow: String,
                correction: Correction) {
        self.pair = pair
        self.leftContext = leftContext
        self.typedWindow = typedWindow
        self.swappedWindow = swappedWindow
        self.correction = correction
    }
}

extension ConfusableCandidate {
    /// The swapped window as the scorer reads it, with its leading separator. German needs a comma before
    /// `dass`, and a writer who mistypes `das` often leaves that comma out too, so the `dass` reading
    /// carries it unless the left context already ends in one. Without it the 4B scored the canonical
    /// sentence at -0.38 (typed preferred); with it, 0.97.
    public var swappedScoringText: String {
        let needsComma = pair.language == "de" && correction.replacement.lowercased() == "dass"
            && !takesNoCommaAfter(leftContext)
        return (needsComma ? ", " : " ") + swappedWindow
    }

    /// A left context that is empty, ends a sentence or line, already ends in a comma (a stray space before
    /// it is ignored), or ends in a colon, semicolon, opening bracket or opening quote starts the pair
    /// word a new clause or sits in a spot where a comma does not belong, so the scored text takes none.
    private func takesNoCommaAfter(_ text: String) -> Bool {
        guard let last = text.last(where: { $0 != " " }) else { return true }
        return ",.!?:;(\n\"\u{201C}\u{201E}\u{00AB}\u{2018}\u{201A}[{".contains(last)
    }
}

/// Finds the pair word whose scoring window the user just completed.
public enum ConfusableCandidateFinder {
    /// Words after the pair word in the scoring window.
    public static let rightWords = 4
    /// Words of left context the model reads.
    public static let maxLeftWords = 40

    public enum Outcome: Equatable, Sendable {
        case candidate(ConfusableCandidate)
        /// A pair word with four words after it, but a sentence end or clause punctuation falls before
        /// the fourth word (`[gate]: confusable-short-window`).
        case shortWindow
        case none

        public var gateToken: String? {
            if case .shortWindow = self { return "confusable-short-window" }
            return nil
        }
    }

    /// `textBeforeCaret` must end right after the fourth word after a pair word: at most trailing
    /// whitespace or punctuation past the word, never a word being typed. An unsure language gives none.
    public static func find(textBeforeCaret text: String, language: SpellLanguageVerdict,
                            table: ConfusablePairTable = .shipped) -> Outcome {
        guard case .language(let tag) = language else { return .none }
        let base = String(tag.split(separator: "-").first ?? "").lowercased()
        guard let last = text.last, last.isWhitespace || isBoundaryPunctuation(last) else { return .none }

        let tokens = tokenize(text)
        guard tokens.count >= rightWords + 1 else { return .none }
        guard core(of: tokens[tokens.count - 1], in: text) != nil else { return .none }
        let pairIndex = tokens.count - rightWords - 1
        let token = tokens[pairIndex]
        guard let core = core(of: token, in: text),
              let pair = table.pair(containing: String(text[core]), language: base),
              let partner = pair.partner(of: String(text[core])) else { return .none }

        // The pair word and the next three words may not end in clause or sentence punctuation.
        for t in tokens[pairIndex..<(tokens.count - 1)] {
            if let lastChar = text[t].last, isClausePunctuation(lastChar) { return .shortWindow }
        }

        let typedWord = String(text[core])
        let replacement = matchCase(of: typedWord, applyingTo: partner)
        let windowStart = token.lowerBound
        let windowEnd = tokens[tokens.count - 1].upperBound
        let typedWindow = String(text[windowStart..<windowEnd])
        let swappedWindow = String(text[windowStart..<core.lowerBound]) + replacement
            + String(text[core.upperBound..<windowEnd])

        let leftStart = tokens[max(0, pairIndex - maxLeftWords)].lowerBound
        let leftContext = String(text[leftStart..<windowStart]).trimmingTrailingWhitespace()

        let typedAfter = String(text[core.upperBound...])
        let correction = Correction(original: typedWord, replacement: replacement,
                                    charactersBackFromCaret: typedWord.count + typedAfter.count,
                                    typedAfter: typedAfter, kind: .confusable(pair: pair))
        return .candidate(ConfusableCandidate(pair: pair, leftContext: leftContext,
                                              typedWindow: typedWindow, swappedWindow: swappedWindow,
                                              correction: correction))
    }

    /// `Das` gives `Dass`, `DAS` gives `DASS`, `das` gives `dass`.
    static func matchCase(of original: String, applyingTo replacement: String) -> String {
        if original.count > 1, original == original.uppercased(), original != original.lowercased() {
            return replacement.uppercased()
        }
        if original.first?.isUppercase == true {
            return replacement.prefix(1).uppercased() + replacement.dropFirst()
        }
        return replacement
    }

    private static func tokenize(_ text: String) -> [Range<String.Index>] {
        var ranges: [Range<String.Index>] = []
        var start: String.Index?
        var index = text.startIndex
        while index < text.endIndex {
            if text[index].isWhitespace {
                if let s = start { ranges.append(s..<index); start = nil }
            } else if start == nil {
                start = index
            }
            index = text.index(after: index)
        }
        if let s = start { ranges.append(s..<text.endIndex) }
        return ranges
    }

    /// The letters of a token without edge punctuation. Apostrophes inside stay.
    private static func core(of token: Range<String.Index>, in text: String) -> Range<String.Index>? {
        var lower = token.lowerBound
        var upper = token.upperBound
        while lower < upper, !text[lower].isLetter, !text[lower].isNumber { lower = text.index(after: lower) }
        while lower < upper {
            let before = text.index(before: upper)
            if text[before].isLetter || text[before].isNumber { break }
            upper = before
        }
        return lower < upper ? lower..<upper : nil
    }

    private static func isClausePunctuation(_ c: Character) -> Bool { ".,;:!?…".contains(c) }

    private static func isBoundaryPunctuation(_ c: Character) -> Bool {
        isClausePunctuation(c) || "\"')]}»“”’".contains(c)
    }
}

private extension String {
    func trimmingTrailingWhitespace() -> String {
        var s = Substring(self)
        while let l = s.last, l.isWhitespace { s = s.dropLast() }
        return String(s)
    }
}
