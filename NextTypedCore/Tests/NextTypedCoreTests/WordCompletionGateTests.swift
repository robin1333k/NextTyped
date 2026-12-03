import Testing
@testable import NextTypedCore

/// The word-completion gate: a continuation that glues onto the token behind the caret is allowed
/// where the caret was reached by TYPING and refused where it was reached by NAVIGATION.
@Suite struct WordCompletionGateTests {

    private func ctx(_ before: String) -> TypingContext {
        TypingContext(textBeforeCaret: before, textAfterCaret: "", bundleID: "com.test")
    }


    @Test func aTypedFlushCaretStillGetsTheGluedCompletion() {
        #expect(WordCompletionGate.allowsContinuation("laut", trigger: .typing, in: ctx("Am Anfang war das Wort")))
    }

    @Test func theGenuineMidWordCompletionSurvives() {
        // `Wohnu` → `ng` is only reachable by typing, which is why it is out of this gate's reach.
        #expect(WordCompletionGate.allowsContinuation("ng", trigger: .typing, in: ctx("Ich suche eine Wohnu")))
    }

    // MARK: Reached by navigation — no fragment was typed, so nothing may glue

    @Test func aNavigatedFlushCaretRefusesTheGluedCompletion() {
        #expect(!WordCompletionGate.allowsContinuation("laut", trigger: .caretMoved, in: ctx("Am Anfang war das Wort")))
    }

    @Test func aNavigatedFlushCaretStillAcceptsANextWordContinuation() {
        // The next-word shape the gate is asking for: it brings its own gap, so it cannot read as a
        // compound.
        #expect(WordCompletionGate.allowsContinuation(" ist entscheidend", trigger: .caretMoved,
                                                      in: ctx("Am Anfang war das Wort")))
    }

    @Test func aCaretAfterBackspaceIsNavigation() {
        // `KeyClassifier` routes backspace as a caret move, and a delete lands mid-word by nature —
        // the case most likely to be wrong in either direction. Decided as navigation: the user
        // deleted, they did not type a fragment.
        #expect(!WordCompletionGate.allowsContinuation("nung", trigger: .caretMoved, in: ctx("Ich suche eine Woh")))
    }

    @Test func aCaretAfterAWordAndASpaceIsNotAffected() {
        // Not a flush caret at all: whatever follows renders detached whichever way it starts.
        #expect(WordCompletionGate.allowsContinuation("laut", trigger: .caretMoved, in: ctx("Am Anfang war das Wort ")))
    }

    @Test func aCaretAfterPunctuationIsNotAffected() {
        #expect(WordCompletionGate.allowsContinuation("Dann", trigger: .caretMoved, in: ctx("Das war alles.")))
    }

    @Test func aDigitCountsAsAWordCharacterOnBothSides() {
        #expect(!WordCompletionGate.allowsContinuation("00", trigger: .caretMoved, in: ctx("Der Betrag lag bei 35")))
    }

    @Test func anUmlautCountsAsAWordCharacter() {
        // Language-agnostic, like `CaretPositionGate`: ß/ä/ö/ü are letters, not punctuation.
        #expect(!WordCompletionGate.allowsContinuation("ren", trigger: .caretMoved, in: ctx("Wir wollten dorthin fahren müssen sie erklä")))
    }

    // MARK: Punctuation leads are somebody else's decision

    @Test func aBoundaryPunctuationLeadIsNotGlue() {
        // `Wort` + `: nämlich` attaches legitimately; the boundary-lead rule owns whether it renders.
        #expect(WordCompletionGate.allowsContinuation(": nämlich das", trigger: .caretMoved,
                                                      in: ctx("Am Anfang war das Wort")))
    }

    // MARK: The refill exemption — the failure this mechanism invites

    @Test func theAcceptRefillIsExemptEvenThoughItsCaretLooksNavigated() {
        // After a `Tab` chain empties the buffer the caret sits flush behind a word WE just inserted,
        // and the refill arrives on a caret-move-shaped trigger. Refusing there would break the accept
        // chain at every exhaustion — which is why the refill has a trigger of its own.
        #expect(WordCompletionGate.allowsContinuation("laut", trigger: .acceptRefill,
                                                      in: ctx("Am Anfang war das Wort")))
    }

    @Test func theEmptyStringIsNeverTheGatesBusiness() {
        #expect(WordCompletionGate.allowsContinuation("", trigger: .caretMoved, in: ctx("Am Anfang war das Wort")))
    }

    @Test func aFieldStartHasNothingToGlueOnto() {
        #expect(WordCompletionGate.allowsContinuation("Hallo", trigger: .caretMoved, charBeforeCaret: nil))
    }
}

/// The "Complete the word I am typing" switch: with it off, a continuation is offered only where the
/// caret does not touch a word.
@Suite struct MidWordSwitchTests {

    private func allows(_ before: String, _ trigger: SuggestionTrigger = .typing, on: Bool) -> Bool {
        WordCompletionGate.allowsMidWord(trigger: trigger, completeWithinWords: on, charBeforeCaret: before.last)
    }

