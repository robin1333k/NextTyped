import Foundation

/// The languages the user says they write in, an ordered list of base tags (`de`, `en`). Every
/// language decision (spell correction, the language off switch) reads the recognizer through
/// ``constrain(_:)`` first, so a short German line the recognizer takes for English is still read as
/// German. The list holds language codes only, never typed text. Empty means no list: the recognizer's
/// answer stands as it always did.
public struct WritingLanguages: Equatable, Sendable {
    /// A stated language needs at least this probability among the recognizer's hypotheses before it
    /// replaces a confident answer outside the list. Below it the text is probably in some other
    /// language, and the reading stays as it is (fails open). A first value, not measured against a corpus.
    public static let minimumHypothesisProbability = 0.10

    /// Lowercased base tags, in the user's order, without duplicates.
    public let tags: [String]

    public var isEmpty: Bool { tags.isEmpty }

    public init(tags: [String] = []) {
        var seen = Set<String>()
        self.tags = tags.compactMap { tag in
            let base = LanguagePolicy.baseSubtag(tag.trimmingCharacters(in: .whitespaces))
            return base.isEmpty || !seen.insert(base).inserted ? nil : base
        }
    }

    /// The stored `writingLanguages` value: an array of tags. Anything else yields an empty list.
    public init(stored: Any?) {
        self.init(tags: (stored as? [Any])?.compactMap { $0 as? String } ?? [])
    }

    /// The array `init(stored:)` reads back.
    public var storedValue: [String] { tags }

    /// What ``constrain(_:)`` returns.
    public struct Constrained: Equatable, Sendable {
        public let reading: LanguageReading?
        /// Base tags of the top language before and after, when the list changed the answer.
        public let change: (from: String, to: String)?

        /// The `[gate]: language-constrained` line, or nil when nothing changed. Codes only.
        public var logLine: String? {
            change.map { "[gate]: language-constrained from=\($0.from) to=\($0.to)" }
        }

        public static func == (lhs: Constrained, rhs: Constrained) -> Bool {
            lhs.reading == rhs.reading && lhs.change?.from == rhs.change?.from && lhs.change?.to == rhs.change?.to
        }
    }

    /// Picks the best of the stated languages. The most likely hypothesis on the list wins, and the
    /// probabilities are renormalised among the hypotheses on the list, as the recognizer does with a
    /// language constraint. A top language that is on the list stays the top, now with the confidence
    /// it has among the languages the user writes in (a short German line the recognizer rates at 0.3
    /// becomes sure). With an empty list, or when no listed language reaches
    /// ``minimumHypothesisProbability``, the reading is returned unchanged and nothing is logged.
    public func constrain(_ reading: LanguageReading?) -> Constrained {
        guard let reading, !isEmpty else { return Constrained(reading: reading, change: nil) }
        let topBase = LanguagePolicy.baseSubtag(reading.tag)

        // The top two are always known, the hypotheses are whatever else the adapter passed.
        var merged: [String: Double] = [:]
        for hypothesis in reading.hypotheses {
            let base = LanguagePolicy.baseSubtag(hypothesis.tag)
            merged[base] = max(merged[base] ?? 0, hypothesis.probability)
        }
        merged[topBase] = max(merged[topBase] ?? 0, reading.probability)
        let inside = tags.compactMap { tag in merged[tag].map { (tag: tag, probability: $0) } }
            .sorted { $0.probability > $1.probability }
        guard let best = inside.first, best.probability >= Self.minimumHypothesisProbability else {
            return Constrained(reading: reading, change: nil)
        }
        let total = inside.reduce(0) { $0 + $1.probability }
        let runnerUp = inside.dropFirst().first?.probability ?? 0
        let narrowed = LanguageReading(
            tag: best.tag, probability: best.probability / total,
            runnerUpProbability: runnerUp / total, letterCount: reading.letterCount,
            hypotheses: reading.hypotheses)
        return Constrained(reading: narrowed, change: topBase == best.tag ? nil : (from: topBase, to: best.tag))
    }
}
