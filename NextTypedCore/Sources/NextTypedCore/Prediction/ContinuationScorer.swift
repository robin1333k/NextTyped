/// Scores candidate continuations of one left context with the loaded model: for each candidate, the sum
/// of the log-probabilities of its tokens after `left`. A higher score means the model finds that
/// continuation more likely. A confusable-word check compares two spellings this way ("das" against
/// "dass" after the same words).
///
/// Prompt rules match a forward predict: raw text, no BOS token, no chat template, and `left` loses its
/// trailing whitespace (the flush prefix). `left` and each candidate are encoded separately and the
/// candidate tokens follow the left tokens, so a candidate carries its own leading space (" dass").
///
/// Implementations honour cancellation: a typing predict always goes first, and a predict that arrives
/// while a score runs cancels the score with `CancellationError`. The caller then shows nothing.
public protocol ContinuationScorer: Sendable {
    /// One score per candidate, in the order of `candidates`. Throws `ContinuationScorerError.notLoaded`
    /// when no model is loaded; a score never starts a load.
    func score(left: String, candidates: [String]) async throws -> [Double]
}

public enum ContinuationScorerError: Error, Equatable, Sendable {
    /// No model is loaded, or it is still loading. The scorer does not load one.
    case notLoaded
    /// `left` is empty after the trailing whitespace is stripped: no token comes before the first
    /// candidate token, so the model has nothing to predict it from.
    case emptyLeft
    /// The scorer answered a different number of scores than it was given candidates.
    case scoreCountMismatch(candidates: Int, scores: Int)
}

/// One candidate continuation with its summed log-probability.
public struct ScoredCandidate: Equatable, Sendable {
    public var text: String
    public var logProb: Double

    public init(text: String, logProb: Double) {
        self.text = text
        self.logProb = logProb
    }

    /// The candidate with the highest log-probability; the first one on a tie, `nil` for none.
    public static func best(of scored: [ScoredCandidate]) -> ScoredCandidate? {
        scored.reduce(nil) { best, next in
            guard let best else { return next }
            return next.logProb > best.logProb ? next : best
        }
    }
}

public extension ContinuationScorer {
    /// `score(left:candidates:)` with each score paired to its candidate. Throws
    /// `scoreCountMismatch` when the scorer broke the one-score-per-candidate contract.
    func scored(left: String, candidates: [String]) async throws -> [ScoredCandidate] {
        let scores = try await score(left: left, candidates: candidates)
        guard scores.count == candidates.count else {
            throw ContinuationScorerError.scoreCountMismatch(candidates: candidates.count, scores: scores.count)
        }
        return zip(candidates, scores).map { ScoredCandidate(text: $0, logProb: $1) }
    }
}
