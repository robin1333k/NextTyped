import Foundation

/// One stored sentence of the user's own writing — the channel that transfers **voice** into a base
/// completion model (the `windowContext` eval showed prose lifts acceptance where word-bags do not).
public struct StyleExemplar: Codable, Equatable, Sendable {
    /// The sentence as the user wrote it.
    public var text: String
    /// Monotonic **capture ordinal**, not a wall-clock date: Core stays time-free, and LRU eviction plus
    /// the retrieval recency term only ever need an *order*.
    public var capturedAt: Int
    /// Dominant language tag, set by the App at capture (`NLLanguageRecognizer`). Stored now so a
    /// **language-selective ship** needs no re-learn; nothing filters on it yet.
    public var language: String?

    public init(text: String, capturedAt: Int, language: String? = nil) {
        self.text = text
        self.capturedAt = capturedAt
        self.language = language
    }
}

/// A characteristic term's running weight. `score` is recency-decayed frequency, `lastSeenAt` the capture
/// ordinal of its most recent occurrence (the eviction tie-break).
public struct TermStat: Codable, Equatable, Sendable {
    public var score: Double
    public var lastSeenAt: Int

    public init(score: Double, lastSeenAt: Int) {
        self.score = score
        self.lastSeenAt = lastSeenAt
    }
}

/// The **style profile**: what NextTyped has learned from the user's own text, as two
/// blended signals — sentence **exemplars** (voice, §5) and a **characteristic-term table**
/// (vocabulary, §6) — plus the capture ordinal that orders both.
///
/// Pure, `Codable`, and time-free. The App owns everything this deliberately does not know about:
/// *where* the text came from (own-inserted capture only — the trust invariant lives at the capture
/// site), when it is committed, and how the file is encrypted at rest.
///
/// The one behaviour worth stating twice: a **deduplicated sentence still counts its terms**. Repeated
/// greetings and sign-offs must not flood the exemplar store — their voice signal is captured once — but
/// their *frequency* signal is exactly what makes their vocabulary characteristic (§5).
public struct StyleProfile: Codable, Equatable, Sendable {
    /// Sentence exemplars, oldest first (so eviction is `removeFirst`).
    public var exemplars: [StyleExemplar] = []
    /// Characteristic terms → recency-decayed weight, keyed lowercased.
    public var terms: [String: TermStat] = [:]
    /// The capture ordinal. Advanced once per `ingest`, i.e. once per committed field.
    public var clock: Int = 0
    /// Words the user kept as written against a spelling correction (the ignore list of
    /// `SpellRefusalLedger`, case-folded). A refused correction is the user's own typed text left
    /// standing, so it is a style-forming source. Not an exemplar and not a term: nothing in retrieval
    /// reads it, and `reset()` clears it with the rest.
    public var keptAsWritten: Set<String> = []
    /// Terms the user removed from the learned list, lowercased. `countTerms` skips them, so the next
    /// capture does not learn the same term again. Cleared by `reset()`.
    public var forgotten: Set<String> = []

    /// True while nothing is stored: no sentence, no term, no kept word and no forgotten term. The
    /// Privacy pane disables its delete row on this, so a file that still holds forgotten terms can
    /// be deleted.
    public var isEmpty: Bool {
        exemplars.isEmpty && terms.isEmpty && keptAsWritten.isEmpty && forgotten.isEmpty
    }

    /// True while the learned-profile list has a row to show. The forgotten set is never listed.
    public var hasLearnedItems: Bool { !(exemplars.isEmpty && terms.isEmpty && keptAsWritten.isEmpty) }

    enum CodingKeys: String, CodingKey { case exemplars, terms, clock, keptAsWritten, forgotten }