    @Test(arguments: [
        "Am Anfang war das Wort", // word end
        "Ich suche eine Wohnu",   // inside a word
        "Ich bin 5",              // digit counts as word
        "",                       // start of the field
        "Hallo ",                 // after a space
        "Hallo\n",                // after a newline
        "Das ist es.",            // after sentence punctuation
    ])
    func withTheSwitchOnEveryCaretIsAllowed(before: String) {
        #expect(allows(before, on: true))
    }

    @Test(arguments: [
        ("Am Anfang war das Wort", false),
        ("Ich suche eine Wohnu", false),
        ("Ich bin 5", false),
        ("", true),
        ("Hallo ", true),
        ("Hallo\n", true),
        ("Das ist es.", true),
        ("Er sagte:", true),
    ])
    func withTheSwitchOffOnlyACaretTouchingAWordIsRefused(before: String, allowed: Bool) {
        #expect(allows(before, on: false) == allowed)
    }

    @Test func aCaretMoveToAWordEndIsRefusedToo() {
        #expect(!allows("Das Wort", .caretMoved, on: false))
    }

    @Test func forceActivateOverridesTheSwitch() {
        #expect(allows("Das Wort", .forceActivate, on: false))
    }

    @Test func theAcceptRefillIsNotRefusedBeforeInference() {
        #expect(allows("Das Wort", .acceptRefill, on: false))
    }

    @Test func aRefillAfterAWordRefusesOnlyTheGluedShapeWhenOff() {
        #expect(!WordCompletionGate.allowsRefill("laut", trigger: .acceptRefill, completeWithinWords: false,
                                                  charBeforeCaret: "t"))
        #expect(WordCompletionGate.allowsRefill(" ist gut", trigger: .acceptRefill, completeWithinWords: false,
                                                 charBeforeCaret: "t"))
        #expect(WordCompletionGate.allowsRefill("laut", trigger: .acceptRefill, completeWithinWords: true,
                                                 charBeforeCaret: "t"))
        #expect(WordCompletionGate.allowsRefill("laut", trigger: .typing, completeWithinWords: false,
                                                 charBeforeCaret: "t"))
    }
}

/// The switch at the reducer seam: the log token, the surviving spell check, and the lift after a space.
@Suite struct MidWordSwitchSessionTests {

    private func ctx(_ before: String) -> TypingContext {
        TypingContext(textBeforeCaret: before, textAfterCaret: "", bundleID: "com.test")
    }

    private func ready(_ s: inout SuggestionSession, _ before: String, _ trigger: SuggestionTrigger) -> [Effect] {
        s.handle(.contextReady(ctx(before), caret: CaretFacts(hasTextToRight: false), trigger: trigger))
            .filter { if case .surfaceVerdict = $0 { return false } else { return true } }
    }

    @Test func withTheSwitchOnATypedWordEndStillAsksForAContinuation() {
        var s = SuggestionSession()
        let c = ctx("Ich suche eine Wohnu")
        #expect(ready(&s, "Ich suche eine Wohnu", .typing)
                == [.runInference(c, wantsCorrection: true, wantsContinuation: true)])
    }

    @Test func withTheSwitchOffATouchedWordLogsTheGateAndKeepsOnlyTheSpellCheck() {
        var s = SuggestionSession()
        _ = s.handle(.setCompleteWithinWords(false))
        let c = ctx("Ich suche eine Wohnu")
        #expect(ready(&s, "Ich suche eine Wohnu", .typing)
                == [.logGate("mid-word-off"), .present(.none),
                    .runInference(c, wantsCorrection: true, wantsContinuation: false)])
    }

    @Test func withTheSwitchOffAGhostIsAskedForAfterASpace() {
        var s = SuggestionSession()
        _ = s.handle(.setCompleteWithinWords(false))
        let c = ctx("Ich suche eine ")
        #expect(ready(&s, "Ich suche eine ", .typing)
                == [.runInference(c, wantsCorrection: true, wantsContinuation: true)])
    }

    @Test func withTheSwitchOffACaretMoveToAWordEndOffersNothing() {
        var s = SuggestionSession()
        _ = s.handle(.setCompleteWithinWords(false))
        #expect(ready(&s, "Ich suche eine Wohnung", .caretMoved) == [.logGate("mid-word-off"), .present(.none)])
    }

    @Test func forceActivateStillAsksForAContinuationWithTheSwitchOff() {
        var s = SuggestionSession()
        _ = s.handle(.setCompleteWithinWords(false))
        let effects = ready(&s, "Ich suche eine Wohnu", .forceActivate)
        #expect(!effects.contains(.logGate("mid-word-off")))
        #expect(effects.contains { if case .runInference(_, _, let wants) = $0 { return wants } else { return false } })
    }

    @Test func turningTheSwitchBackOnAsksAgainAtTheSameCaret() {
        var s = SuggestionSession()
        _ = s.handle(.setCompleteWithinWords(false))
        _ = ready(&s, "Ich suche eine Wohnu", .typing)
        _ = s.handle(.setCompleteWithinWords(true))
        let c = ctx("Ich suche eine Wohnu")
        #expect(ready(&s, "Ich suche eine Wohnu", .typing)
                == [.runInference(c, wantsCorrection: true, wantsContinuation: true)])
    }
}
