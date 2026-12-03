/// Runs one confusable score request against a `ContinuationScorer` and names the event that goes back
/// to the reducer. The scorer sees the text before the pair word as the left context and the two
/// windows (typed, then swapped) as candidates, each with its leading separator (a space, or a comma and
/// a space before a German `dass` that has no comma in front of it).
public enum ConfusableScoreRunner {
    public static func run(candidate: ConfusableCandidate, token: Int,
                           scorer: any ContinuationScorer) async -> Event {
        do {
            let scores = try await scorer.score(
                left: candidate.leftContext,
                candidates: [" " + candidate.typedWindow, candidate.swappedScoringText])
            guard scores.count == 2 else { return .confusableScoreFailed(token: token, reason: .error) }
            return .confusableScored(token: token, typed: scores[0], swapped: scores[1])
        } catch ContinuationScorerError.notLoaded {
            return .confusableScoreFailed(token: token, reason: .notLoaded)
        } catch is CancellationError {
            return .confusableScoreFailed(token: token, reason: .cancelled)
        } catch {
            return .confusableScoreFailed(token: token, reason: .error)
        }
    }
}
