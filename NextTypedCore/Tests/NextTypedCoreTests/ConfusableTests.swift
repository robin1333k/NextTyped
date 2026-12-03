import Testing
@testable import NextTypedCore

private let de = SpellLanguageVerdict.language("de")
private let en = SpellLanguageVerdict.language("en")
private let leftDe = "Gestern habe ich lange nachgedacht und festgestellt, "
private let leftEn = "Yesterday I thought about it for a long time and noticed that "

private func candidate(_ outcome: ConfusableCandidateFinder.Outcome) -> ConfusableCandidate? {
    if case .candidate(let c) = outcome { return c }
    return nil
}

@Suite struct ConfusableCandidateFinderTests {
    struct Row: Sendable, CustomTestStringConvertible {
        let language: SpellLanguageVerdict
        let typed: String
        let window: String
        let replacement: String
        let swappedWindow: String
        var testDescription: String { "\(typed) -> \(replacement)" }
    }

    static let rows: [Row] = [
        Row(language: de, typed: "das", window: "das wir morgen alle kommen ", replacement: "dass",
            swappedWindow: "dass wir morgen alle kommen"),
        Row(language: de, typed: "dass", window: "dass Haus ist sehr schön ", replacement: "das",
            swappedWindow: "das Haus ist sehr schön"),
        Row(language: de, typed: "wieder", window: "wieder alle Menschen sind gleich ", replacement: "wider",
            swappedWindow: "wider alle Menschen sind gleich"),
        Row(language: de, typed: "wider", window: "wider nach Hause wir gehen ", replacement: "wieder",
            swappedWindow: "wieder nach Hause wir gehen"),
        Row(language: en, typed: "their", window: "their is a cat outside ", replacement: "there",
            swappedWindow: "there is a cat outside"),
        Row(language: en, typed: "there", window: "there dog is very loud ", replacement: "their",
            swappedWindow: "their dog is very loud"),
        Row(language: en, typed: "then", window: "then she was here before ", replacement: "than",
            swappedWindow: "than she was here before"),
        Row(language: en, typed: "than", window: "than we all went home ", replacement: "then",
            swappedWindow: "then we all went home"),
    ]

