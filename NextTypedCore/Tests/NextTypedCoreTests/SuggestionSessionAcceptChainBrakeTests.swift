import Testing
@testable import NextTypedCore

/// The opt-in accept-chain brake: after eight accepts in a row the next typing or refill ghost is held.
@Suite struct SuggestionSessionAcceptChainBrakeTests {
    private let caret = CaretFacts(hasTextToRight: false)
    private let tenWords = " one two three four five six seven eight nine ten"

    private func context(_ before: String = "hello world") -> TypingContext {
        TypingContext(textBeforeCaret: before, textAfterCaret: "", bundleID: "com.test")
    }

    private func sessionWithGhost(brake: Bool, text: String? = nil) -> SuggestionSession {
        var s = SuggestionSession()
        if brake { _ = s.handle(.setAcceptChainBrake(true)) }
        _ = s.handle(.contextReady(context(), caret: caret, trigger: .typing))
        _ = s.handle(.predictionArrived(Suggestion(text: text ?? tenWords), nil))
        return s
    }

    private func tab(_ s: inout SuggestionSession, times: Int) {
        for _ in 0..<times {
            _ = s.interceptKey(.tab)
            _ = s.handle(.hostEcho)
        }
    }

    @Test func sevenAcceptsStillOfferTheRefill() {
        var s = sessionWithGhost(brake: true, text: " one two three four five six seven")
        tab(&s, times: 7)
        let c = context("hello world one two three four five six seven ")
        let effects = s.handle(.contextReady(c, caret: caret, trigger: .acceptRefill))
        #expect(effects.contains(.runInference(c, wantsCorrection: false, wantsContinuation: true)))
        #expect(!effects.contains(.logGate("accept-chain-brake count=7")))
    }

    @Test func theEighthAcceptHoldsTheRefillAndLogsTheToken() {
        var s = sessionWithGhost(brake: true)
        tab(&s, times: 8)
        #expect(s.currentPresentation == .none)
        let c = context()
        let effects = s.handle(.contextReady(c, caret: caret, trigger: .acceptRefill))
        #expect(effects.contains(.logGate("accept-chain-brake count=8")))
        #expect(!effects.contains(.runInference(c, wantsCorrection: false, wantsContinuation: true)))
    }

    @Test func theEighthAcceptHidesWordsLeftInTheBuffer() {
        var s = sessionWithGhost(brake: true, text: tenWords + " eleven twelve thirteen")
        tab(&s, times: 8)
        #expect(s.currentPresentation == .none)
    }

    @Test func aTypedLetterClearsTheBrake() {
        var s = sessionWithGhost(brake: true)
        tab(&s, times: 8)
        _ = s.handle(.typed("x"))
        let c = context("hello worldx")
        let effects = s.handle(.contextReady(c, caret: caret, trigger: .typing))
        #expect(effects.contains(.runInference(c, wantsCorrection: true, wantsContinuation: true)))
        #expect(!effects.contains(where: { if case .logGate(let t) = $0 { return t.hasPrefix("accept-chain-brake") } else { return false } }))
    }

    @Test func aTypingContextWhileHeldLogsTheTokenAndKeepsTheCorrection() {
        var s = sessionWithGhost(brake: true)
        tab(&s, times: 8)
        let c = context()
        let effects = s.handle(.contextReady(c, caret: caret, trigger: .typing))
        #expect(effects.contains(.logGate("accept-chain-brake count=8")))
        #expect(effects.contains(.runInference(c, wantsCorrection: true, wantsContinuation: false)))
    }

    @Test func forceActivateOverridesTheBrakeAndResetsTheCount() {
        var s = sessionWithGhost(brake: true)
        tab(&s, times: 8)
        _ = s.handle(.forceActivate)
        let c = context()
        let forced = s.handle(.contextReady(c, caret: caret, trigger: .forceActivate))
        #expect(forced.contains(.runInference(c, wantsCorrection: false, wantsContinuation: true)))
        let refill = s.handle(.contextReady(c, caret: caret, trigger: .acceptRefill))
        #expect(!refill.contains(.logGate("accept-chain-brake count=8")))
    }

    @Test func aCaretMoveAndAFocusChangeResetTheChain() {
        for event in [Event.caretMove, .focusChanged] {
            var s = sessionWithGhost(brake: true)
            tab(&s, times: 8)
            _ = s.handle(event)
            let c = context()
            let effects = s.handle(.contextReady(c, caret: caret, trigger: .typing))
            #expect(!effects.contains(.logGate("accept-chain-brake count=8")))
        }
    }

    @Test func withTheSwitchOffNineAcceptsNeverHold() {
        var s = sessionWithGhost(brake: false, text: " one two three four five six seven eight nine")
        tab(&s, times: 9)
        let c = context("hello world one two three four five six seven eight nine ")
        let effects = s.handle(.contextReady(c, caret: caret, trigger: .acceptRefill))
        #expect(effects.contains(.runInference(c, wantsCorrection: false, wantsContinuation: true)))
        #expect(!effects.contains(where: { if case .logGate(let t) = $0 { return t.hasPrefix("accept-chain-brake") } else { return false } }))
    }
}
