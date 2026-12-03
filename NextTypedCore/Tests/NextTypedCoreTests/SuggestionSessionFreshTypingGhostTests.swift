import Testing
@testable import NextTypedCore

/// Which ghosts the App may hold back until the user pauses: only a fresh one that a typing-driven
/// request decided.
@Suite struct SuggestionSessionFreshTypingGhostTests {
    private let caret = CaretFacts(hasTextToRight: false)
    private func context() -> TypingContext {
        TypingContext(textBeforeCaret: "hello world ", textAfterCaret: "", bundleID: "com.test")
    }

    private func arrive(_ trigger: SuggestionTrigger) -> SuggestionSession {
        var s = SuggestionSession()
        _ = s.handle(.contextReady(context(), caret: caret, trigger: trigger))
        _ = s.handle(.predictionArrived(Suggestion(text: "again soon"), nil))
        return s
    }

    @Test func aTypingDecodeIsFresh() {
        var s = arrive(.typing)
        let fresh = s.takeFreshTypingGhost()
        #expect(fresh)
    }

    @Test func theFlagIsTakenOnce() {
        var s = arrive(.typing)
        _ = s.takeFreshTypingGhost()
        let fresh = s.takeFreshTypingGhost()
        #expect(!fresh)
    }

    @Test func aForceActivateDecodeIsNotFresh() {
        var s = arrive(.forceActivate)
        let fresh = s.takeFreshTypingGhost()
        #expect(!fresh)
    }

    @Test func anAcceptRefillDecodeIsNotFresh() {
        var s = arrive(.acceptRefill)
        let fresh = s.takeFreshTypingGhost()
        #expect(!fresh)
    }

    @Test func aFirstPaintOfATypingRunIsFresh() {
        var s = SuggestionSession()
        _ = s.handle(.contextReady(context(), caret: caret, trigger: .typing))
        _ = s.handle(.firstWordsArrived(Suggestion(text: "again soon"), nil))
        let fresh = s.takeFreshTypingGhost()
        #expect(fresh)
    }

    @Test func aNonTypingDecodeIsFlaggedAsNonTyping() {
        var s = arrive(.forceActivate)
        let other = s.takeFreshNonTypingGhost()
        let again = s.takeFreshNonTypingGhost()
        #expect(other)
        #expect(!again)
        var t = arrive(.typing)
        let typingOther = t.takeFreshNonTypingGhost()
        #expect(!typingOther)
    }

    // A held paint with the grace off (tabGraceMs 0): the ghost counts as settled at once, yet nothing is
    // on screen, so Tab must go to the host.
    @Test func tabWhilePaintIsHeldPassesThroughEvenWithGraceOff() {
        var s = arrive(.typing)
        s.setPaintHeld(true)
        let (decision, effects) = s.interceptKey(.tab)
        #expect(decision == .passThrough)
        #expect(effects.first == .logGate("accept-paint-held"))
        #expect(effects.contains(.present(.none)))
        #expect(s.currentPresentation == .none)
    }

    @Test func optionTabWhilePaintIsHeldClearsTheHeldGhostToo() {
        var s = arrive(.typing)
        s.setPaintHeld(true)
        let (decision, effects) = s.interceptKey(.acceptAll)
        #expect(decision == .passThrough)
        #expect(effects.contains(.present(.none)))
        #expect(s.currentPresentation == .none)
    }

    @Test func tabTakesTheGhostOnceThePaintIsReleased() {
        var s = arrive(.typing)
        s.setPaintHeld(true)
        s.setPaintHeld(false)
        let (decision, _) = s.interceptKey(.tab)
        #expect(decision == .suppress)
    }

    // A correction that arrives while a continuation is held ends the hold (the App drops it on any
    // non-continuation `.present`), so Tab applies the correction instead of passing through.
    @Test func tabAcceptsACorrectionThatArrivedDuringAHeldPaint() {
        var s = arrive(.typing)
        s.setPaintHeld(true)
        let fix = Correction(original: "teh", replacement: "the", charactersBackFromCaret: 3)
        let effects = s.handle(.predictionArrived(Suggestion(text: "again soon"), fix))
        #expect(effects.contains(.present(.correction(fix))))
        s.setPaintHeld(false)
        let (decision, tabEffects) = s.interceptKey(.tab)
        #expect(decision == .suppress)
        #expect(tabEffects.contains(.replace(charactersBack: 3, with: "the")))
    }
}
