/// Every stored setting the suggestion reducer holds, as one value. The App builds it from the
/// settings store and hands it over with `.applySettings` at launch, after "Reset all settings" and on
/// a harness reset, so the three places cannot drift apart.
///
/// The pause is not in here: it is runtime state, not a stored setting. The defaults are the values a
/// fresh `SuggestionSession` holds.
public struct ReducerSettings: Equatable, Sendable {
    public var completionLength: CompletionLength
    public var trailingPunctuation: TrailingPunctuation
    public var escBehaviour: EscBehaviour
    public var spellingVariant: SpellingVariant
    public var emojiSuggestions: Bool
    public var completeWithinWords: Bool
    public var confusableFixes: Bool
    public var codeSpanGate: Bool
    public var caseHabit: Bool
    public var blockedWords: BlockedWordList
    public var myDetails: MyDetails
    public var fimEnabled: Bool
    public var batteryPosture: BatteryPosture
    public var askOnlyMode: Bool
    public var acceptChainBrake: Bool

    public init(completionLength: CompletionLength = .default,
                trailingPunctuation: TrailingPunctuation = .default,
                escBehaviour: EscBehaviour = .dismissOnly,
                spellingVariant: SpellingVariant = .off,
                emojiSuggestions: Bool = true,
                completeWithinWords: Bool = true,
                confusableFixes: Bool = false,
                codeSpanGate: Bool = true,
                caseHabit: Bool = true,
                blockedWords: BlockedWordList = BlockedWordList(),
                myDetails: MyDetails = MyDetails(),
                fimEnabled: Bool = false,
                batteryPosture: BatteryPosture = .normal,
                askOnlyMode: Bool = false,
                acceptChainBrake: Bool = false) {
        self.completionLength = completionLength
        self.trailingPunctuation = trailingPunctuation
        self.escBehaviour = escBehaviour
        self.spellingVariant = spellingVariant
        self.emojiSuggestions = emojiSuggestions
        self.completeWithinWords = completeWithinWords
        self.confusableFixes = confusableFixes
        self.codeSpanGate = codeSpanGate
        self.caseHabit = caseHabit
        self.blockedWords = blockedWords
        self.myDetails = myDetails
        self.fimEnabled = fimEnabled
        self.batteryPosture = batteryPosture
        self.askOnlyMode = askOnlyMode
        self.acceptChainBrake = acceptChainBrake
    }

    /// One case per field, in the order `.applySettings` runs them. This is the order the App sent
    /// the single events in at launch, so a launch produces the same effects as before.
    public enum Field: CaseIterable, Sendable {
        case completionLength, trailingPunctuation, escBehaviour, spellingVariant, emojiSuggestions,
             completeWithinWords, confusableFixes, codeSpanGate, caseHabit, blockedWords, myDetails,
             fimEnabled, batteryPosture, askOnlyMode, acceptChainBrake
    }

    /// The single settings event that carries this snapshot's value for `field`.
    public func event(for field: Field) -> Event {
        switch field {
        case .completionLength: return .setCompletionLength(completionLength)
        case .trailingPunctuation: return .setTrailingPunctuation(trailingPunctuation)
        case .escBehaviour: return .setEscBehaviour(escBehaviour)
        case .spellingVariant: return .setSpellingVariant(spellingVariant)
        case .emojiSuggestions: return .setEmojiSuggestions(emojiSuggestions)
        case .completeWithinWords: return .setCompleteWithinWords(completeWithinWords)
        case .confusableFixes: return .setConfusableFixes(confusableFixes)
        case .codeSpanGate: return .setCodeSpanGate(codeSpanGate)
        case .caseHabit: return .setCaseHabit(caseHabit)
        case .blockedWords: return .setBlockedWords(blockedWords)
        case .myDetails: return .setMyDetails(myDetails)
        case .fimEnabled: return .setFIMEnabled(fimEnabled)
        case .batteryPosture: return .setBatteryPosture(batteryPosture)
        case .askOnlyMode: return .setAskOnlyMode(askOnlyMode)
        case .acceptChainBrake: return .setAcceptChainBrake(acceptChainBrake)
        }
    }

    /// The single events for every field, in apply order.
    public var events: [Event] { Field.allCases.map(event(for:)) }

    /// The field a single settings event sets, or nil for every other event.
    ///
    /// The switch lists every `Event` case and has no `default`, so a new event does not compile
    /// until someone decides here whether it is a stored reducer setting. A new `set` event that
    /// carries a stored setting needs a field above and a case that returns it.
    public static func field(of event: Event) -> Field? {
        switch event {
        case .setCompletionLength: return .completionLength
        case .setTrailingPunctuation: return .trailingPunctuation
        case .setEscBehaviour: return .escBehaviour
        case .setSpellingVariant: return .spellingVariant
        case .setEmojiSuggestions: return .emojiSuggestions
        case .setCompleteWithinWords: return .completeWithinWords
        case .setConfusableFixes: return .confusableFixes
        case .setCodeSpanGate: return .codeSpanGate
        case .setCaseHabit: return .caseHabit
        case .setBlockedWords: return .blockedWords
        case .setMyDetails: return .myDetails
        case .setFIMEnabled: return .fimEnabled
        case .setBatteryPosture: return .batteryPosture
        case .setAskOnlyMode: return .askOnlyMode
        case .setAcceptChainBrake: return .acceptChainBrake
        // The pause is runtime state; a relaunch starts unpaused.
        case .setPaused, .pauseExpired: return nil
        case .applySettings: return nil
        case .typed, .caretMove, .pointer, .screenshotShortcut, .screenshotDisarmExpired, .hostEcho, .acceptLandingChecked, .acceptLandingTimedOut,
             .focusChanged, .contextReady, .predictionArrived, .typoSuspected, .firstWordsArrived,
             .runCancelled, .forceActivate, .temporaryQuietStarted, .temporaryQuietEnded,
             .ghostSettled, .rapidTabWindowExpired, .fieldPauseExpired, .eventTapBlinded,
             .keptAsWrittenLoaded, .keptAsWrittenCleared, .keptWordRemoved, .confusableScored,
             .confusableScoreFailed:
            return nil
        // A one-shot command (show the dismissed ghost again), not a stored setting.
        case .redrawDismissed, .forceActivateRedrawing: return nil
        }
    }

    /// One log line for the whole snapshot. It carries counts for the never-suggest list and the
    /// user's details, never a word or a value from them.
    public var logSummary: String {
        let filledDetails = [myDetails.name, myDetails.email, myDetails.phone, myDetails.postalAddress,
                             myDetails.signOff].filter { !$0.isEmpty }.count
        func onOff(_ value: Bool) -> String { value ? "on" : "off" }
        return "length=\(completionLength.rawValue) trailing=\(trailingPunctuation.rawValue) "
            + "esc=\(escBehaviour.rawValue) spelling=\(spellingVariant.rawValue) "
            + "emoji=\(onOff(emojiSuggestions)) midWord=\(onOff(completeWithinWords)) "
            + "confusable=\(onOff(confusableFixes)) codeSpan=\(onOff(codeSpanGate)) "
            + "caseHabit=\(onOff(caseHabit)) blockedWords=\(blockedWords.entries.count) "
            + "myDetails=\(filledDetails) fim=\(onOff(fimEnabled)) "
            + "battery=onDemand:\(onOff(batteryPosture.onDemandOnly)),cap:\(batteryPosture.decodeWordCap) "
            + "askOnly=\(onOff(askOnlyMode)) acceptChainBrake=\(onOff(acceptChainBrake))"
    }
}
