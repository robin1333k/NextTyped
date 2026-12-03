import Foundation
import Testing
@testable import NextTypedCore

@Suite struct BlockedWordGuardTests {
    private func list(_ words: String...) -> BlockedWordList { BlockedWordList(entries: words) }

    private func run(_ ghost: String, after prefix: String = "Wir sehen uns ", _ l: BlockedWordList)
        -> BlockedWordGuard.Verdict {
        BlockedWordGuard.apply(to: ghost, textBeforeCaret: prefix, list: l)
    }

    @Test func cutsBeforeListedWordAndKeepsTheRest() {
        let v = run("see you at the Foo office", list("Foo"))
        #expect(v.text == "see you at the")
        #expect(v.counts?.kept == 14)
        #expect(v.counts?.cut == 11)
    }

    @Test func hidesGhostThatStartsWithListedWord() {
        let v = run("Foo is great", list("foo"))
        #expect(v.text == "")
        #expect(v.counts != nil)
    }

    @Test func matchesWholeWordsOnly() {
        let v = run("see the Football match", list("Foo"))
        #expect(v.text == "see the Football match")
        #expect(v.counts == nil)
    }

    @Test func isCaseInsensitive() {
        #expect(run("at the FOO office", list("foo")).text == "at the")
    }

    @Test func phraseMatchesOnlyInOrder() {
        let l = list("big deal")
        #expect(run("that is a big deal today", l).text == "that is a")
        #expect(run("a deal that is big", l).text == "a deal that is big")
        #expect(run("a big and deal", l).text == "a big and deal")
    }

    @Test func handlesGermanUmlauts() {
        #expect(run("das Ärgernis ist groß", list("ärgernis")).text == "das")
        #expect(run("das Ärgernisse sind groß", list("ärgernis")).text == "das Ärgernisse sind groß")
    }

    @Test func entryStraddlingTheCaretIsJudgedWhole() {
        let v = BlockedWordGuard.apply(to: "o office", textBeforeCaret: "see the Fo", list: list("foo"))
        #expect(v.text == "")
    }

    @Test func phraseStraddlingTheCaretHidesGhost() {
        let v = BlockedWordGuard.apply(to: "deal today", textBeforeCaret: "a big ", list: list("big deal"))
        #expect(v.text == "")
    }

    @Test func cutKeepsEarlierTextUnchangedIncludingPunctuation() {
        let v = run(" so, well, Foo here", list("foo"))
        #expect(v.text == " so, well,")
    }

    @Test func hyphenatedEntryMatches() {
        let v = run(" send an e-mail now", after: "Please ", list("e-mail"))
        #expect(v.text == " send an")
    }

    @Test func apostropheEntryMatches() {
        let v = run(" ask o'brien today", after: "Please ", list("O'Brien"))
        #expect(v.text == " ask")
    }

    @Test func hyphenatedNameStillMatchesWholeWordsOnly() {
        #expect(run(" the e-mails", after: "Please ", list("e-mail")).text == " the e-mails")
    }

    @Test func entryWithoutLetterOrDigitIsRefused() {
        #expect(BlockedWordList().adding("--") == .failure(.noWord))
        #expect(BlockedWordList().adding("...") == .failure(.noWord))
        #expect(BlockedWordList(entries: ["--", "e-mail"]).entries == ["e-mail"])
    }

    @Test func emptyListIsIdentity() {
        let v = run("see you at the Foo office", BlockedWordList())
        #expect(v.text == "see you at the Foo office")
        #expect(v.counts == nil)
    }
}

@Suite struct BlockedWordListTests {
    @Test func normalisesTrimsFoldsAndCollapses() {
        #expect(BlockedWordList.normalise("  Big   DEAL \n") == "big deal")
    }

    @Test func refusesEmptyAndOverLong() {
        #expect(BlockedWordList().adding("   ") == .failure(.empty))
        let long = String(repeating: "a", count: 41)
        #expect(BlockedWordList().adding(long) == .failure(.tooLong))
        #expect(BlockedWordList.normalise(String(repeating: "a", count: 40)) != nil)
    }

    @Test func capsAtTwoHundredEntries() throws {
        var l = BlockedWordList()
        for i in 0..<200 { l = try l.adding("w\(i)").get() }
        #expect(l.entries.count == 200)
        #expect(l.adding("one more") == .failure(.listFull))
        #expect(try l.adding("W5").get().entries.count == 200)
    }

    @Test func removesOneAndAll() throws {
        let l = try BlockedWordList().adding("Foo").get().adding("bar").get()
        #expect(l.removing("foo").entries == ["bar"])
        #expect(l.removingAll().isEmpty)
    }

