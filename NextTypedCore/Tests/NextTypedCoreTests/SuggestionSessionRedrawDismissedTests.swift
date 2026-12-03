import Testing
@testable import NextTypedCore

/// Bringing back the ghost an Esc dismissed: the reducer keeps the dismissed ghost with the text around
/// the caret and the time of the Esc (both passed in, Core has no clock), and `.redrawDismissed`
/// shows it again while nothing changed and fewer than `DismissedGhostMemory.windowSeconds` passed.
@Suite struct SuggestionSessionRedrawDismissedTests {
    private func context(before: String = "hello world ", after: String = "") -> TypingContext {
        TypingContext(textBeforeCaret: before, textAfterCaret: after, bundleID: "com.test")
    }

    private func show(_ text: String, in s: inout SuggestionSession, context: TypingContext? = nil) {
        _ = s.handle(.contextReady(context ?? self.context(), caret: CaretFacts(hasTextToRight: false),
                                   trigger: .typing))
        _ = s.handle(.predictionArrived(Suggestion(text: text), nil))
    }

    private func esc(_ s: inout SuggestionSession, at now: Double = 100) {
        _ = s.interceptKeyIgnoringLanding(.escape, now: now)
    }

    @Test func redrawWithinTheWindowShowsTheSameGhost() {
        var s = SuggestionSession()
        show("the quick brown fox", in: &s)
        let before = s.currentPresentation
        esc(&s)
        #expect(s.currentPresentation == .none)
        let effects = s.handle(.redrawDismissed(context(), now: 105))
        #expect(effects == [.logGate("redraw-dismissed"), .present(before)])
        #expect(s.currentPresentation == before)
    }

    @Test func redrawnGhostTakesTabAtOnce() {
        var s = SuggestionSession(tabGrace: true)
        show("the quick brown fox", in: &s)
        _ = s.handle(.ghostSettled(generation: 1))
        esc(&s)
        _ = s.handle(.redrawDismissed(context(), now: 101))
        let (decision, _) = s.interceptKeyIgnoringLanding(.tab)
        #expect(decision == .suppress)
    }

    @Test func redrawAfterTheWindowIsANoOpWithTheExpiredToken() {
        var s = SuggestionSession()
        show("the quick brown fox", in: &s)
        esc(&s, at: 100)
        let effects = s.handle(.redrawDismissed(context(), now: 110.5))
        #expect(effects == [.logGate("redraw-none reason=expired")])
        #expect(s.currentPresentation == .none)
    }

    @Test func redrawAtExactlyTheWindowEdgeStillWorks() {
        var s = SuggestionSession()
        show("the quick brown fox", in: &s)
        esc(&s, at: 100)
        let effects = s.handle(.redrawDismissed(context(), now: 110))
        #expect(effects.contains(.logGate("redraw-dismissed")))
    }

    @Test func aTypedLetterEndsTheMemory() {
        var s = SuggestionSession()
        show("the quick brown fox", in: &s)
        esc(&s)
        _ = s.handle(.typed("a"))
        let effects = s.handle(.redrawDismissed(context(before: "hello world a"), now: 101))
        #expect(effects == [.logGate("redraw-none reason=text-changed")])
        #expect(s.currentPresentation == .none)
    }

    @Test func aCaretMoveEndsTheMemory() {
        var s = SuggestionSession()
        show("the quick brown fox", in: &s)
        esc(&s)
        _ = s.handle(.caretMove)
        let effects = s.handle(.redrawDismissed(context(), now: 101))
        #expect(effects == [.logGate("redraw-none reason=text-changed")])
    }

    @Test func aClickEndsTheMemory() {
        var s = SuggestionSession()
        show("the quick brown fox", in: &s)
        esc(&s)
        _ = s.handle(.pointer)
        #expect(s.handle(.redrawDismissed(context(), now: 101)) == [.logGate("redraw-none reason=text-changed")])
    }

    @Test func textThatChangedWithoutAnEventIsCaughtByTheFingerprint() {
        var s = SuggestionSession()
        show("the quick brown fox", in: &s)
        esc(&s)
        let moved = s.handle(.redrawDismissed(context(before: "hello "), now: 101))
        #expect(moved == [.logGate("redraw-none reason=text-changed")])
    }

    @Test func textAfterTheCaretIsPartOfTheFingerprint() {
        var s = SuggestionSession()
        show("the quick brown fox", in: &s, context: context(after: " tail"))
        esc(&s)
        let effects = s.handle(.redrawDismissed(context(after: " other"), now: 101))
        #expect(effects == [.logGate("redraw-none reason=text-changed")])
    }

