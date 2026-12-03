import Testing
@testable import NextTypedCore

/// Quick `Tab` presses on a slow host: the echo of one insert arrives only after the next `Tab`. Each
/// echo must be matched with the insert it belongs to, so a word that is still on its way is never
/// judged missing and the `Tab` is never handed to the host as well.
@Suite struct SuggestionSessionLateEchoTests {
    /// A host that applies our inserts in order, one per echo, and answers landing checks from the text
    /// it holds at that moment, as the App's AX read does.
    private struct SlowHost {
        var text: String
        var queued: [String] = []
        var effects: [Effect] = []

        mutating func take(_ new: [Effect], into s: inout SuggestionSession) {
            effects += new
            for effect in new {
                switch effect {
                case .insert(let inserted):
                    queued.append(inserted)
                case .verifyAcceptLanding(let before, let inserted, let generation?):
                    let outcome = AcceptLandingCheck.classify(before: before, inserted: inserted, hostTextBeforeCaret: text)
                    take(s.handle(.acceptLandingChecked(outcome, generation: generation)), into: &s)
                default:
                    break
                }
            }
        }

        /// The oldest queued insert lands and the host echoes it.
        mutating func echo(_ s: inout SuggestionSession) {
            guard !queued.isEmpty else { return }
            text += queued.removeFirst()
            take(s.handle(.hostEcho), into: &s)
        }

        mutating func tab(_ s: inout SuggestionSession) {
            let (decision, new) = s.interceptKey(.tab)
            #expect(decision == .suppress)
            take(new, into: &s)
        }
    }

    private func session() -> SuggestionSession {
        var s = SuggestionSession()
        let context = TypingContext(textBeforeCaret: "Heute ist", textAfterCaret: "", windowContext: nil, bundleID: "com.test")
        _ = s.handle(.contextReady(context, caret: CaretFacts(hasTextToRight: false), trigger: .typing))
        _ = s.handle(.predictionArrived(Suggestion(text: " a b c d e f g h"), nil))
        return s
    }

    @Test func eightTabsWithEchoesOneStepLateNeverGiveTheTabBack() {
        var s = session()
        var host = SlowHost(text: "Heute ist")
        host.tab(&s)
        for _ in 2...8 {
            host.tab(&s)
            host.echo(&s)   // the echo of the previous Tab
        }
        host.echo(&s)       // the echo of the eighth Tab

        #expect(host.text == "Heute ist a b c d e f g h")
        #expect(!host.effects.contains(.passThroughTab))
        #expect(!host.effects.contains { if case .logAccept(let t) = $0 { return t.hasPrefix("tab-passed-through") } else { return false } })
        #expect(host.effects.contains(.logAccept("landed")))
        #expect(host.effects.contains(.schedulePredict(trigger: .acceptRefill, debounceMs: 150)))
    }

    @Test func echoOfTheEarlierInsertDoesNotJudgeTheNewestTab() {
        var s = session()
        _ = s.interceptKey(.tab)
        _ = s.interceptKey(.tab)
        #expect(s.handle(.hostEcho) == [.logGate("landing-echo-late")])
        #expect(s.handle(.hostEcho) == [.verifyAcceptLanding(expectedBefore: "Heute ist a", inserted: " b", verdictGeneration: 2)])
    }

    @Test func hostThatMergesTwoEchoesIsStillJudgedByTheLandingClock() {
        var s = session()
        _ = s.interceptKey(.tab)
        _ = s.interceptKey(.tab)
        _ = s.handle(.hostEcho)   // one echo for both inserts
        #expect(s.handle(.acceptLandingTimedOut(generation: 2))
                == [.verifyAcceptLanding(expectedBefore: "Heute ist a", inserted: " b", verdictGeneration: 2)])
    }

    @Test func acceptAllAfterAnUnechoedTabTakesTheNextEchoAndRefills() {
        var s = session()
        _ = s.interceptKey(.tab)
        _ = s.interceptKey(.acceptAll)
        #expect(s.handle(.hostEcho) == [
            .verifyAcceptLanding(expectedBefore: "Heute ist a", inserted: " b c d e f g h"),
            .schedulePredict(trigger: .acceptRefill, debounceMs: 150),
        ])
    }

    /// The read of an earlier landing can finish after the next `Tab` asked for its own verdict. By then
    /// the host holds the newer word too, so the earlier read reports `diverged`; it must not restore the
    /// newer word and hand the `Tab` to the host.
    @Test func verdictOfAnEarlierTabDoesNotJudgeTheNewestOne() {
        var s = session()
        _ = s.interceptKey(.tab)
        #expect(s.handle(.hostEcho) == [.verifyAcceptLanding(expectedBefore: "Heute ist", inserted: " a", verdictGeneration: 1)])
        _ = s.interceptKey(.tab)
        #expect(s.handle(.hostEcho) == [.verifyAcceptLanding(expectedBefore: "Heute ist a", inserted: " b", verdictGeneration: 2)])

        let stale = s.handle(.acceptLandingChecked(.unverifiable(.diverged), generation: 1))
        #expect(stale == [.logGate("landing-verdict-stale")])

        let own = s.handle(.acceptLandingChecked(.landed, generation: 2))
        #expect(own.first == .logAccept("landed"))
        #expect(!own.contains(.passThroughTab))
    }
}
