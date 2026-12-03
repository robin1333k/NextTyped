import Testing
@testable import NextTypedCore

/// Ask-only mode: the on-demand gate on any power source, switched on by the user.
@Suite struct SuggestionSessionAskOnlyTests {
    private let caret = CaretFacts(hasTextToRight: false)
    private let batteryOnDemand = BatteryPosture(onDemandOnly: true, decodeWordCap: 8)

    private func context(_ before: String = "hello world ") -> TypingContext {
        TypingContext(textBeforeCaret: before, textAfterCaret: "", bundleID: "com.test")
    }

    private func askOnlySession() -> SuggestionSession {
        var s = SuggestionSession()
        _ = s.handle(.setAskOnlyMode(true))
        return s
    }

    @Test func typingUnderAskOnlyLogsTheAskOnlyTokenAndKeepsTheCorrection() {
        var s = askOnlySession()
        let c = context()
        #expect(s.handle(.contextReady(c, caret: caret, trigger: .typing))
                == [.surfaceVerdict(.on), .logGate("ask-only trigger=typing"), .present(.none),
                    .runInference(c, wantsCorrection: true, wantsContinuation: false)])
    }

    @Test func caretMoveUnderAskOnlyRunsNoInference() {
        var s = askOnlySession()
        #expect(s.handle(.contextReady(context(), caret: caret, trigger: .caretMoved))
                == [.surfaceVerdict(.on), .logGate("ask-only trigger=caretMoved"), .present(.none)])
    }

    @Test func forceActivateReachesInferenceUnderAskOnly() {
        var s = askOnlySession()
        let c = context()
        #expect(s.handle(.contextReady(c, caret: caret, trigger: .forceActivate))
                == [.surfaceVerdict(.on), .logGate("force-activate override"),
                    .runInference(c, wantsCorrection: false, wantsContinuation: true)])
    }

    @Test func acceptRefillReachesInferenceUnderAskOnly() {
        var s = askOnlySession()
        let c = context()
        #expect(s.handle(.contextReady(c, caret: caret, trigger: .acceptRefill))
                == [.surfaceVerdict(.on), .runInference(c, wantsCorrection: false, wantsContinuation: true)])
    }

    @Test func aMisspelledWordStillShowsItsCorrectionUnderAskOnly() {
        var s = askOnlySession()
        let c = context("I recieve")
        _ = s.handle(.contextReady(c, caret: caret, trigger: .typing))
        let fix = Correction(original: "recieve", replacement: "receive", charactersBackFromCaret: 7)
        let effects = s.handle(.predictionArrived(Suggestion(text: ""), fix))
        #expect(s.currentPresentation == .correction(fix))
        #expect(effects.contains(.present(.correction(fix))))
    }

    @Test func batteryAloneKeepsTheBatteryToken() {
        var s = SuggestionSession()
        _ = s.handle(.setBatteryPosture(batteryOnDemand))
        #expect(s.handle(.contextReady(context(), caret: caret, trigger: .caretMoved))
                == [.surfaceVerdict(.on), .logGate("battery on-demand trigger=caretMoved"), .present(.none)])
    }

    @Test func askOnlyWithBatteryOnDemandLogsAskOnly() {
        var s = askOnlySession()
        _ = s.handle(.setBatteryPosture(batteryOnDemand))
        #expect(s.handle(.contextReady(context(), caret: caret, trigger: .caretMoved))
                == [.surfaceVerdict(.on), .logGate("ask-only trigger=caretMoved"), .present(.none)])
    }

    @Test func switchingAskOnlyOnClearsATypingGhost() {
        var s = SuggestionSession()
        _ = s.handle(.contextReady(context(), caret: caret, trigger: .typing))
        _ = s.handle(.predictionArrived(Suggestion(text: "again soon"), nil))
        #expect(s.currentPresentation != .none)
        #expect(s.handle(.setAskOnlyMode(true)) == [.cancelInFlight, .present(.none)])
        #expect(s.currentPresentation == .none)
    }

    @Test func switchingAskOnlyOnKeepsAForcedGhost() {
        var s = SuggestionSession()
        _ = s.handle(.contextReady(context(), caret: caret, trigger: .forceActivate))
        _ = s.handle(.predictionArrived(Suggestion(text: "again soon"), nil))
        #expect(s.handle(.setAskOnlyMode(true)) == [])
        #expect(s.currentPresentation == .continuation("again soon"))
    }

    @Test func switchingAskOnlyOffSchedulesNothingAndTypingPredictsAgain() {
        var s = askOnlySession()
        #expect(s.handle(.setAskOnlyMode(false)) == [])
        let c = context()
        #expect(s.handle(.contextReady(c, caret: caret, trigger: .typing))
                == [.surfaceVerdict(.on), .runInference(c, wantsCorrection: true, wantsContinuation: true)])
    }

    @Test func pausedSessionStillTakesTheSwitch() {
        var s = SuggestionSession()
        _ = s.handle(.setPaused(true))
        #expect(s.handle(.setAskOnlyMode(true)) == [])
        _ = s.handle(.setPaused(false))
        #expect(s.handle(.contextReady(context(), caret: caret, trigger: .caretMoved))
                == [.surfaceVerdict(.on), .logGate("ask-only trigger=caretMoved"), .present(.none)])
    }
}

@Suite struct AskOnlyPolicyTests {
    @Test func switchOnWithAShortcutIsActive() {
        #expect(AskOnlyPolicy.mode(enabled: true, forceShortcutAssigned: true) == (true, "active"))
    }

    @Test func switchOnWithoutAShortcutIsInactive() {
        #expect(AskOnlyPolicy.mode(enabled: true, forceShortcutAssigned: false) == (false, "no-shortcut"))
    }

    @Test func switchOffIsInactive() {
        #expect(AskOnlyPolicy.mode(enabled: false, forceShortcutAssigned: true) == (false, "pref-off"))
    }
}
