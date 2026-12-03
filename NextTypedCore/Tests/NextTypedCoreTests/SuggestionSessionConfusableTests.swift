import Testing
@testable import NextTypedCore

/// The reducer asks for a confusable score at a typed boundary and presents the strike on a win.
@Suite struct SuggestionSessionConfusableTests {
    private let caret = CaretFacts(hasTextToRight: false)
    private let text = "I think their car is very old "
    private let pair = ConfusablePair(language: "en", first: "their", second: "there")

    private func context(_ before: String, language: LanguageVerdict? = .allowed("en")) -> TypingContext {
        TypingContext(textBeforeCaret: before, textAfterCaret: "", bundleID: "com.test", languageVerdict: language)
    }

    private func session(on: Bool = true) -> SuggestionSession {
        var s = SuggestionSession()
        if on { _ = s.handle(.setConfusableFixes(true)) }
        return s
    }

    /// Runs one typing predict at `before` and returns the effects of the prediction result.
    private func predict(_ s: inout SuggestionSession, _ before: String? = nil, language: LanguageVerdict? = .allowed("en"),
                         correction: Correction? = nil) -> [Effect] {
        _ = s.handle(.contextReady(context(before ?? text, language: language), caret: caret, trigger: .typing))
        return s.handle(.predictionArrived(Suggestion(text: ""), correction))
    }

    private func scoreRequest(_ effects: [Effect]) -> (ConfusableCandidate, Int)? {
        for case .scoreConfusable(let candidate, let token) in effects { return (candidate, token) }
        return nil
    }

    private func gates(_ effects: [Effect]) -> [String] {
        effects.compactMap { if case .logGate(let t) = $0 { t } else { nil } }
    }

    @Test func aCandidateAtABoundaryEmitsOneScoreRequest() throws {
        var s = session()
        let effects = predict(&s)
        let (candidate, token) = try #require(scoreRequest(effects))
        #expect(candidate.pair == pair)
        #expect(candidate.typedWindow == "their car is very old")
        #expect(candidate.swappedWindow == "there car is very old")
        #expect(token == 1)
        #expect(effects.filter { if case .scoreConfusable = $0 { true } else { false } }.count == 1)
    }

    @Test func aSkippedLanguageVerdictLogsItsReason() {
        var s = session()
        #expect(gates(predict(&s, language: .open(.short))).contains("confusable-skipped reason=language-short"))
        #expect(gates(predict(&s, language: nil)).contains("confusable-skipped reason=no-verdict"))
    }

    @Test func aSkippedVerdictLogsNothingWhereNoPairWindowExists() {
        var s = session()
        #expect(gates(predict(&s, "I think the car is very old ", language: nil)).isEmpty)
        #expect(gates(predict(&s, "I think the car is very old ", language: .off("en"))).isEmpty)
        #expect(gates(predict(&s, "I think the car is very old", language: .open(.short))).isEmpty)
    }

    @Test func noPairWordEmitsNothing() {
        var s = session()
        #expect(scoreRequest(predict(&s, "I think the car is very old ")) == nil)
    }

    @Test func theSwitchOffEmitsNoEffect() {
        var s = session(on: false)
        #expect(scoreRequest(predict(&s)) == nil)
    }

    @Test func anUnsureLanguageEmitsNothing() {
        var s = session()
        #expect(scoreRequest(predict(&s, language: .open(.unsure))) == nil)
        #expect(scoreRequest(predict(&s, language: nil)) == nil)
    }

