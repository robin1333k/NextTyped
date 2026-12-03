import Testing
@testable import NextTypedCore

/// Reducer settings: one snapshot seeds every setting the reducer holds, at launch, on a settings
/// reset and on a harness reset.
@Suite struct SuggestionSessionReducerSettingsTests {
    private let caret = CaretFacts(hasTextToRight: false)

    private func context(_ before: String = "hello world ") -> TypingContext {
        TypingContext(textBeforeCaret: before, textAfterCaret: "", bundleID: "com.test")
    }

    /// Every field away from a fresh session's value.
    private let changed = ReducerSettings(
        completionLength: .short,
        trailingPunctuation: .neither,
        escBehaviour: .dismissAndPauseField,
        spellingVariant: .british,
        emojiSuggestions: false,
        completeWithinWords: false,
        confusableFixes: true,
        codeSpanGate: false,
        caseHabit: false,
        blockedWords: BlockedWordList(entries: ["soon"]),
        myDetails: MyDetails(name: "Ada Lovelace", email: "ada@example.com"),
        fimEnabled: true,
        batteryPosture: BatteryPosture(onDemandOnly: false, decodeWordCap: 5),
        askOnlyMode: false,
        acceptChainBrake: true)

    private func perFieldEvents(_ s: ReducerSettings) -> [Event] {
        [.setCompletionLength(s.completionLength), .setTrailingPunctuation(s.trailingPunctuation),
         .setEscBehaviour(s.escBehaviour), .setSpellingVariant(s.spellingVariant),
         .setEmojiSuggestions(s.emojiSuggestions), .setCompleteWithinWords(s.completeWithinWords),
         .setConfusableFixes(s.confusableFixes), .setCodeSpanGate(s.codeSpanGate),
         .setCaseHabit(s.caseHabit), .setBlockedWords(s.blockedWords), .setMyDetails(s.myDetails),
         .setFIMEnabled(s.fimEnabled), .setBatteryPosture(s.batteryPosture),
         .setAskOnlyMode(s.askOnlyMode), .setAcceptChainBrake(s.acceptChainBrake)]
    }

    private func showingGhost() -> SuggestionSession {
        var s = SuggestionSession()
        _ = s.handle(.contextReady(context(), caret: caret, trigger: .typing))
        _ = s.handle(.predictionArrived(Suggestion(text: "again soon"), nil))
        return s
    }

    @Test func aFreshSessionHoldsTheDefaultSnapshot() {
        #expect(SuggestionSession().reducerSettings == ReducerSettings())
    }

    @Test func applyingASnapshotToAFreshSessionMatchesThePerFieldSequence() {
        var applied = SuggestionSession()
        var perField = SuggestionSession()
        let appliedEffects = applied.handle(.applySettings(changed))
        let perFieldEffects = perFieldEvents(changed).flatMap { perField.handle($0) }
        #expect(appliedEffects == perFieldEffects)
        #expect(applied.reducerSettings == changed)
        #expect(perField.reducerSettings == changed)
    }

    @Test func applyingASnapshotOverAGhostMatchesThePerFieldSequence() {
        var applied = showingGhost()
        var perField = showingGhost()
        let appliedEffects = applied.handle(.applySettings(changed))
        let perFieldEffects = perFieldEvents(changed).flatMap { perField.handle($0) }
        // The length re-windows the ghost, the spelling variant is the first field that tears it
        // down, and the later ones find nothing showing.
        #expect(Array(appliedEffects.prefix(3))
                == [.present(.continuation("again soon")), .cancelInFlight, .present(.none)])
        #expect(appliedEffects == perFieldEffects)
        #expect(applied.currentPresentation == .none)
    }

    @Test func anUnchangedSnapshotProducesNoEffects() {
        var s = showingGhost()
        let shown = s.currentPresentation
        #expect(s.handle(.applySettings(ReducerSettings())) == [])
        #expect(s.currentPresentation == shown)
    }

    @Test func aSnapshotAfterPerFieldFlipsBehavesLikeAFreshSessionSeededWithIt() {
        let target = ReducerSettings(
            completionLength: .short,
            spellingVariant: .british,
            blockedWords: BlockedWordList(entries: ["tomorrow"]))
        var flipped = SuggestionSession()
        for event in [Event.setEmojiSuggestions(false), .setCompletionLength(.long), .setCodeSpanGate(false),
                      .setAskOnlyMode(true), .setSpellingVariant(.canadian), .setFIMEnabled(true),
                      .setBlockedWords(BlockedWordList(entries: ["colour"]))] {
            _ = flipped.handle(event)
        }
        _ = flipped.handle(.applySettings(target))
        var seeded = SuggestionSession()
        _ = seeded.handle(.applySettings(target))

        #expect(flipped.reducerSettings == seeded.reducerSettings)
        #expect(flipped.currentPresentation == seeded.currentPresentation)
        let script: [Event] = [
            .contextReady(context("I like the "), caret: caret, trigger: .typing),
            .predictionArrived(Suggestion(text: "color of the sky tomorrow and later on"), nil),
            .typed("c"),
            .caretMove,
            .contextReady(context("Look at `code"), caret: caret, trigger: .typing),
        ]
        for event in script {
            #expect(flipped.handle(event) == seeded.handle(event))
            #expect(flipped.currentPresentation == seeded.currentPresentation)
        }
    }

    @Test func aSnapshotLandsWhilePaused() {
        var s = SuggestionSession()
        _ = s.handle(.setPaused(true))
        _ = s.handle(.applySettings(changed))
        #expect(s.reducerSettings == changed)
    }

    @Test func everyFieldMapsToItsOwnSetEvent() {
        for field in ReducerSettings.Field.allCases {
            #expect(ReducerSettings.field(of: changed.event(for: field)) == field)
        }
        #expect(changed.events == perFieldEvents(changed))
    }

    @Test func eventsThatAreNotStoredSettingsMapToNoField() {
        #expect(ReducerSettings.field(of: .setPaused(true)) == nil)
        #expect(ReducerSettings.field(of: .typed("a")) == nil)
        #expect(ReducerSettings.field(of: .applySettings(changed)) == nil)
        #expect(ReducerSettings.field(of: .keptAsWrittenCleared) == nil)
    }

    @Test func theLogSummaryNamesEveryFieldAndNoPrivateValue() {
        #expect(changed.logSummary
                == "length=short trailing=neither esc=dismissAndPauseField spelling=british emoji=off "
                + "midWord=off confusable=on codeSpan=off caseHabit=off blockedWords=1 myDetails=2 "
                + "fim=on battery=onDemand:off,cap:5 askOnly=off acceptChainBrake=on")
        #expect(!changed.logSummary.contains("Ada"))
        #expect(!changed.logSummary.contains("example"))
        #expect(!changed.logSummary.contains("soon"))
    }
}
