import Testing
@testable import NextTypedCore

/// A swallowed `Tab` whose insertion did not land is given back: the buffer is not trimmed and the host
/// gets its own `Tab`.
@Suite struct SuggestionSessionTabPassThroughTests {
    private func session(showing text: String) -> SuggestionSession {
        var s = SuggestionSession()
        let context = TypingContext(textBeforeCaret: "hello world ", textAfterCaret: "", windowContext: nil, bundleID: "com.test")
        _ = s.handle(.contextReady(context, caret: CaretFacts(hasTextToRight: false), trigger: .typing))
        _ = s.handle(.predictionArrived(Suggestion(text: text), nil))
        return s
    }

    private func acceptedTab(_ text: String = "again soon") -> SuggestionSession {
        var s = session(showing: text)
        _ = s.interceptKey(.tab)
        return s
    }

    @Test func tabEchoAsksForAVerdictBeforeAnythingElse() {
        var s = acceptedTab()
        let effects = s.handle(.hostEcho)
        #expect(effects == [.verifyAcceptLanding(expectedBefore: "hello world ", inserted: "again", verdictGeneration: 1)])
    }

    @Test func acceptAllNeverWaitsForAVerdict() {
        var s = session(showing: "again soon")
        _ = s.interceptKey(.acceptAll)
        let effects = s.handle(.hostEcho)
        #expect(effects.first == .verifyAcceptLanding(expectedBefore: "hello world ", inserted: "again soon", verdictGeneration: nil))
    }

    @Test func divergedLandingRestoresTheBufferAndGivesTabBack() {
        var s = acceptedTab()
        _ = s.handle(.hostEcho)
        let effects = s.handle(.acceptLandingChecked(.unverifiable(.diverged), generation: 1))
        #expect(effects == [
            .logAccept("tab-passed-through reason=diverged"),
            .passThroughTab,
            .present(.continuation(ContinuationGhost("again soon"))),
        ])
    }

    @Test func missingLandingIsReportedAsMismatch() {
        var s = acceptedTab()
        _ = s.handle(.hostEcho)
        let effects = s.handle(.acceptLandingChecked(.missing, generation: 1))
        #expect(effects.first == .logAccept("tab-passed-through reason=mismatch"))
        #expect(effects.contains(.passThroughTab))
    }

    @Test func afterTheGiveBackTheNextTabTakesTheSameWordAgain() {
        var s = acceptedTab()
        _ = s.handle(.hostEcho)
        _ = s.handle(.acceptLandingChecked(.unverifiable(.diverged), generation: 1))
        let (decision, effects) = s.interceptKey(.tab)
        #expect(decision == .suppress)
        #expect(effects.first == .insert("again"))
    }

    @Test func givenBackLastWordIsShownAgainAndNoRefillStarts() {
        var s = acceptedTab("again")
        _ = s.handle(.hostEcho)
        let effects = s.handle(.acceptLandingChecked(.unverifiable(.diverged), generation: 1))
        #expect(effects.contains(.passThroughTab))
        #expect(!effects.contains { if case .schedulePredict = $0 { return true } else { return false } })
        #expect(effects.contains { if case .present(.continuation) = $0 { return true } else { return false } })
    }

    @Test func landedVerdictLogsAndContinuesLikeBefore() {
        var s = acceptedTab()
        _ = s.handle(.hostEcho)
        let effects = s.handle(.acceptLandingChecked(.landed, generation: 1))
        #expect(effects.first == .logAccept("landed"))
        #expect(!effects.contains(.passThroughTab))
        #expect(effects.contains { if case .present(.continuation) = $0 { return true } else { return false } })
    }

    @Test func unreadableHostTextKeepsTheAcceptAndNeverPassesThrough() {
        var s = acceptedTab()
        _ = s.handle(.hostEcho)
        let effects = s.handle(.acceptLandingChecked(.unverifiable(.noAXText), generation: 1))
        #expect(effects.first == .logAccept("unverifiable reason=no-ax-text"))
        #expect(!effects.contains(.passThroughTab))
    }

    @Test func exhaustedBufferLandedStillSchedulesTheRefill() {
        var s = acceptedTab("again")
        _ = s.handle(.hostEcho)
        let effects = s.handle(.acceptLandingChecked(.landed, generation: 1))
        #expect(effects == [.logAccept("landed"), .schedulePredict(trigger: .acceptRefill, debounceMs: 150)])
    }

    @Test func verdictWithoutPendingAcceptDoesNothing() {
        var s = session(showing: "again soon")
        #expect(s.handle(.acceptLandingChecked(.unverifiable(.diverged), generation: 1)).isEmpty)
    }

    @Test func tabAcceptStartsALandingClock() {
        var s = session(showing: "again soon")
        let (_, effects) = s.interceptKey(.tab)
        #expect(effects.contains(.scheduleLandingTimeout(generation: 1)))
    }

    @Test func noEchoBeforeTheClockStillAsksForAVerdictAndGivesTabBack() {
        var s = acceptedTab()
        let asked = s.handle(.acceptLandingTimedOut(generation: 1))
        #expect(asked == [.verifyAcceptLanding(expectedBefore: "hello world ", inserted: "again", verdictGeneration: 1)])
        let effects = s.handle(.acceptLandingChecked(.missing, generation: 1))
        #expect(effects.first == .logAccept("tab-passed-through reason=mismatch"))
        #expect(effects.contains(.passThroughTab))
    }

    @Test func clockAfterTheEchoIsIgnored() {
        var s = acceptedTab()
        _ = s.handle(.hostEcho)
        #expect(s.handle(.acceptLandingTimedOut(generation: 1)).isEmpty)
    }

    @Test func staleClockOfAnEarlierAcceptIsIgnored() {
        var s = acceptedTab()
        _ = s.interceptKey(.tab)
        #expect(s.handle(.acceptLandingTimedOut(generation: 1)).isEmpty)
    }

    @Test func staleReadThatLaterShowsTheWordKeepsTheAccept() {
        // The App re-reads once before it answers; a re-read that finds the word answers `landed`.
        var s = acceptedTab()
        _ = s.handle(.hostEcho)
        let effects = s.handle(.acceptLandingChecked(.landed, generation: 1))
        #expect(!effects.contains(.passThroughTab))
    }

    @Test func echoAfterTheTimeoutGiveBackReturnsNoEffects() {
        var s = acceptedTab()
        _ = s.handle(.acceptLandingTimedOut(generation: 1))
        _ = s.handle(.acceptLandingChecked(.missing, generation: 1))
        #expect(s.handle(.hostEcho).isEmpty)
    }

    @Test func lateEchoAfterTheTimeoutAndALandingRunsTheFollowUpOnce() {
        var s = acceptedTab()
        _ = s.handle(.acceptLandingTimedOut(generation: 1))
        let landed = s.handle(.acceptLandingChecked(.landed, generation: 1))
        #expect(landed.first == .logAccept("landed"))
        #expect(s.handle(.hostEcho).isEmpty)
    }
}