    @Test(arguments: rows) func findsEachShippedPairInBothDirections(_ row: Row) throws {
        let left = row.language == de ? leftDe : leftEn
        let c = try #require(candidate(ConfusableCandidateFinder.find(
            textBeforeCaret: left + row.window, language: row.language)))
        #expect(c.correction.original == row.typed)
        #expect(c.correction.replacement == row.replacement)
        #expect(c.swappedWindow == row.swappedWindow)
        #expect(c.typedWindow == row.window.trimmingCharacters(in: .whitespaces))
        #expect(c.correction.kind == .confusable(pair: c.pair))
    }

    @Test func keepsCapitalisation() throws {
        let c = try #require(candidate(ConfusableCandidateFinder.find(
            textBeforeCaret: "Es ist spät. Das wir morgen alle kommen ", language: de)))
        #expect(c.correction.original == "Das")
        #expect(c.correction.replacement == "Dass")
        #expect(c.swappedWindow == "Dass wir morgen alle kommen")
        let shout = try #require(candidate(ConfusableCandidateFinder.find(
            textBeforeCaret: "I said THEN she was here before ", language: en)))
        #expect(shout.correction.replacement == "THAN")
    }

    @Test func noCandidateWithThreeWordsRight() {
        #expect(ConfusableCandidateFinder.find(textBeforeCaret: leftDe + "das wir morgen alle ", language: de) == .none)
    }

    @Test func noCandidateWhileTheFourthWordIsStillBeingTyped() {
        #expect(ConfusableCandidateFinder.find(textBeforeCaret: leftDe + "das wir morgen alle kommen", language: de) == .none)
    }

    @Test func aSentenceEndBeforeTheFourthWordGivesTheShortWindowOutcome() {
        let outcome = ConfusableCandidateFinder.find(
            textBeforeCaret: leftDe + "das ist gut. Wir gehen ", language: de)
        #expect(outcome == .shortWindow)
        #expect(outcome.gateToken == "confusable-short-window")
    }

    @Test func clausePunctuationAfterThePairWordGivesTheShortWindowOutcome() {
        #expect(ConfusableCandidateFinder.find(
            textBeforeCaret: leftEn + "there, is a cat outside ", language: en) == .shortWindow)
    }

    @Test func aSentenceEndAfterTheFourthWordIsFine() throws {
        let c = try #require(candidate(ConfusableCandidateFinder.find(
            textBeforeCaret: leftEn + "their is a cat outside. ", language: en)))
        #expect(c.typedWindow == "their is a cat outside.")
        #expect(c.swappedWindow == "there is a cat outside.")
    }

    @Test func noCandidateForAnUnsureLanguage() {
        #expect(ConfusableCandidateFinder.find(
            textBeforeCaret: leftEn + "their is a cat outside ", language: .open) == .none)
    }

    @Test func noCandidateForTheOtherLanguage() {
        #expect(ConfusableCandidateFinder.find(
            textBeforeCaret: leftEn + "their is a cat outside ", language: de) == .none)
        #expect(ConfusableCandidateFinder.find(
            textBeforeCaret: leftDe + "das wir morgen alle kommen ", language: en) == .none)
        #expect(ConfusableCandidateFinder.find(
            textBeforeCaret: leftDe + "das wir morgen alle kommen ", language: .language("fr")) == .none)
    }

    @Test func aRegionalTagUsesItsBaseLanguage() {
        #expect(candidate(ConfusableCandidateFinder.find(
            textBeforeCaret: leftEn + "their is a cat outside ", language: .language("en-GB"))) != nil)
    }

    @Test func deferredPairsStayOut() {
        for text in [leftDe + "seit wir morgen kommen ", leftDe + "seid wir morgen kommen ",
                     leftEn + "your is a cat outside ", leftEn + "its is a cat outside ",
                     leftEn + "affect is a cat outside "] {
            #expect(ConfusableCandidateFinder.find(textBeforeCaret: text, language: de) == .none)
            #expect(ConfusableCandidateFinder.find(textBeforeCaret: text, language: en) == .none)
        }
    }

    @Test func leftContextIsCappedAtFortyWords() throws {
        let many = (1...60).map { "w\($0)" }.joined(separator: " ")
        let c = try #require(candidate(ConfusableCandidateFinder.find(
            textBeforeCaret: many + " their is a cat outside ", language: en)))
        #expect(c.leftContext.hasPrefix("w21 "))
        #expect(c.leftContext.hasSuffix(" w60"))
        #expect(c.leftContext.split(separator: " ").count == 40)
    }

    @Test func replacingGivesTheSwappedWindowFollowedByWhatWasTyped() throws {
        for typedEnd in [" ", "  ", ". ", "\n"] {
            let prefix = leftEn
            let text = prefix + "their is a cat outside" + typedEnd
            let c = try #require(candidate(ConfusableCandidateFinder.find(textBeforeCaret: text, language: en)))
            let k = c.correction.charactersBackFromCaret
            let kept = String(text.dropLast(k))
            let result = kept + c.correction.replacement + c.correction.typedAfter
            #expect(kept == prefix)
            #expect(result == prefix + "there is a cat outside" + typedEnd)
        }
    }

    @Test func charactersBackCountsTheWordAndEverythingAfterIt() throws {
        let c = try #require(candidate(ConfusableCandidateFinder.find(
            textBeforeCaret: leftEn + "their is a cat outside ", language: en)))
        #expect(c.correction.typedAfter == " is a cat outside ")
        #expect(c.correction.charactersBackFromCaret == 5 + 18)
    }
}

@Suite struct ConfusableVerdictTests {
    @Test func showsAtAndAboveTheMargin() {
        #expect(ConfusableVerdict.decide(typedScore: -10, swappedScore: -8) == .show)
        #expect(ConfusableVerdict.decide(typedScore: -10, swappedScore: -7.5) == .show)
    }

    @Test func holdsBelowTheMargin() {
        #expect(ConfusableVerdict.decide(typedScore: -10, swappedScore: -8.25) == .hold)
        #expect(ConfusableVerdict.decide(typedScore: -10, swappedScore: -12) == .hold)
    }

    @Test func theDefaultMarginIsTwo() {
        #expect(ConfusableVerdict.defaultMargin == 2.0)
    }

    @Test func dasDassCarriesItsOwnMargin() {
        let das = ConfusablePair(language: "de", first: "das", second: "dass")
        #expect(das.margin(replacing: "dass") == 0.5)
        #expect(das.margin(replacing: "Dass") == 0.5)
        #expect(das.margin(replacing: "das") == 2.0)
        #expect(ConfusablePair(language: "en", first: "their", second: "there").margin(replacing: "there") == ConfusableVerdict.defaultMargin)
        #expect(ConfusablePair(language: "de", first: "wieder", second: "wider").margin(replacing: "wider") == 2.0)
    }

    @Test func aCustomMarginApplies() {
        #expect(ConfusableVerdict.decide(typedScore: -5, swappedScore: -4, margin: 1.0) == .show)
        #expect(ConfusableVerdict.decide(typedScore: -5, swappedScore: -4, margin: 1.5) == .hold)
    }
}

@Suite struct ConfusableRefusalTests {
    private func make(_ text: String) throws -> ConfusableCandidate {
        try #require(candidate(ConfusableCandidateFinder.find(textBeforeCaret: text, language: en)))
    }

