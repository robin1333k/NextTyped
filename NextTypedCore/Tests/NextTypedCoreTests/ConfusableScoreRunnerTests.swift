import Testing
@testable import NextTypedCore

@Suite("ConfusableScoreRunner")
struct ConfusableScoreRunnerTests {
    private struct StubScorer: ContinuationScorer {
        var result: Result<[Double], any Error>
        func score(left: String, candidates: [String]) async throws -> [Double] { try result.get() }
    }

    /// Records what the runner asked for.
    private actor RecordingScorer: ContinuationScorer {
        private(set) var left: String?
        private(set) var candidates: [String] = []
        func score(left: String, candidates: [String]) async throws -> [Double] {
            self.left = left
            self.candidates = candidates
            return [-3.0, -1.5]
        }
    }

    private func candidate() -> ConfusableCandidate {
        let found = ConfusableCandidateFinder.find(
            textBeforeCaret: "Ich glaube das es morgen bestimmt regnet ", language: .language("de"))
        guard case .candidate(let c) = found else { fatalError("fixture must find a candidate") }
        return c
    }

    @Test func scoresTheTypedAndTheSwappedWindowAfterTheLeftContext() async {
        let scorer = RecordingScorer()
        _ = await ConfusableScoreRunner.run(candidate: candidate(), token: 7, scorer: scorer)
        #expect(await scorer.left == "Ich glaube")
        #expect(await scorer.candidates == [" das es morgen bestimmt regnet", ", dass es morgen bestimmt regnet"])
    }

    @Test func theDassReadingCarriesTheCommaTheTypedTextLeftOut() async {
        let scorer = RecordingScorer()
        _ = await ConfusableScoreRunner.run(candidate: candidate(), token: 7, scorer: scorer)
        #expect(await scorer.candidates.last == ", dass es morgen bestimmt regnet")
    }

    @Test func aSentenceStartTakesNoCommaBeforeDass() async {
        let found = ConfusableCandidateFinder.find(
            textBeforeCaret: "Es regnet. Das es morgen bestimmt regnet ", language: .language("de"))
        guard case .candidate(let c) = found else { Issue.record("no candidate"); return }
        let scorer = RecordingScorer()
        _ = await ConfusableScoreRunner.run(candidate: c, token: 7, scorer: scorer)
        #expect(await scorer.candidates.last == " Dass es morgen bestimmt regnet")
    }

    @Test(arguments: ["Er sagt:", "Er sagt;", "Er sagt (", "Er sagt \"", "Er sagt \u{201E}", "Ich glaube ,"])
    func noCommaAfterPunctuationThatForbidsIt(left: String) async {
        let found = ConfusableCandidateFinder.find(
            textBeforeCaret: left + " das es morgen bestimmt regnet ", language: .language("de"))
        guard case .candidate(let c) = found else { Issue.record("no candidate for \(left)"); return }
        #expect(c.swappedScoringText == " dass es morgen bestimmt regnet")
    }

    @Test func aCommaAlreadyTypedIsNotDoubled() async {
        let found = ConfusableCandidateFinder.find(
            textBeforeCaret: "Ich glaube, das es morgen bestimmt regnet ", language: .language("de"))
        guard case .candidate(let c) = found else { Issue.record("no candidate"); return }
        let scorer = RecordingScorer()
        _ = await ConfusableScoreRunner.run(candidate: c, token: 1, scorer: scorer)
        #expect(await scorer.left == "Ich glaube,")
        #expect(await scorer.candidates.last == " dass es morgen bestimmt regnet")
    }

    @Test func theDasReadingNeverGetsAComma() async {
        let found = ConfusableCandidateFinder.find(
            textBeforeCaret: "Ich glaube, dass es morgen bestimmt regnet ", language: .language("de"))
        guard case .candidate(let c) = found else { Issue.record("no candidate"); return }
        let scorer = RecordingScorer()
        _ = await ConfusableScoreRunner.run(candidate: c, token: 1, scorer: scorer)
        #expect(await scorer.candidates.last == " das es morgen bestimmt regnet")
    }

    @Test func twoScoresBecomeAScoredEventWithTheToken() async {
        let event = await ConfusableScoreRunner.run(
            candidate: candidate(), token: 7, scorer: StubScorer(result: .success([-3.0, -1.5])))
        #expect(event == .confusableScored(token: 7, typed: -3.0, swapped: -1.5))
    }

    @Test func noModelLoadedIsNotLoaded() async {
        let event = await ConfusableScoreRunner.run(
            candidate: candidate(), token: 2,
            scorer: StubScorer(result: .failure(ContinuationScorerError.notLoaded)))
        #expect(event == .confusableScoreFailed(token: 2, reason: .notLoaded))
    }

    @Test func aCancelledScoreIsCancelled() async {
        let event = await ConfusableScoreRunner.run(
            candidate: candidate(), token: 3, scorer: StubScorer(result: .failure(CancellationError())))
        #expect(event == .confusableScoreFailed(token: 3, reason: .cancelled))
    }

    @Test func anyOtherFailureIsAnError() async {
        let empty = await ConfusableScoreRunner.run(
            candidate: candidate(), token: 4,
            scorer: StubScorer(result: .failure(ContinuationScorerError.emptyLeft)))
        let wrongCount = await ConfusableScoreRunner.run(
            candidate: candidate(), token: 5, scorer: StubScorer(result: .success([-1.0])))
        #expect(empty == .confusableScoreFailed(token: 4, reason: .error))
        #expect(wrongCount == .confusableScoreFailed(token: 5, reason: .error))
    }
}
