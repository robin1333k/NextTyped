import Foundation

/// What "Reset all settings" in About removes from `UserDefaults` and what it leaves alone.
///
/// Removing a key makes its setting read the shipping default again. The plan removes the user's
/// choices (switches, pickers, per-app overrides, site rules, rebound shortcuts) and keeps private data
/// and system state: the never-suggest list, the learning denylist, marker flags for onboarding and the
/// move to Applications, the model source knobs and the update framework's own keys. The learned profile,
/// the usage statistics and the model files are not in `UserDefaults` and are never touched. A key that
/// is in neither list is kept, so an unknown key is never lost.
///
/// `docs/reference/runtime-knobs.md` lists every key; a test fails when a key there is in neither list.
public struct SettingsResetPlan: Equatable, Sendable {
    public enum Disposition: Equatable, Sendable { case remove, keep }

    public let removeKeys: [String]
    public let keepKeys: [String]
    /// Keys that start with one of these are kept (Sparkle writes its own `SU...` keys).
    public let keepPrefixes: [String]

    public init(removeKeys: [String], keepKeys: [String], keepPrefixes: [String]) {
        self.removeKeys = removeKeys
        self.keepKeys = keepKeys
        self.keepPrefixes = keepPrefixes
    }

    public static let current = SettingsResetPlan(
        removeKeys: [
            "globallyEnabled", "appOverrides", "appDefaultMode", "disabledLanguages", "siteRules",
            "writingLanguages", "appLanguagePins", "dismissedHintBundleIDs", "spellingVariant",
            "showMenuBarIcon", "showWordCountInMenuBar", "modelUnloadAfterIdle", "modelChoice",
            "completionLength", "appCompletionLengths", "appPresentationPreferences", "paintDelayMs",
            "batterySuggestOnlyOnDemand", "askOnlyModeEnabled", "acceptChainBrakeEnabled", "batteryShorterCompletions",
            "ghostContrast", "bubbleTextScale", "trailingPunctuation", "interceptBindings", "escBehaviour",
            "windowContextEnabled", "replyContextEnabled", "emojiSuggestionsEnabled", "completeWithinWords",
            "codeSpanGateEnabled", "confusableFixEnabled", "spellingFixesEnabled",
            "screenOCREnabled", "hostAppearanceMatchingEnabled", "clipboardContextEnabled",
            "midTextCompletionEnabled", "personalizationEnabled",
            "mechanicalFixLoneI", "mechanicalFixSentenceCapital", "mechanicalFix.doubleSpace",
            "mechanicalFix.repeatedWord", "mechanicalFix.spaceAfterPeriod",
            "KeyboardShortcuts_togglePause", "KeyboardShortcuts_forceActivate",
            "KeyboardShortcuts_temporaryQuiet",
        ],
        keepKeys: [
            "blockedWords", "personalizationLearningDisabledBundleIDs",
            "moveToApplicationsReregisterLaunchAtLogin",
            "moveToApplicationsDeclined", "onboarding.tabPracticeFinished", "setup.accessibilityPromptShown",
            "inlinePredictionNudgeShown", "updateChannel", "updateFeedURLOverride",
            "modelRepoId", "modelRevision", "modelDirectory", "forceModelDownload",
            "fimModelDirectory", "fimModelRepoId", "fimModelRevision", "fimOrdering",
            "caseHabitEnabled", "spellVetoEnabled", "typoSuspectGateEnabled",
            "tabGraceMs", "rapidTabSwallowMs", "promptWindowMax", "promptFrontReserveFraction",
            "repetitionContextSize", "repetitionPenalty", "snapshotReuseEnabled", "snapshotTailMargin",
            "snapshotMinAdvance", "engineWarmUpEnabled", "benchScoreInterleave",
            "powerSourceOverride", "increaseContrastOverride", "debugModelFreeDiskBytes",
            "debugAcceptLandingBlind", "debugModelFolder", "debugModelCacheRoot",
        ],
        keepPrefixes: ["SU"])

    public func disposition(of key: String) -> Disposition {
        removeKeys.contains(key) ? .remove : .keep
    }

    public struct Outcome: Equatable, Sendable {
        /// Planned keys that are present and get removed.
        public let remove: [String]
        /// How many present keys stay: the listed keep keys and the keep prefixes, nothing else.
        public let keptCount: Int
    }

    /// The keys to remove and the number kept, given the keys that exist in the defaults domain.
    public func outcome(presentKeys: Set<String>) -> Outcome {
        let remove = removeKeys.filter { presentKeys.contains($0) }
        let kept = presentKeys.filter { key in
            keepKeys.contains(key) || keepPrefixes.contains { key.hasPrefix($0) }
        }
        return Outcome(remove: remove, keptCount: kept.count)
    }
}