    @Test func aRefusalCoversThatWordAtThatPlaceOnly() throws {
        var ledger = ConfusableRefusalLedger()
        let a = try make(leftEn + "their is a cat outside ")
        let elsewhere = try make("Another start of the text with enough words to read their is a cat outside ")
        ledger.recordRefusal(of: a)
        #expect(ledger.isRefused(a))
        #expect(!ledger.isRefused(elsewhere))
        ledger.clear()
        #expect(!ledger.isRefused(a))
    }

    @Test func confusableCorrectionsLeaveTheSpellingMemoryAlone() throws {
        let c = try make(leftEn + "their is a cat outside ").correction
        var s = SuggestionSession()
        for _ in 0..<4 {
            _ = s.handle(.contextReady(
                TypingContext(textBeforeCaret: leftEn + "their is a cat outside ", textAfterCaret: "",
                              windowContext: nil, bundleID: "com.test"),
                caret: CaretFacts(hasTextToRight: false), trigger: .typing))
            _ = s.handle(.predictionArrived(Suggestion(text: ""), c))
            #expect(s.currentPresentation == .correction(c))
            let effects = s.handle(.typed("."))
            #expect(!effects.contains(.logGate("spell-ignore-armed")))
            #expect(!effects.contains { if case .persistKeptAsWritten = $0 { true } else { false } })
        }
        // The word is not on the ignore list: a spelling correction for it still shows.
        _ = s.handle(.contextReady(
            TypingContext(textBeforeCaret: "their", textAfterCaret: "", windowContext: nil, bundleID: "com.test"),
            caret: CaretFacts(hasTextToRight: false), trigger: .typing))
        let spelling = Correction(original: "their", replacement: "there", charactersBackFromCaret: 5)
        let effects = s.handle(.predictionArrived(Suggestion(text: ""), spelling))
        #expect(!effects.contains(.logGate("spell-ignored")))
        #expect(s.currentPresentation == .correction(spelling))
    }

    @Test func theSpellingIgnoreListDoesNotSilenceAConfusableCorrection() throws {
        let confusable = try make(leftEn + "their is a cat outside ").correction
        let spelling = Correction(original: "their", replacement: "there", charactersBackFromCaret: 5)
        func ctx(_ t: String) -> TypingContext {
            TypingContext(textBeforeCaret: t, textAfterCaret: "", windowContext: nil, bundleID: "com.test")
        }
        var s = SuggestionSession()
        var armed = false
        // Three real spelling refusals of "their": a space typed past the correction, then no correction.
        for _ in 0..<3 {
            _ = s.handle(.contextReady(ctx("I write their"), caret: CaretFacts(hasTextToRight: false), trigger: .typing))
            _ = s.handle(.predictionArrived(Suggestion(text: ""), spelling))
            var effects = s.handle(.typed(" "))
            _ = s.handle(.contextReady(ctx("I write their "), caret: CaretFacts(hasTextToRight: false), trigger: .typing))
            effects += s.handle(.predictionArrived(Suggestion(text: ""), nil))
            armed = armed || effects.contains(.logGate("spell-ignore-armed"))
        }
        #expect(armed)
        // Positive control: the spelling correction for the word is now dropped.
        _ = s.handle(.contextReady(ctx("I write their"), caret: CaretFacts(hasTextToRight: false), trigger: .typing))
        let dropped = s.handle(.predictionArrived(Suggestion(text: ""), spelling))
        #expect(dropped.contains(.logGate("spell-ignored")))
        #expect(s.currentPresentation == .none)
        // The confusable correction for the same word still shows.
        _ = s.handle(.contextReady(ctx(leftEn + "their is a cat outside "),
                                   caret: CaretFacts(hasTextToRight: false), trigger: .typing))
        let effects = s.handle(.predictionArrived(Suggestion(text: ""), confusable))
        #expect(!effects.contains(.logGate("spell-ignored")))
        #expect(s.currentPresentation == .correction(confusable))
    }

    @Test func aTypedBoundaryShiftsAConfusableCorrectionAndALetterDropsIt() throws {
        let c = try make(leftEn + "their is a cat outside ").correction
        var s = SuggestionSession()
        let ctx = TypingContext(textBeforeCaret: leftEn + "their is a cat outside ", textAfterCaret: "",
                                windowContext: nil, bundleID: "com.test")
        _ = s.handle(.contextReady(ctx, caret: CaretFacts(hasTextToRight: false), trigger: .typing))
        _ = s.handle(.predictionArrived(Suggestion(text: ""), c))
        let shifted = s.handle(.typed("."))
        #expect(shifted.contains { if case .logGate(let t) = $0 { t.hasPrefix("correction-shifted") } else { false } })
        let dropped = s.handle(.typed("a"))
        #expect(dropped.contains(.logGate("correction-stale")))
    }
}
