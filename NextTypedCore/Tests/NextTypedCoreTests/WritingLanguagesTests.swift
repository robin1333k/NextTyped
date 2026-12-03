import Testing
@testable import NextTypedCore

@Suite("WritingLanguages: the stated list narrows the recognizer")
struct WritingLanguagesTests {
    private func reading(_ tag: String, _ p: Double, _ runnerUp: Double = 0.02,
                         _ more: [(String, Double)] = []) -> LanguageReading {
        LanguageReading(tag: tag, probability: p, runnerUpProbability: runnerUp, letterCount: 50,
                        hypotheses: more.map { LanguageHypothesis(tag: $0.0, probability: $0.1) })
    }

    @Test func topOnTheListStaysTheTopAndLogsNothing() {
        let r = reading("de", 0.9, 0.05, [("en", 0.05)])
        let result = WritingLanguages(tags: ["de", "en"]).constrain(r)
        #expect(result.reading?.tag == "de")
        #expect(abs((result.reading?.probability ?? 0) - 0.9 / 0.95) < 1e-9)
        #expect(result.logLine == nil)
    }

    @Test func anUnsureTopOnTheListBecomesSureAmongTheStatedLanguages() {
        // A short German line: German 0.28 of eight hypotheses, none of the others on the list.
        let r = reading("de", 0.28, 0.16, [("fi", 0.16), ("sv", 0.14)])
        let result = WritingLanguages(tags: ["de"]).constrain(r)
        #expect(result.reading?.tag == "de")
        #expect(result.reading?.probability == 1.0)
        #expect(result.logLine == nil)
    }

    @Test func topOutsideTheListTakesTheBestListedHypothesis() {
        // English 0.80, German 0.15, French 0.05; list [de]: German is read as sure.
        let r = reading("en", 0.80, 0.15, [("de", 0.15), ("fr", 0.05)])
        let result = WritingLanguages(tags: ["de"]).constrain(r)
        #expect(result.reading?.tag == "de")
        #expect(result.reading?.probability == 1.0)
        #expect(result.reading?.runnerUpProbability == 0)
        #expect(result.logLine == "[gate]: language-constrained from=en to=de")
    }

    @Test func probabilitiesAreRenormalisedAmongListedLanguages() {
        let r = reading("fr", 0.60, 0.20, [("de", 0.20), ("en", 0.10)])
        let result = WritingLanguages(tags: ["en", "de"]).constrain(r)
        #expect(result.reading?.tag == "de")
        #expect(abs((result.reading?.probability ?? 0) - 2.0 / 3.0) < 1e-9)
        #expect(abs((result.reading?.runnerUpProbability ?? 0) - 1.0 / 3.0) < 1e-9)
    }

    @Test func noListedLanguageAmongTheHypothesesFailsOpen() {
        let r = reading("fr", 0.90, 0.05, [("it", 0.05)])
        let result = WritingLanguages(tags: ["de"]).constrain(r)
        #expect(result.reading == r)
        #expect(result.logLine == nil)
    }

    @Test func aListedLanguageBelowTheFloorFailsOpen() {
        // A French text with a 2 % German hypothesis must not become German.
        let r = reading("fr", 0.93, 0.02, [("de", 0.02)])
        #expect(WritingLanguages(tags: ["de"]).constrain(r).reading == r)
    }

    @Test func emptyListLeavesTheReadingAlone() {
        let r = reading("en", 0.80, 0.15, [("de", 0.15)])
        let result = WritingLanguages().constrain(r)
        #expect(result.reading == r)
        #expect(result.logLine == nil)
    }

    @Test func nilReadingStaysNil() {
        #expect(WritingLanguages(tags: ["de"]).constrain(nil).reading == nil)
    }

    @Test func regionTagsCompareOnTheBaseSubtag() {
        let r = reading("en-GB", 0.8, 0.15, [("de-CH", 0.15)])
        #expect(WritingLanguages(tags: ["DE"]).constrain(r).reading?.tag == "de")
    }

    @Test func storedValueRoundTripsAndDamagedValuesAreEmpty() {
        let list = WritingLanguages(tags: [" de ", "EN", "de", ""])
        #expect(list.tags == ["de", "en"])
        #expect(WritingLanguages(stored: list.storedValue) == list)
        #expect(WritingLanguages(stored: nil).isEmpty)
        #expect(WritingLanguages(stored: "de").isEmpty)
        #expect(WritingLanguages(stored: [7, "fr"]).tags == ["fr"])
    }
}
