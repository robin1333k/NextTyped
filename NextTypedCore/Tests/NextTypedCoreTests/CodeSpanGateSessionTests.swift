import Testing
@testable import NextTypedCore

@Suite("Code-span gate in the session")
struct CodeSpanGateSessionTests {
    private func context(_ text: String) -> TypingContext {
        TypingContext(textBeforeCaret: text, field: FieldDescriptor(role: "AXTextArea", subrole: nil, height: 400))
    }

    private func ready(_ s: inout SuggestionSession, _ text: String, _ trigger: SuggestionTrigger = .typing) -> [Effect] {
        s.handle(.contextReady(context(text), caret: CaretFacts(hasTextToRight: false), trigger: trigger))
            .filter { if case .surfaceVerdict = $0 { return false } else { return true } }
    }

    private func runsContinuation(_ effects: [Effect]) -> Bool {
        effects.contains { if case .runInference(_, _, true) = $0 { return true } else { return false } }
    }

    @Test func insideAnInlineSpanNoContinuationRunsButTheSpellFixDoes() {
        var s = SuggestionSession()
        let text = "Here we use the `foo bar"
        let effects = ready(&s, text)
        #expect(effects == [.logGate("code-span kind=inline"), .present(.none),
                            .runInference(context(text), wantsCorrection: true, wantsContinuation: false)])
    }

    @Test func insideAnOpenFenceTheGateNamesTheFence() {
        var s = SuggestionSession()
        let effects = ready(&s, "Intro text here.\n```swift\nlet value = compute")
        #expect(effects.first == .logGate("code-span kind=fence"))
        #expect(!runsContinuation(effects))
    }

    @Test func rightAfterTheClosingBacktickAGhostIsRequested() {
        var s = SuggestionSession()
        let effects = ready(&s, "Here we use the `foo` and then ")
        #expect(!effects.contains(.logGate("code-span kind=inline")))
        #expect(runsContinuation(effects))
    }

    @Test func aStrayBacktickDoesNotSilenceTheNextParagraph() {
        var s = SuggestionSession()
        let effects = ready(&s, "A stray ` here.\n\nThe next paragraph goes on and ")
        #expect(runsContinuation(effects))
    }

    @Test func forceActivateOverridesTheGate() {
        var s = SuggestionSession()
        let effects = ready(&s, "Here we use the `foo bar", .forceActivate)
        #expect(!effects.contains(.logGate("code-span kind=inline")))
        #expect(runsContinuation(effects))
    }

    @Test func withTheSwitchOffBehaviourIsUnchanged() {
        var s = SuggestionSession()
        _ = s.handle(.setCodeSpanGate(false))
        let effects = ready(&s, "Here we use the `foo bar")
        #expect(!effects.contains(.logGate("code-span kind=inline")))
        #expect(runsContinuation(effects))
    }
}
