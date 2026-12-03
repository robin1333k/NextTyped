/// Two correctly spelled words people mix up, such as `their` and `there`. A pair belongs to one
/// language and is symmetric: either word can be the typo of the other.
public struct ConfusablePair: Hashable, Sendable {
    /// Base language tag, `de` or `en`.
    public let language: String
    public let first: String
    public let second: String

    public init(language: String, first: String, second: String) {
        self.language = language
        self.first = first
        self.second = second
    }

    /// The pair as written in logs and the probe corpus, such as `das/dass`.
    public var name: String { "\(first)/\(second)" }

    /// Minimum log-prob gain the swapped window needs when it would write `replacement`. German `dass`
    /// is scored with a comma and the 4B's gain on a mistyped `das` is small (0.97 on a four-word
    /// window) while a correct `das` never gains more than -2.8 in 135 sampled rows, so that direction
    /// needs only 0.5. The opposite direction (a typed `dass` offered `das`) has no measured corpus, so it
    /// keeps the default, as do the other pairs.
    public func margin(replacing replacement: String) -> Double {
        language == "de" && name == "das/dass" && replacement.lowercased() == "dass"
            ? 0.5 : ConfusableVerdict.defaultMargin
    }

    /// The other word of the pair, or `nil` when `word` is neither (compared case-folded).
    public func partner(of word: String) -> String? {
        let folded = word.lowercased()
        if folded == first { return second }
        if folded == second { return first }
        return nil
    }
}

/// The pairs the fix may offer: the four the probe measured with a margin of at least 2.0 log-prob.
/// The thin pairs (`seit`/`seid` has 33 occurrences, which bounds its false-fix rate only to about 9 %;
/// `your`/`you're`, `affect`/`effect`, `its`/`it's` have too few) stay out until a corpus supports them.
public struct ConfusablePairTable: Sendable, Equatable {
    public let pairs: [ConfusablePair]

    public init(pairs: [ConfusablePair]) { self.pairs = pairs }

    public static let shipped = ConfusablePairTable(pairs: [
        ConfusablePair(language: "de", first: "das", second: "dass"),
        ConfusablePair(language: "de", first: "wieder", second: "wider"),
        ConfusablePair(language: "en", first: "their", second: "there"),
        ConfusablePair(language: "en", first: "then", second: "than"),
    ])

    /// The pair that holds `word` (case-folded) in `language`, or `nil`.
    public func pair(containing word: String, language: String) -> ConfusablePair? {
        pairs.first { $0.language == language && $0.partner(of: word) != nil }
    }
}

/// Whether the swapped window beats the typed one by enough to show the strike.
public enum ConfusableVerdict: Equatable, Sendable {
    case show
    case hold

    /// Minimum log-prob gain of the swapped window over the typed one. With 2.0 the probe found no
    /// false fix on the four shipped pairs.
    public static let defaultMargin = 2.0

    /// `show` only when `swappedScore - typedScore >= margin`. Both scores are the summed log-probability
    /// of the same-length window, so they compare directly.
    public static func decide(typedScore: Double, swappedScore: Double,
                              margin: Double = defaultMargin) -> ConfusableVerdict {
        swappedScore - typedScore >= margin ? .show : .hold
    }
}

/// Session-only memory of refused confusable fixes. A refusal covers one pair word at one place, so the
/// same strike does not come back at that caret. It never counts toward the spelling ignore list and is
/// never stored.
public struct ConfusableRefusalLedger: Equatable, Sendable {
    public static let capacity = 32

    private struct Place: Equatable, Sendable {
        let word: String
        let leftContext: String
        let typedAfter: String
    }

    private var places: [Place] = []

    public init() {}

    private static func place(_ candidate: ConfusableCandidate) -> Place {
        Place(word: candidate.correction.original.lowercased(), leftContext: candidate.leftContext,
              typedAfter: candidate.correction.typedAfter)
    }

    public mutating func recordRefusal(of candidate: ConfusableCandidate) {
        let place = Self.place(candidate)
        guard !places.contains(place) else { return }
        places.append(place)
        if places.count > Self.capacity { places.removeFirst(places.count - Self.capacity) }
    }

    public func isRefused(_ candidate: ConfusableCandidate) -> Bool {
        places.contains(Self.place(candidate))
    }

    public mutating func clear() { places.removeAll() }
}