    @Test func storageRoundTrips() throws {
        let l = try BlockedWordList().adding("Foo").get().adding("big deal").get()
        #expect(BlockedWordList(stored: l.stored) == l)
        let data = try JSONEncoder().encode(l)
        #expect(try JSONDecoder().decode(BlockedWordList.self, from: data) == l)
    }

    @Test func garbageReadsAsEmpty() {
        #expect(BlockedWordList(stored: "not json").isEmpty)
        #expect(BlockedWordList(stored: "{\"a\":1}").isEmpty)
        #expect(BlockedWordList(stored: 42).isEmpty)
        #expect(BlockedWordList(stored: nil).isEmpty)
    }
}

@Suite struct BlockedWordSessionTests {
    private func present(_ text: String, list: BlockedWordList) -> (SuggestionSession, [Effect]) {
        var s = SuggestionSession()
        _ = s.handle(.setBlockedWords(list))
        let ctx = TypingContext(textBeforeCaret: "We will meet at the ", textAfterCaret: "", bundleID: "com.test")
        _ = s.handle(.contextReady(ctx, caret: CaretFacts(hasTextToRight: false), trigger: .typing))
        let effects = s.handle(.predictionArrived(Suggestion(text: text), nil))
        return (s, effects)
    }

    @Test func gateCutsAtTheChokepointAndLogsCountsOnly() {
        let (s, effects) = present("Foo office tomorrow", list: BlockedWordList(entries: ["foo"]))
        #expect(s.currentPresentation == .none)
        let logs = effects.compactMap { effect -> String? in
            if case .logGate(let line) = effect, line.hasPrefix("blocked-word") { return line }
            return nil
        }
        #expect(logs == ["blocked-word kept=0 cut=19"])
    }

    @Test func partialCutStillPresentsTheFront() {
        let (s, _) = present("big Foo office", list: BlockedWordList(entries: ["foo"]))
        #expect(s.currentPresentation == .continuation("big"))
    }

    @Test func emptyListLeavesTheGhostAlone() {
        let (s, effects) = present("Foo office", list: BlockedWordList())
        #expect(s.currentPresentation == .continuation("Foo office"))
        #expect(!effects.contains(where: { if case .logGate(let l) = $0 { return l.hasPrefix("blocked-word") }; return false }))
    }

    @Test func changingTheListClearsAShowingGhost() {
        var (s, _) = present("Foo office", list: BlockedWordList())
        _ = s.handle(.setBlockedWords(BlockedWordList(entries: ["foo"])))
        #expect(s.currentPresentation == .none)
    }
}


@Suite struct BlockedWordVariantTests {
    private func present(_ text: String, entry: String) -> SuggestionSession {
        var s = SuggestionSession()
        _ = s.handle(.setSpellingVariant(.british))
        _ = s.handle(.setBlockedWords(BlockedWordList(entries: [entry])))
        let ctx = TypingContext(textBeforeCaret: "We will talk about the ", textAfterCaret: "", bundleID: "com.test")
        _ = s.handle(.contextReady(ctx, caret: CaretFacts(hasTextToRight: false), trigger: .typing))
        _ = s.handle(.predictionArrived(Suggestion(text: text), nil))
        return s
    }

    @Test func entryInDisplayedSpellingCutsTheModelsOtherSpelling() {
        #expect(present("color scheme", entry: "colour").currentPresentation == .none)
    }

    @Test func entryInModelSpellingDoesNotCutWhatIsDisplayed() {
        #expect(present("color scheme", entry: "color").currentPresentation == .continuation("colour scheme"))
    }
}

@Suite struct BlockedWordCandidatesTests {
    @Test func listsWordsInOrderCaseFoldedAndDeduplicated() {
        #expect(BlockedWordCandidates.words(inGhost: "See you at the Office, see you") == ["see", "you", "the", "office"])
    }

    @Test func skipsWordsUnderThreeLetters() {
        #expect(BlockedWordCandidates.words(inGhost: "to be or not to be") == ["not"])
    }

    @Test func capsAtEightWords() {
        let ghost = "alpha bravo charlie delta echo foxtrot golf hotel india juliet"
        #expect(BlockedWordCandidates.words(inGhost: ghost) == ["alpha", "bravo", "charlie", "delta", "echo", "foxtrot", "golf", "hotel"])
    }

    @Test func splitsAtPunctuationAndKeepsDigits() {
        #expect(BlockedWordCandidates.words(inGhost: "Room 204, don't") == ["room", "204", "don"])
    }

    @Test func emptyGhostHasNoCandidates() {
        #expect(BlockedWordCandidates.words(inGhost: "  ") == [])
    }
}