    /// `keptAsWritten` and `forgotten` are read with `decodeIfPresent`, so a profile written before
    /// those fields existed still loads.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        exemplars = try c.decode([StyleExemplar].self, forKey: .exemplars)
        terms = try c.decode([String: TermStat].self, forKey: .terms)
        clock = try c.decode(Int.self, forKey: .clock)
        keptAsWritten = try c.decodeIfPresent(Set<String>.self, forKey: .keptAsWritten) ?? []
        forgotten = try c.decodeIfPresent(Set<String>.self, forKey: .forgotten) ?? []
    }

    /// Remember a word the user kept as written. Returns `true` when it was new.
    @discardableResult
    public mutating func keepAsWritten(_ word: String) -> Bool {
        keptAsWritten.insert(word.lowercased()).inserted
    }

    /// Remove one stored sentence by its position in `exemplars` (oldest first). Returns `false` for an
    /// index that is out of range.
    @discardableResult
    public mutating func removeExemplar(at index: Int) -> Bool {
        guard exemplars.indices.contains(index) else { return false }
        exemplars.remove(at: index)
        return true
    }

    /// Remove a term and remember it in `forgotten`, so the next capture does not learn it again.
    /// Returns `false` when the profile holds no such term.
    @discardableResult
    public mutating func removeTerm(_ term: String) -> Bool {
        let key = term.lowercased()
        guard terms.removeValue(forKey: key) != nil else { return false }
        forgotten.insert(key)
        return true
    }

    /// Remove a word from the kept-as-written list. Returns `false` when it was not there.
    @discardableResult
    public mutating func removeKeptWord(_ word: String) -> Bool {
        keptAsWritten.remove(word.lowercased()) != nil
    }

    // MARK: Tunables (at their lower/middle end)

    /// ~1000–2000 exemplars (§5).
    public static let exemplarCap = 1500
    /// ~500–1000 terms (§6).
    public static let termCap = 800
    /// Below this the profile injects **nothing** (§9): a single sentence would skew rather than prime,
    /// so first-run is a clean no-op instead of a wrong guess.
    public static let minimumExemplars = 3
    /// Shortest clause worth keeping as a voice sample. "Danke!" is a reflex, not a style signal.
    static let minimumExemplarWords = 3
    /// Per-commit multiplicative decay on every term score. Keeps *current* vocabulary dominant as style
    /// drifts, which is why §5 needs no hard staleness cutoff.
    static let decayPerCommit = 0.99
    /// Token-set Jaccard at or above which an incoming exemplar is a near-duplicate (§5).
    static let duplicateJaccard = 0.85
    /// A shorter exemplar that is a word-prefix of a longer one is a duplicate once it is at least this
    /// many words (below it, a shared opening is coincidence, not repetition).
    static let prefixDuplicateWords = 5

    public init() {}

    /// True once the store holds enough to be worth injecting (§9). Below it the provider returns `nil`
    /// and the prompt is byte-identical to the no-personalization path.
    public var hasEnoughToInject: Bool { exemplars.count >= Self.minimumExemplars }

    /// The characteristic terms, strongest first.
    public var characteristicTerms: [String] {
        terms.sorted {
            $0.value.score != $1.value.score ? $0.value.score > $1.value.score : $0.key < $1.key
        }.map(\.key)
    }

    /// Learn from one field's worth of **own-inserted** text: segment it into clauses, add the new
    /// exemplars, and count every clause's terms (deduped sentences included).
    ///
    /// - Parameter language: the App's `NLLanguageRecognizer` verdict for the whole buffer, stamped onto
    ///   each exemplar for the future language-selective gate.
    public mutating func ingest(ownText: String, language: String? = nil) {
        let clauses = Self.segment(ownText)
        guard !clauses.isEmpty else { return }
        clock += 1
        decayTerms()
        // Tokenize the stored exemplars ONCE per commit, not once per candidate clause: the dedup test is
        // a scan over the whole store, and re-tokenizing 1500 sentences per clause turned a
        // few-milliseconds off-path commit into a visible one.
        var storedTokens = exemplars.map { Self.tokens($0.text) }
        for clause in clauses {
            countTerms(in: clause)
            insert(clause, language: language, storedTokens: &storedTokens)
        }
        evictTerms()
        evictExemplars()
    }

    /// Forget everything (the Privacy-pane reset, which is what makes the reset irreversible).
    public mutating func reset() {
        exemplars = []
        terms = [:]
        clock = 0
        keptAsWritten = []
        forgotten = []
    }

    // MARK: Segmentation

    /// Cut an own-inserted stream into exemplar-sized clauses with the **existing** `ClauseStop` boundary
    /// rule.
    ///
    /// The trailing fragment with no boundary yet is **dropped**: focus left mid-sentence, and half a
    /// sentence is not a voice sample.
    public static func segment(_ text: String) -> [String] {
        var rest = Substring(text)
        var clauses: [String] = []
        while !rest.isEmpty {
            guard let clause = ClauseStop.firstClause(String(rest)) else { break }
            let trimmed = clause.trimmingCharacters(in: .whitespacesAndNewlines)
            if WordTokenizer.wordCount(trimmed) >= minimumExemplarWords {
                clauses.append(trimmed)
            }
            rest = rest.dropFirst(clause.count)
            // `firstClause` excludes the newline it stopped at, so skip the boundary run explicitly or
            // the next iteration would re-read the same (now content-free) prefix and never terminate.
            while let first = rest.first, first.isWhitespace || first.isNewline { rest = rest.dropFirst() }
        }
        return clauses
    }

    // MARK: Store A — exemplars

    private mutating func insert(_ clause: String, language: String?, storedTokens: inout [[String]]) {
        let incoming = Self.tokens(clause)
        guard !incoming.isEmpty else { return }
        let key = incoming.joined(separator: " ")
        for existing in storedTokens {
            if Self.isDuplicate(incoming: incoming, incomingKey: key, existing: existing) { return }
        }
        exemplars.append(StyleExemplar(text: clause, capturedAt: clock, language: language))
        storedTokens.append(incoming)
    }

    /// The §5 near-duplicate rule, in three tiers: normalized equality (case / whitespace / final
    /// punctuation), high token-set overlap, and word-prefix containment. The pre-existing
    /// exact-immediate-repeat check the harvest uses is insufficient — sign-offs vary by a word.
    static func isDuplicate(incoming: [String], incomingKey: String, existing: [String]) -> Bool {
        if incomingKey == existing.joined(separator: " ") { return true }

        let a = Set(incoming), b = Set(existing)
        let union = a.union(b).count
        if union > 0, Double(a.intersection(b).count) / Double(union) >= duplicateJaccard { return true }

        let (shorter, longer) = incoming.count <= existing.count ? (incoming, existing) : (existing, incoming)
        if shorter.count >= prefixDuplicateWords, longer.starts(with: shorter) { return true }

        return false
    }

    private mutating func evictExemplars() {
        guard exemplars.count > Self.exemplarCap else { return }
        // LRU by capture time. `exemplars` is append-ordered, so the head *is* the oldest.
        exemplars.removeFirst(exemplars.count - Self.exemplarCap)
    }

    // MARK: Store B — terms

    private mutating func decayTerms() {
        for (term, stat) in terms {
            terms[term] = TermStat(score: stat.score * Self.decayPerCommit, lastSeenAt: stat.lastSeenAt)
        }
    }

    private mutating func countTerms(in clause: String) {
        let tokens = Self.tokens(clause)
        for (index, token) in tokens.enumerated() {
            guard Self.isCharacteristic(token) else { continue }
            if !forgotten.contains(token) { bump(token) }
            // Bigrams catch multi-word names ("Claude Desktop"). Only when BOTH halves are
            // characteristic — pairing a function word with a term ("in Claude") is not a phrase.
            let next = index + 1
            if next < tokens.count, Self.isCharacteristic(tokens[next]) {
                let phrase = token + " " + tokens[next]
                if !forgotten.contains(phrase) { bump(phrase) }
            }
        }
    }

    private mutating func bump(_ term: String) {
        let previous = terms[term]?.score ?? 0
        terms[term] = TermStat(score: previous + 1, lastSeenAt: clock)
    }

    /// Characteristic = long enough, not a bare number, and absent from the **union** EN+DE common-word
    /// denylist (§6).
    static func isCharacteristic(_ token: String) -> Bool {
        guard token.count >= CommonWords.minimumTermLength else { return false }
        guard token.contains(where: { $0.isLetter }) else { return false }
        return !CommonWords.union.contains(token)
    }

    private mutating func evictTerms() {
        guard terms.count > Self.termCap else { return }
        let ranked = terms.sorted {
            $0.value.score != $1.value.score
                ? $0.value.score < $1.value.score
                : $0.value.lastSeenAt < $1.value.lastSeenAt
        }
        for (term, _) in ranked.prefix(terms.count - Self.termCap) { terms.removeValue(forKey: term) }
    }

    // MARK: Tokenization

    /// Lowercased word tokens: letters and digits only, everything else a separator. Used for dedup,
    /// term extraction and retrieval scoring, so all three agree on what a "word" is. Deliberately not
    /// `WordTokenizer` (which splits on whitespace only, keeping punctuation glued on for `Tab`-accept).
    static func tokens(_ text: String) -> [String] {
        text.lowercased()
            .split(whereSeparator: { !($0.isLetter || $0.isNumber) })
            .map(String.init)
    }
}
