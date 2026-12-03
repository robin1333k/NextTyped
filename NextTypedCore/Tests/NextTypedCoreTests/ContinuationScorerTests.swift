import Testing
@testable import NextTypedCore

/// The `ContinuationScorer` port contract: candidates in, one summed log-probability per candidate out,
/// in the order the candidates came in. The scorer here stands in for the model, a system boundary.
@Suite struct ContinuationScorerTests {

    /// Answers a fixed table, the way a model would answer the same text every time.
    struct TableScorer: ContinuationScorer {
        var table: [String: Double]
        func score(left: String, candidates: [String]) async throws -> [Double] {
            candidates.map { table[$0] ?? -50 }
        }
    }

    /// Answers one score too few, a broken implementation.
    struct ShortScorer: ContinuationScorer {
        func score(left: String, candidates: [String]) async throws -> [Double] {
            Array(candidates.map { _ in -1.0 }.dropLast())
        }
    }

    @Test func twoCandidatesComeBackWithTheirOwnScoresInOrder() async throws {
        let scorer = TableScorer(table: [" das in der": -25.3781, " dass in der": -37.6503])
        let scored = try await scorer.scored(left: "vielleicht ordnen wir", candidates: [" dass in der", " das in der"])
        #expect(scored == [
            ScoredCandidate(text: " dass in der", logProb: -37.6503),
            ScoredCandidate(text: " das in der", logProb: -25.3781),
        ])
    }

    @Test func theBestCandidateIsTheOneWithTheHighestLogProb() async throws {
        let scorer = TableScorer(table: [" their house": -4.0, " there house": -9.5])
        let scored = try await scorer.scored(left: "We went to", candidates: [" there house", " their house"])
        #expect(ScoredCandidate.best(of: scored)?.text == " their house")
    }

    @Test func noCandidatesHaveNoBest() {
        #expect(ScoredCandidate.best(of: []) == nil)
    }

    @Test func aScoreCountThatDoesNotMatchTheCandidatesIsAnError() async {
        await #expect(throws: ContinuationScorerError.scoreCountMismatch(candidates: 2, scores: 1)) {
            _ = try await ShortScorer().scored(left: "left", candidates: [" a", " b"])
        }
    }
}
