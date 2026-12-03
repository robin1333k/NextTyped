import Testing
@testable import NextTypedCore

/// Every accept gets exactly one `[accept]:` line: a check request at the host echo, or a settled
/// unverifiable line when the echo can no longer arrive.
@Suite struct SuggestionSessionAcceptLandingTests {
    private func session(showing text: String, before: String = "hello world ") -> SuggestionSession {
        var s = SuggestionSession()
        let context = TypingContext(textBeforeCaret: before, textAfterCaret: "", windowContext: nil, bundleID: "com.test")
        _ = s.handle(.contextReady(context, caret: CaretFacts(hasTextToRight: false), trigger: .typing))
        _ = s.handle(.predictionArrived(Suggestion(text: text), nil))
        return s
    }

    @Test func echoAfterTabRequestsTheCheckWithTextBeforeAndInserted() {
        var s = session(showing: "again soon")
        _ = s.interceptKey(.tab)
        let effects = s.handle(.hostEcho)
        #expect(effects.first == .verifyAcceptLanding(expectedBefore: "hello world ", inserted: "again", verdictGeneration: 1))
    }

    @Test func acceptAllChecksTheWholeInsertionAndStillRefills() {
        var s = session(showing: "again soon")
        _ = s.interceptKey(.acceptAll)
        let effects = s.handle(.hostEcho)
        #expect(effects == [
            .verifyAcceptLanding(expectedBefore: "hello world ", inserted: "again soon"),
            .schedulePredict(trigger: .acceptRefill, debounceMs: 150),
        ])
    }

    @Test func secondAcceptBeforeTheEchoSettlesTheFirstAsEchoTimeout() {
        var s = session(showing: "again soon later")
        _ = s.interceptKey(.tab)
        let (_, effects) = s.interceptKey(.tab)
        #expect(effects.first == .logAccept("unverifiable reason=echo-timeout"))
    }

    @Test func focusChangeBeforeTheEchoSettlesTheAcceptAsEchoTimeout() {
        var s = session(showing: "again soon")
        _ = s.interceptKey(.tab)
        #expect(s.handle(.focusChanged).first == .logAccept("unverifiable reason=echo-timeout"))
        #expect(!s.handle(.hostEcho).contains { if case .verifyAcceptLanding = $0 { return true } else { return false } })
    }

    @Test func divergingCharacterBeforeTheEchoSettlesTheAcceptAndTheEchoVerifiesNothing() {
        var s = session(showing: "again soon")
        _ = s.interceptKey(.tab)
        var typed: [Effect] = []
        typed += s.handle(.typed("x"))
        let echo = s.handle(.hostEcho)
        let isVerify: @Sendable (Effect) -> Bool = { if case .verifyAcceptLanding = $0 { return true } else { return false } }
        #expect(!echo.contains(where: isVerify))
        #expect(!typed.contains(where: isVerify))
        // The accept is settled exactly once, whichever step tore the ghost down.
        let unverifiable = Effect.logAccept("unverifiable reason=echo-timeout")
        #expect((typed + echo).filter { $0 == unverifiable }.count == 1)
    }

    @Test func gateTeardownAfterAcceptSettlesTheLandingWithTheHide() {
        var s = session(showing: "again soon")
        _ = s.interceptKey(.tab)
        let effects = s.handle(.contextReady(nil, caret: nil, trigger: .typing))
        #expect(effects.contains(.logAccept("unverifiable reason=echo-timeout")))
        #expect(effects.contains(.present(.none)))
        #expect(!s.handle(.hostEcho).contains { if case .verifyAcceptLanding = $0 { return true } else { return false } })
    }

    @Test func eachAcceptIsCheckedOnce() {
        var s = session(showing: "again soon")
        _ = s.interceptKey(.tab)
        _ = s.handle(.hostEcho)
        #expect(s.handle(.hostEcho).isEmpty)
    }

    @Test func aTypeAlongEchoIsNotAnAcceptCheck() {
        var s = session(showing: "again soon")
        _ = s.handle(.typed("a"))
        #expect(!s.handle(.hostEcho).contains { if case .verifyAcceptLanding = $0 { return true } else { return false } })
    }
}

@Suite struct SuggestionSessionClauseStepTests {
    private func session(showing text: String) -> SuggestionSession {
        var s = SuggestionSession()
        let context = TypingContext(textBeforeCaret: "hello world ", textAfterCaret: "", windowContext: nil, bundleID: "com.test")
        _ = s.handle(.contextReady(context, caret: CaretFacts(hasTextToRight: false), trigger: .typing))
        _ = s.handle(.predictionArrived(Suggestion(text: text), nil))
        return s
    }

    @Test func clauseStepSuppressesInsertsTheClauseAndLogsItsWordCount() {
        var s = session(showing: "again soon, then later")
        let (decision, effects) = s.interceptKey(.acceptClause)
        #expect(decision == .suppress)
        #expect(effects.contains(.logAccept("clause-step words=2")))
        #expect(effects.contains(where: { if case .insert("again soon,") = $0 { return true } else { return false } }))
    }

    @Test func withNoGhostTheKeyReachesTheHost() {
        var s = SuggestionSession()
        let (decision, effects) = s.interceptKey(.acceptClause)
        #expect(decision == .passThrough)
        #expect(effects.isEmpty)
    }
}