    @Test func noContextCannotRedraw() {
        var s = SuggestionSession()
        show("the quick brown fox", in: &s)
        esc(&s)
        #expect(s.handle(.redrawDismissed(nil, now: 101)) == [.logGate("redraw-none reason=text-changed")])
    }

    @Test func aFocusChangeForgetsTheDismissal() {
        var s = SuggestionSession()
        show("the quick brown fox", in: &s)
        esc(&s)
        _ = s.handle(.focusChanged)
        #expect(s.handle(.redrawDismissed(context(), now: 101)) == [.logGate("redraw-none reason=nothing-dismissed")])
    }

    @Test func nothingDismissedYet() {
        var s = SuggestionSession()
        show("the quick brown fox", in: &s)
        #expect(s.handle(.redrawDismissed(context(), now: 101)) == [.logGate("redraw-none reason=nothing-dismissed")])
        #expect(s.currentPresentation == .continuation("the quick brown fox"))
    }

    @Test func anEscWithNothingShownKeepsTheEarlierMemory() {
        var s = SuggestionSession()
        show("the quick brown fox", in: &s)
        esc(&s, at: 100)
        esc(&s, at: 102)
        #expect(s.handle(.redrawDismissed(context(), now: 103)).contains(.logGate("redraw-dismissed")))
    }

    @Test func aRedrawIsUsedUp() {
        var s = SuggestionSession()
        show("the quick brown fox", in: &s)
        esc(&s)
        _ = s.handle(.redrawDismissed(context(), now: 101))
        #expect(s.handle(.redrawDismissed(context(), now: 102)) == [.logGate("redraw-none reason=nothing-dismissed")])
    }

    @Test func redrawClearsTheFieldPause() {
        var s = SuggestionSession()
        _ = s.handle(.setEscBehaviour(.dismissAndPauseField))
        show("the quick brown fox", in: &s)
        esc(&s)
        _ = s.handle(.redrawDismissed(context(), now: 101))
        // Dismiss it again by typing the ghost away, then ask for a prediction: no pause token.
        _ = s.handle(.typed("x"))
        let effects = s.handle(.contextReady(context(before: "hello world x"),
                                             caret: CaretFacts(hasTextToRight: false), trigger: .typing))
        #expect(!effects.contains(.logGate("esc-field-pause")))
    }

    @Test func redrawLiftsTheEscMute() {
        var s = SuggestionSession()
        show("the quick brown fox", in: &s)
        esc(&s)
        _ = s.handle(.redrawDismissed(context(), now: 101))
        let effects = s.handle(.caretMove)
        #expect(effects.contains { if case .schedulePredict = $0 { return true } else { return false } })
    }

    @Test func canRedrawFollowsTheMemory() {
        var s = SuggestionSession()
        #expect(!s.canRedrawDismissed(now: 100))
        show("the quick brown fox", in: &s)
        #expect(!s.canRedrawDismissed(now: 100))
        esc(&s, at: 100)
        #expect(s.canRedrawDismissed(now: 105))
        #expect(!s.canRedrawDismissed(now: 111))
        _ = s.handle(.typed("a"))
        #expect(!s.canRedrawDismissed(now: 101))
    }

    @Test func aCorrectionDismissedByEscComesBack() {
        var s = SuggestionSession()
        let fix = Correction(original: "teh", replacement: "the", charactersBackFromCaret: 3)
        _ = s.handle(.contextReady(context(before: "hello teh"), caret: CaretFacts(hasTextToRight: false),
                                   trigger: .typing))
        _ = s.handle(.predictionArrived(Suggestion(text: ""), fix))
        let shown = s.currentPresentation
        #expect(shown == .correction(fix))
        esc(&s)
        let effects = s.handle(.redrawDismissed(context(before: "hello teh"), now: 101))
        #expect(effects == [.logGate("redraw-dismissed"), .present(shown)])
    }

    @Test func dismissedGhostFitsOnlyTheSameText() {
        var s = SuggestionSession()
        show("the quick brown fox", in: &s)
        esc(&s)
        #expect(s.dismissedGhostFits(context(), now: 101))
        #expect(!s.dismissedGhostFits(context(before: "hello worl"), now: 101))
        #expect(!s.dismissedGhostFits(nil, now: 101))
        #expect(!s.dismissedGhostFits(context(), now: 200))
    }
}