    @Test func aWinPresentsTheStrikeAndLogsIt() throws {
        var s = session()
        let (candidate, token) = try #require(scoreRequest(predict(&s)))
        let effects = s.handle(.confusableScored(token: token, typed: -20, swapped: -16.5))
        #expect(effects == [.logGate("confusable-fix pair=their/there margin=3.5"),
                            .present(.correction(candidate.correction))])
        #expect(s.currentPresentation == .correction(candidate.correction))
    }

    @Test func aDasDassGainOfOneStrikesAtItsOwnMargin() throws {
        var s = session()
        let (candidate, token) = try #require(scoreRequest(
            predict(&s, "Ich glaube das es morgen bestimmt regnet ", language: .allowed("de"))))
        let effects = s.handle(.confusableScored(token: token, typed: -23.95, swapped: -22.98))
        #expect(effects == [.logGate("confusable-fix pair=das/dass margin=0.97"),
                            .present(.correction(candidate.correction))])
    }

    @Test func aDasDassGainBelowItsMarginHolds() throws {
        var s = session()
        let (_, token) = try #require(scoreRequest(
            predict(&s, "Ich glaube das es morgen bestimmt regnet ", language: .allowed("de"))))
        let effects = s.handle(.confusableScored(token: token, typed: -20, swapped: -20.2))
        #expect(effects == [.logGate("confusable-kept pair=das/dass margin=-0.2")])
    }

    @Test func aLossPresentsNothing() throws {
        var s = session()
        let (_, token) = try #require(scoreRequest(predict(&s)))
        let effects = s.handle(.confusableScored(token: token, typed: -20, swapped: -19))
        #expect(effects == [.logGate("confusable-kept pair=their/there margin=1.0")])
        #expect(s.currentPresentation == .none)
    }

    @Test func aFailureLogsItsReason() throws {
        for reason in [ConfusableScoreFailure.notLoaded, .cancelled, .error, .noScorer] {
            var s = session()
            let (_, token) = try #require(scoreRequest(predict(&s)))
            let effects = s.handle(.confusableScoreFailed(token: token, reason: reason))
            #expect(effects == [.logGate("confusable-unscored reason=\(reason.rawValue)")])
            #expect(s.currentPresentation == .none)
        }
        #expect(ConfusableScoreFailure.notLoaded.rawValue == "not-loaded")
        #expect(ConfusableScoreFailure.noScorer.rawValue == "no-scorer")
    }

    @Test func aResultAfterAKeystrokeIsDropped() throws {
        var s = session()
        let (_, token) = try #require(scoreRequest(predict(&s)))
        _ = s.handle(.typed("w"))
        let effects = s.handle(.confusableScored(token: token, typed: -20, swapped: -10))
        #expect(effects == [.logGate("confusable-stale")])
        #expect(s.currentPresentation == .none)
    }

    @Test func aResultAfterACaretMoveFocusChangeOrNewRunIsDropped() throws {
        let breakers: [Event] = [
            .caretMove, .pointer, .focusChanged,
            .contextReady(context("elsewhere "), caret: caret, trigger: .typing),
        ]
        for breaker in breakers {
            var s = session()
            let (_, token) = try #require(scoreRequest(predict(&s)))
            _ = s.handle(breaker)
            #expect(s.handle(.confusableScored(token: token, typed: -20, swapped: -10)) == [.logGate("confusable-stale")])
            #expect(s.handle(.confusableScoreFailed(token: token, reason: .error)) == [.logGate("confusable-stale")])
        }
    }

    @Test func aResultAfterATabAcceptIsDropped() throws {
        var s = session()
        _ = s.handle(.contextReady(context(text), caret: caret, trigger: .typing))
        let arrival = s.handle(.predictionArrived(Suggestion(text: "and more"), nil))
        let (_, token) = try #require(scoreRequest(arrival))
        let (_, accept) = s.interceptKeyIgnoringLanding(.tab)
        #expect(accept.contains { if case .insert = $0 { true } else { false } })
        #expect(s.handle(.confusableScored(token: token, typed: -20, swapped: -10)) == [.logGate("confusable-stale")])
    }

    @Test func aShownSpellingFixSuppressesTheRequest() {
        var s = session()
        let teh = Correction(original: "teh", replacement: "the", charactersBackFromCaret: 3)
        let effects = predict(&s, correction: teh)
        #expect(scoreRequest(effects) == nil)
        #expect(gates(effects).contains("confusable-yields to=spelling"))
        #expect(s.currentPresentation == .correction(teh))
    }

    @Test func aShownMechanicalFixSuppressesTheRequest() {
        var s = session()
        let fix = Correction(original: "  ", replacement: " ", charactersBackFromCaret: 2,
                             kind: .mechanical(rule: .doubleSpace))
        let effects = predict(&s, correction: fix)
        #expect(scoreRequest(effects) == nil)
        #expect(gates(effects).contains("confusable-yields to=mechanical"))
    }

    @Test func aShortWindowLogsItsToken() {
        var s = session()
        let effects = predict(&s, "I think their car, is very old ")
        #expect(scoreRequest(effects) == nil)
        #expect(gates(effects).contains("confusable-short-window"))
    }

    @Test func switchingOffRemovesTheStrikeAndDropsTheRequest() throws {
        var s = session()
        let (_, token) = try #require(scoreRequest(predict(&s)))
        _ = s.handle(.confusableScored(token: token, typed: -20, swapped: -10))
        #expect(s.handle(.setConfusableFixes(false)) == [.present(.none)])
        #expect(s.currentPresentation == .none)
    }

    // MARK: Accepting and refusing

    private func showStrike(_ s: inout SuggestionSession) throws -> ConfusableCandidate {
        let (candidate, token) = try #require(scoreRequest(predict(&s)))
        _ = s.handle(.confusableScored(token: token, typed: -20, swapped: -10))
        return candidate
    }

    @Test func tabOnTheStrikeReplacesWithTheSwappedWordAndTheTypedTail() throws {
        var s = session()
        _ = try showStrike(&s)
        let (decision, effects) = s.interceptKeyIgnoringLanding(.tab)
        #expect(decision == .suppress)
        // "their" (5) plus " car is very old " (17) back, written as "there" plus the same tail.
        #expect(effects == [.replace(charactersBack: 22, with: "there car is very old ")])
    }

    @Test func aTypedLetterDropsTheStrike() throws {
        var s = session()
        _ = try showStrike(&s)
        let effects = s.handle(.typed("w"))
        #expect(gates(effects).contains("correction-stale"))
        #expect(s.currentPresentation == .none)
    }

    @Test func aTypedBoundaryShiftsTheStrike() throws {
        var s = session()
        _ = try showStrike(&s)
        let effects = s.handle(.typed(" "))
        #expect(gates(effects).contains("correction-shifted back=23"))
        #expect(s.interceptKeyIgnoringLanding(.tab).1 == [.replace(charactersBack: 23, with: "there car is very old  ")])
    }

    @Test func typingPastTheStrikeRefusesItAtThatPlace() throws {
        var s = session()
        _ = try showStrike(&s)
        _ = s.handle(.typed(" "))
        // The new run replaces the strike; the refusal is recorded as it leaves the screen.
        let leave = predict(&s, text + " ")
        #expect(gates(leave).contains("confusable-refusal pair=their/there"))
        #expect(scoreRequest(leave) == nil)
        #expect(gates(leave).contains("confusable-refused pair=their/there"))
        #expect(s.currentPresentation == .none)
        // A positive control: the same pair at another place is still requested.
        #expect(scoreRequest(predict(&s, "She said their dog is very big ")) != nil)
    }

    @Test func tabAfterABoundaryIsNoRefusal() throws {
        var s = session()
        _ = try showStrike(&s)
        _ = s.handle(.typed(" "))
        _ = s.interceptKeyIgnoringLanding(.tab)
        _ = s.handle(.hostEcho)
        #expect(scoreRequest(predict(&s)) != nil)
    }

    @Test func aConfusableRefusalNeverTouchesTheSpellingIgnoreList() throws {
        var s = session()
        _ = try showStrike(&s)
        _ = s.handle(.typed(" "))
        _ = predict(&s, text + " ")
        #expect(!s.spellRefusals.isIgnored("their"))
    }
}
