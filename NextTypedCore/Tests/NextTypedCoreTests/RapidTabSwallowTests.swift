import Testing
@testable import NextTypedCore

/// A fast typist's extra `Tab` right after the last word of a ghost:
/// swallowed inside a short window, never after typing or a caret move, off at 0 ms.
@Suite struct RapidTabSwallowTests {
    private func context() -> TypingContext {
        TypingContext(textBeforeCaret: "hello world ", textAfterCaret: "", bundleID: "com.test")
    }

    /// A session showing a one-word ghost; the next `Tab` consumes its last word.
    private func oneWordGhost(swallow: Bool = true, text: String = "alpha") -> SuggestionSession {
        var s = SuggestionSession(rapidTabSwallow: swallow)
        _ = s.handle(.contextReady(context(), caret: CaretFacts(hasTextToRight: false), trigger: .typing))
        _ = s.handle(.predictionArrived(Suggestion(text: text), nil))
        return s
    }

    private func hasWindowRequest(_ effects: [Effect]) -> Bool {
        effects.contains { if case .scheduleRapidTabWindow = $0 { return true } else { return false } }
    }

    @Test func knobDefaultsToThreeHundredAndClampsLikeTheGrace() {
        #expect(RapidTabSwallow.milliseconds(stored: nil) == 300)
        #expect(RapidTabSwallow.milliseconds(stored: 0) == 0)
        #expect(RapidTabSwallow.milliseconds(stored: -5) == 0)
        #expect(RapidTabSwallow.milliseconds(stored: 5000) == 1000)
        #expect(RapidTabSwallow.isEnabled(milliseconds: 0) == false)
        #expect(RapidTabSwallow.isEnabled(milliseconds: 300))
    }

    @Test func theAcceptThatTakesTheLastWordOpensTheWindow() {
        var s = oneWordGhost()
        let (decision, effects) = s.interceptKeyIgnoringLanding(.tab)
        #expect(decision == .suppress)
        #expect(effects.contains(.scheduleRapidTabWindow(generation: 1)))
    }

    @Test func aTabInsideTheWindowIsSwallowedAndLogged() {
        var s = oneWordGhost()
        _ = s.interceptKeyIgnoringLanding(.tab)
        let (decision, effects) = s.interceptKeyIgnoringLanding(.tab)
        #expect(decision == .suppress)
        #expect(effects == [.logGate("tab-swallowed")])
    }

    @Test func aTabAfterTheWindowExpiredPassesThrough() {
        var s = oneWordGhost()
        _ = s.interceptKeyIgnoringLanding(.tab)
        _ = s.handle(.rapidTabWindowExpired(generation: 1))
        let (decision, effects) = s.interceptKeyIgnoringLanding(.tab)
        #expect(decision == .passThrough)
        #expect(effects.isEmpty)
    }

    @Test func aStaleExpiryDoesNotCloseANewerWindow() {
        var s = oneWordGhost()
        _ = s.interceptKeyIgnoringLanding(.tab)
        _ = s.handle(.rapidTabWindowExpired(generation: 0))
        #expect(s.interceptKeyIgnoringLanding(.tab).0 == .suppress)
    }

    @Test func aTypedCharacterEndsTheWindowAtOnce() {
        var s = oneWordGhost()
        _ = s.interceptKeyIgnoringLanding(.tab)
        _ = s.handle(.typed("x"))
        #expect(s.interceptKeyIgnoringLanding(.tab).0 == .passThrough)
    }

    @Test func aCaretMoveEndsTheWindowAtOnce() {
        var s = oneWordGhost()
        _ = s.interceptKeyIgnoringLanding(.tab)
        _ = s.handle(.caretMove)
        #expect(s.interceptKeyIgnoringLanding(.tab).0 == .passThrough)
    }

    @Test func aFocusChangeAndAPointerClickEndTheWindow() {
        var a = oneWordGhost()
        _ = a.interceptKeyIgnoringLanding(.tab)
        _ = a.handle(.focusChanged)
        #expect(a.interceptKeyIgnoringLanding(.tab).0 == .passThrough)
        var b = oneWordGhost()
        _ = b.interceptKeyIgnoringLanding(.tab)
        _ = b.handle(.pointer)
        #expect(b.interceptKeyIgnoringLanding(.tab).0 == .passThrough)
    }

    @Test func anAcceptThatLeavesWordsBehindOpensNoWindow() {
        var s = oneWordGhost(text: "alpha beta")
        let (_, effects) = s.interceptKeyIgnoringLanding(.tab)
        #expect(!hasWindowRequest(effects))
        // The remainder is still a ghost, so the next Tab accepts it as usual.
        #expect(s.interceptKeyIgnoringLanding(.tab).0 == .suppress)
    }

    @Test func aGhostThatArrivesInsideTheWindowTakesTabNormally() {
        var s = oneWordGhost()
        _ = s.interceptKeyIgnoringLanding(.tab)
        _ = s.handle(.hostEcho)
        _ = s.handle(.contextReady(context(), caret: CaretFacts(hasTextToRight: false), trigger: .acceptRefill))
        _ = s.handle(.predictionArrived(Suggestion(text: "gamma"), nil))
        let (decision, effects) = s.interceptKeyIgnoringLanding(.tab)
        #expect(decision == .suppress)
        #expect(!effects.contains(.logGate("tab-swallowed")))
    }

    @Test func offByDefaultOpensNoWindowAndSwallowsNothing() {
        var s = oneWordGhost(swallow: false)
        let (_, effects) = s.interceptKeyIgnoringLanding(.tab)
        #expect(!hasWindowRequest(effects))
        #expect(s.interceptKeyIgnoringLanding(.tab).0 == .passThrough)
    }

    @Test func optionTabNeverOpensTheWindow() {
        var s = oneWordGhost()
        let (_, effects) = s.interceptKeyIgnoringLanding(.acceptAll)
        #expect(!hasWindowRequest(effects))
    }

    @Test func aPausedSessionSwallowsNothing() {
        var s = oneWordGhost()
        _ = s.interceptKeyIgnoringLanding(.tab)
        _ = s.handle(.setPaused(true))
        #expect(s.interceptKeyIgnoringLanding(.tab).0 == .passThrough)
    }
}
