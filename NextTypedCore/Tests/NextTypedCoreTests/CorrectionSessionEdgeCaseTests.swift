import Testing
@testable import NextTypedCore

/// The reducer never holds a correction the user cannot see, and the accept keys act only on what is
/// on screen.
@Suite struct CorrectionSessionEdgeCaseTests {
    private let caret = CaretFacts(hasTextToRight: false)
    private let teh = Correction(original: "teh", replacement: "the", charactersBackFromCaret: 3)

    private func context(_ before: String = "I read teh") -> TypingContext {
        TypingContext(textBeforeCaret: before, textAfterCaret: "", bundleID: "com.test")
    }

    private func show(_ continuation: String, _ correction: Correction?, in s: inout SuggestionSession) {
        _ = s.handle(.contextReady(context(), caret: caret, trigger: .typing))
        _ = s.handle(.predictionArrived(Suggestion(text: continuation), correction))
    }

    // MARK: Accept all under a correction

    @Test func acceptAllUnderACorrectionAppliesTheCorrectionAndInsertsNoHiddenText() {
        var s = SuggestionSession()
        show(" book is", teh, in: &s)
        #expect(s.currentPresentation == .correction(teh))
        let (decision, effects) = s.interceptKeyIgnoringLanding(.acceptAll)
        #expect(decision == .suppress)
        #expect(effects == [.replace(charactersBack: 3, with: "the")])
        #expect(s.handle(.hostEcho) == [.present(.continuation(" book is"))])
        // The next Tab takes the continuation that is now on screen, never a second replace.
        #expect(s.interceptKeyIgnoringLanding(.tab) == (.suppress, [.insert(" book")]))
    }

    @Test func acceptAllOnACorrectionAloneAppliesIt() {
        var s = SuggestionSession()
        show("", teh, in: &s)
        #expect(s.interceptKeyIgnoringLanding(.acceptAll) == (.suppress, [.replace(charactersBack: 3, with: "the")]))
        #expect(s.currentPresentation == .none)
    }

    @Test func acceptAllWithNothingShownPassesThrough() {
        var s = SuggestionSession()
        #expect(s.interceptKeyIgnoringLanding(.acceptAll) == (.passThrough, []))
    }

    // MARK: A boundary typed before Tab is no refusal

    private let becuase = Correction(original: "becuase", replacement: "because", charactersBackFromCaret: 7)

    @Test func threeSpaceThenTabRoundsDoNotArmTheIgnoreList() {
        var s = SuggestionSession()
        var effects: [Effect] = []
        for _ in 0..<3 {
            _ = s.handle(.contextReady(context("I said becuase"), caret: caret, trigger: .typing))
            effects += s.handle(.predictionArrived(Suggestion(text: ""), becuase))
            effects += s.handle(.typed(" "))
            #expect(s.currentPresentation == .correction(Correction(
                original: "becuase", replacement: "because", charactersBackFromCaret: 8, typedAfter: " ")))
            let (decision, tab) = s.interceptKeyIgnoringLanding(.tab)
            #expect(decision == .suppress)
            #expect(tab == [.replace(charactersBack: 8, with: "because ")])
            effects += tab
            effects += s.handle(.hostEcho)
        }
        #expect(!effects.contains(.logGate("spell-ignore-armed")))
        #expect(!effects.contains(.persistKeptAsWritten("becuase")))
        #expect(s.spellRefusals.isIgnored("becuase") == false)
    }

    @Test func aBoundaryCountsOnceTheNextPredictionNoLongerShowsTheCorrection() {
        var s = SuggestionSession()
        var effects: [Effect] = []
        for _ in 0..<3 {
            _ = s.handle(.contextReady(context("I said becuase"), caret: caret, trigger: .typing))
            effects += s.handle(.predictionArrived(Suggestion(text: ""), becuase))
            effects += s.handle(.typed(" "))
            _ = s.handle(.contextReady(context("I said becuase "), caret: caret, trigger: .typing))
            effects += s.handle(.predictionArrived(Suggestion(text: ""), nil))
        }
        #expect(effects.filter { $0 == .logGate("spell-ignore-armed") }.count == 1)
        #expect(effects.filter { $0 == .persistKeptAsWritten("becuase") }.count == 1)
    }

    // MARK: A held first paint changes nothing

    @Test func aHeldFirstPaintKeepsTheCorrectionOnScreenAndInTheReducer() {
        var s = SuggestionSession()
        show("", teh, in: &s)
        _ = s.handle(.contextReady(context("I read teh "), caret: caret, trigger: .typing))
        let other = Correction(original: "wrold", replacement: "world", charactersBackFromCaret: 5)
        #expect(s.handle(.firstWordsArrived(Suggestion(text: "."), other)) == [.logGate("first-paint held")])
        #expect(s.currentPresentation == .correction(teh))
        #expect(s.interceptKeyIgnoringLanding(.tab) == (.suppress, [.replace(charactersBack: 3, with: "the")]))
    }

    @Test func aHeldFirstPaintWithNothingShownInstallsNoCorrection() {
        var s = SuggestionSession()
        _ = s.handle(.contextReady(context(), caret: caret, trigger: .typing))
        #expect(s.handle(.firstWordsArrived(Suggestion(text: "."), teh)) == [.logGate("first-paint held")])
        #expect(s.currentPresentation == .none)
        #expect(s.interceptKeyIgnoringLanding(.tab) == (.passThrough, []))
    }

    @Test func aHeldFirstPaintWithoutACorrectionKeepsTheShownOne() {
        var s = SuggestionSession()
        show("", teh, in: &s)
        _ = s.handle(.contextReady(context("I read teh "), caret: caret, trigger: .typing))
        #expect(s.handle(.firstWordsArrived(Suggestion(text: "."), nil)) == [.logGate("first-paint held")])
        #expect(s.currentPresentation == .correction(teh))
    }

    // MARK: A correction-only run leaves the redundancy cache alone

    @Test func aCaretMoveAfterACorrectionOnlyRunInfersOnceThePostureIsNormal() {
        var s = SuggestionSession()
        _ = s.handle(.setBatteryPosture(BatteryPosture(onDemandOnly: true, decodeWordCap: BatteryPosture.normal.decodeWordCap)))
        let typed = context("hello world ")
        _ = s.handle(.contextReady(typed, caret: caret, trigger: .typing))
        _ = s.handle(.predictionArrived(Suggestion(text: ""), nil))
        #expect(s.lastSuggestion == nil)
        #expect(s.handle(.setBatteryPosture(.normal)) == [])
        let effects = s.handle(.contextReady(typed, caret: caret, trigger: .caretMoved))
        #expect(effects.contains(.runInference(typed, wantsCorrection: false, wantsContinuation: true)))
    }
}
