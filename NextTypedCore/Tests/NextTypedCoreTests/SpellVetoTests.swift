import Testing
@testable import NextTypedCore

@Suite struct SpellVetoTests {
    private func fix(_ word: String) -> Correction {
        Correction(original: word, replacement: "Stars", charactersBackFromCaret: word.count)
    }
    private func shown(_ prefix: String, word: String, window: String? = nil) -> Bool {
        SpellVeto.apply(correction: fix(word), prefix: prefix, windowContext: window) != nil
    }

    @Test func aNameUsedEarlierVetoes() {
        #expect(!shown("Hi Strase, thanks. Strase", word: "Strase"))
    }
    @Test func theFirstTimeStillGetsItsStrike() {
        #expect(shown("Hi there Strase", word: "Strase"))
    }
    @Test func aDifferentCaseDoesNotVeto() {
        #expect(shown("Hi strase and Strase", word: "Strase"))
    }
    @Test func aSubstringOfALongerWordDoesNotVeto() {
        #expect(shown("The Straseburg trip, Strase", word: "Strase"))
    }
    @Test func windowContextCounts() {
        #expect(!shown("Hi Strase", word: "Strase", window: "Meeting with Strase at noon"))
    }
    @Test func theCurrentWordsOwnSpanDoesNotCount() {
        #expect(shown("Strase", word: "Strase"))
        #expect(shown("Hi Strase", word: "Strase", window: "unrelated"))
    }
    @Test func aShortWordIsNeverVetoed() {
        #expect(shown("teh and teh", word: "teh") == false)
        #expect(shown("ab and ab", word: "ab"))
    }
    @Test func punctuationNextToTheEarlierWordStillMatches() {
        #expect(!shown("Dear Strase, hello Strase", word: "Strase"))
    }
}

@Suite struct GatedSpellVetoTests {
    private struct Fixed: SpellChecker {
        let verdictToReturn: SpellVerdict
        func verdict(for context: TypingContext) async -> SpellVerdict { verdictToReturn }
    }
    private let fix = Correction(original: "Strase", replacement: "Stars", charactersBackFromCaret: 6)

    @Test func anEarlierOccurrenceDropsTheCorrectionAndLogs() async {
        let log = LogBox()
        let gate = GatedSpellChecker(base: Fixed(verdictToReturn: .typoSuspected(fix)), isEnabled: { true },
                                     log: log.add)
        let v = await gate.verdict(for: TypingContext(textBeforeCaret: "Hi Strase, so Strase"))
        #expect(v == .clean(nil))
        #expect(log.lines == ["[gate]: spell-veto reason=earlier-occurrence"])
    }
    @Test func theFirstOccurrenceKeepsItsCorrection() async {
        let log = LogBox()
        let gate = GatedSpellChecker(base: Fixed(verdictToReturn: .clean(fix)), isEnabled: { true }, log: log.add)
        let v = await gate.verdict(for: TypingContext(textBeforeCaret: "Hi Strase"))
        #expect(v == .clean(fix))
        #expect(log.lines.isEmpty)
    }
    @Test func theKnobOffKeepsTheCorrection() async {
        let gate = GatedSpellChecker(base: Fixed(verdictToReturn: .clean(fix)), isEnabled: { true },
                                     vetoEnabled: { false }, log: { _ in })
        let v = await gate.verdict(for: TypingContext(textBeforeCaret: "Strase, Strase"))
        #expect(v == .clean(fix))
    }
}
