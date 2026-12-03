import Testing
@testable import NextTypedCore

/// Force-activate brings back a dismissed ghost inside the window and predicts in every other case.
@Suite struct ForceActivateRedrawTests {
    private func context(before: String = "hello world ") -> TypingContext {
        TypingContext(textBeforeCaret: before, textAfterCaret: "", bundleID: "com.test")
    }

    private func dismissedSession() -> (SuggestionSession, Presentation) {
        var s = SuggestionSession()
        _ = s.handle(.contextReady(context(), caret: CaretFacts(hasTextToRight: false), trigger: .typing))
        _ = s.handle(.predictionArrived(Suggestion(text: "the quick brown fox"), nil))
        let shown = s.currentPresentation
        _ = s.interceptKeyIgnoringLanding(.escape, now: 100)
        return (s, shown)
    }

    @Test func insideTheWindowWithUnchangedTextTheGhostComesBackWithNoPredict() {
        var (s, shown) = dismissedSession()
        let effects = s.handle(.forceActivateRedrawing(context(), now: 105))
        #expect(effects == [.logGate("redraw-dismissed"), .present(shown)])
        #expect(s.currentPresentation == shown)
    }

    @Test func afterTenSecondsItLogsExpiredAndPredicts() {
        var (s, _) = dismissedSession()
        let effects = s.handle(.forceActivateRedrawing(context(), now: 111))
        #expect(effects.first == .logGate("redraw-none reason=expired"))
        #expect(effects.contains(.schedulePredict(trigger: .forceActivate, debounceMs: 0)))
        #expect(s.currentPresentation == .none)
    }

    @Test func afterATypedLetterItLogsTextChangedAndPredicts() {
        var (s, _) = dismissedSession()
        _ = s.handle(.typed("e"))
        let effects = s.handle(.forceActivateRedrawing(context(before: "hello world e"), now: 102))
        #expect(effects.first == .logGate("redraw-none reason=text-changed"))
        #expect(effects.contains(.schedulePredict(trigger: .forceActivate, debounceMs: 0)))
    }

    @Test func aSecondPressAfterATypedLetterLogsNoRedrawNoneAndKeepsNoMemory() {
        var (s, _) = dismissedSession()
        _ = s.handle(.typed("e"))
        let first = s.handle(.forceActivateRedrawing(context(before: "hello world e"), now: 102))
        #expect(first.first == .logGate("redraw-none reason=text-changed"))
        #expect(!s.hasDismissedMemory())
        let second = s.handle(.forceActivate)
        #expect(second == [.schedulePredict(trigger: .forceActivate, debounceMs: 0)])
    }

    @Test func theAppSendsTheRedrawEventWhileAnyMemoryRemains() {
        let empty = SuggestionSession()
        #expect(!empty.hasDismissedMemory())
        var (s, _) = dismissedSession()
        #expect(s.hasDismissedMemory())
        _ = s.handle(.typed("e"))
        #expect(!s.canRedrawDismissed(now: 102))
        #expect(s.hasDismissedMemory())
        var (late, _) = dismissedSession()
        #expect(!late.canRedrawDismissed(now: 111))
        #expect(late.hasDismissedMemory())
    }

    @Test func plainForceActivateStillPredictsWithNoRedrawLog() {
        var s = SuggestionSession()
        let effects = s.handle(.forceActivate)
        #expect(effects == [.schedulePredict(trigger: .forceActivate, debounceMs: 0)])
    }

    @Test func aStoredBindingMovesToForceActivateWhenThatIsUnassigned() {
        let plan = RedrawShortcutMigration.plan(retired: "{\"carbonKeyCode\":2}", forceActivate: nil)
        #expect(plan == .moveToForceActivate("{\"carbonKeyCode\":2}"))
        #expect(plan.logToken == "redraw-shortcut moved-to-force-activate")
    }

    @Test func aStoredBindingIsDroppedWhenForceActivateHasOne() {
        let plan = RedrawShortcutMigration.plan(retired: "{\"carbonKeyCode\":2}", forceActivate: "{\"carbonKeyCode\":3}")
        #expect(plan == .drop)
        #expect(plan.logToken == "redraw-shortcut dropped reason=force-activate-assigned")
    }

    @Test func noStoredBindingChangesNothing() {
        let plan = RedrawShortcutMigration.plan(retired: nil, forceActivate: "x")
        #expect(plan == .nothingStored)
        #expect(plan.logToken == nil)
    }
}
