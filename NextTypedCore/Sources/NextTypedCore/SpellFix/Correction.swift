/// A proposed spelling/word correction for an already-typed word.
///
/// `charactersBackFromCaret` lets the app target locate the word to replace
/// relative to the caret without Core needing AX or a live text buffer.
public struct Correction: Equatable, Sendable {
    /// The misspelled word as the user typed it.
    public var original: String
    /// The proposed replacement.
    public var replacement: String
    /// How many characters back from the caret `original` begins (its length when
    /// the caret sits right after it).
    public var charactersBackFromCaret: Int
    /// Boundary characters (spaces, punctuation) typed after the correction was made. They count in
    /// `charactersBackFromCaret` and are written back after `replacement`, so accepting the
    /// correction replaces exactly the original word and leaves what followed it.
    public var typedAfter: String

    /// Which class of correction this is. Only a spelling correction counts toward the refusal memory
    /// and the kept-as-written list.
    public var kind: Kind

    public enum Kind: Equatable, Sendable {
        /// A word the spell checker (or the emoji path) corrects.
        case spelling
        /// A deterministic text rule, such as a doubled space.
        case mechanical(rule: MechanicalFixRuleID)
        /// A correctly spelled word of a confusable pair that the model scores worse than its partner
        /// in this context. It never feeds the spelling refusal memory or the kept-as-written list.
        case confusable(pair: ConfusablePair)
    }

    public init(original: String, replacement: String, charactersBackFromCaret: Int,
                typedAfter: String = "", kind: Kind = .spelling) {
        self.typedAfter = typedAfter
        self.kind = kind
        self.original = original
        self.replacement = replacement
        self.charactersBackFromCaret = charactersBackFromCaret
    }
}

extension Correction.Kind {
    /// A mechanical fix targets the characters just typed, so any further keystroke ends it. A spelling
    /// or confusable correction survives a typed boundary, which the reducer counts into
    /// `charactersBackFromCaret`, and ends on a typed letter.
    var goesStaleOnAnyKeystroke: Bool {
        switch self {
        case .mechanical: true
        case .spelling, .confusable: false
        }
    }
}
