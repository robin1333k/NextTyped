import Testing
@testable import NextTypedCore

@Suite("CaseHabit: lowercase sentence starts in this field")
struct CaseHabitTests {

    @Test func twoLowercaseStartsGiveLowercase() {
        #expect(CaseHabit.detect(textBeforeCaret: "hey how are you. i am fine. ") == .lowercase(starts: 2))
    }

    @Test func oneStartGivesStandard() {
        #expect(CaseHabit.detect(textBeforeCaret: "hey how are you. ") == .standard)
    }

    @Test func oneCapitalizedStartAmongLowercaseGivesStandard() {
        #expect(CaseHabit.detect(textBeforeCaret: "hey there. I am fine. ok then. ") == .standard)
    }

    @Test func aStartAfterADecimalDoesNotCount() {
        // "3.5" opens no sentence, so only "hey" and "it" are starts and both are lowercase.
        #expect(CaseHabit.detect(textBeforeCaret: "hey it costs 3.5 euros. ") == .standard)
        #expect(CaseHabit.detect(textBeforeCaret: "hey it costs 3.5 euros. ok") == .lowercase(starts: 2))
    }

    @Test func emptyTextGivesStandard() {
        #expect(CaseHabit.detect(textBeforeCaret: "") == .standard)
    }

    @Test func newlinesOpenStarts() {
        #expect(CaseHabit.detect(textBeforeCaret: "hello you\nhow are things\n") == .lowercase(starts: 2))
    }

    @Test func aStartThatIsNotALetterIsIgnored() {
        #expect(CaseHabit.detect(textBeforeCaret: "hey there. 3 apples. ok then ") == .lowercase(starts: 2))
    }

    @Test func capitalizedWritingIsStandard() {
        #expect(CaseHabit.detect(textBeforeCaret: "Hello there. How are you. ") == .standard)
    }

    @Test func lowercaseHabitLeavesTheGhostLowercaseAtASentenceStart() {
        let text = "hey how are you. i am fine. "
        #expect(SentenceStartCase.apply(to: "dann kommt der Frost", textBeforeCaret: text,
                                        habit: .lowercase(starts: 2)) == "dann kommt der Frost")
        #expect(SentenceStartCase.apply(to: "dann kommt der Frost", textBeforeCaret: text)
                == "Dann kommt der Frost")
    }

    @Test func lowercaseHabitLeavesALeadingPunctuationStartAlone() {
        #expect(SentenceStartCase.apply(to: ". dann Wind", textBeforeCaret: "hey a b",
                                        habit: .lowercase(starts: 2)) == ". dann Wind")
    }
}

@Suite("CaseHabit in the session")
struct CaseHabitSessionTests {
    private func shown(_ s: inout SuggestionSession, prefix: String, text: String) -> (Presentation, [Effect]) {
        let ctx = TypingContext(textBeforeCaret: prefix, textAfterCaret: "", bundleID: "com.test")
        _ = s.handle(.contextReady(ctx, caret: CaretFacts(hasTextToRight: false), trigger: .typing))
        let effects = s.handle(.predictionArrived(Suggestion(text: text), nil))
        return (s.currentPresentation, effects)
    }

    @Test func lowercaseWriterKeepsALowercaseGhostAndLogsIt() {
        var s = SuggestionSession()
        let (p, effects) = shown(&s, prefix: "hey how are you. i am fine. ", text: "and you")
        #expect(p == .continuation("and you"))
        #expect(effects.contains(.logGate("case-habit lowercase starts=2")))
    }

    @Test func capitalizedWriterStillGetsACapitalizedGhost() {
        var s = SuggestionSession()
        let (p, effects) = shown(&s, prefix: "Hey how are you. I am fine. ", text: "and you")
        #expect(p == .continuation("And you"))
        #expect(!effects.contains(where: { if case .logGate(let l) = $0 { return l.hasPrefix("case-habit") }; return false }))
    }

    @Test func switchOffRestoresTheStandardPath() {
        var s = SuggestionSession()
        _ = s.handle(.setCaseHabit(false))
        let (p, _) = shown(&s, prefix: "hey how are you. i am fine. ", text: "and you")
        #expect(p == .continuation("And you"))
    }
}
