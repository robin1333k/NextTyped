import Foundation
import NextTypedCore

/// `UserDefaults`-backed preferences, exposed to the loop as an `AppEnablementPolicy`. Persists ONLY
/// preferences — never typed text (the privacy spine). `@unchecked Sendable`: the class holds no
/// mutable state of its own — every read goes straight to `UserDefaults`, which is documented as
/// thread-safe but isn't annotated `Sendable`. That is what lets the screen-OCR provider read the live
/// settings from its own background queue rather than caching a copy that could go stale behind a
/// Settings change.
final class AppSettingsStore: @unchecked Sendable {
    private let defaults: UserDefaults

    /// `defaults` is injectable so a test can use a throwaway suite.
    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    private enum Keys {
        static let globallyEnabled = "globallyEnabled"
        static let overrides = "appOverrides"
        static let screenOCREnabled = "screenOCREnabled"
        static let hostAppearanceMatchingEnabled = "hostAppearanceMatchingEnabled"
        static let personalizationEnabled = "personalizationEnabled"
        static let learningDisabled = "personalizationLearningDisabledBundleIDs"
        static let midTextCompletionEnabled = "midTextCompletionEnabled"
        static let completionLength = "completionLength"
        static let appCompletionLengths = "appCompletionLengths"
        static let paintDelayMs = "paintDelayMs"
        static let spellingVariant = "spellingVariant"
        static let ghostContrast = "ghostContrast"
        static let bubbleTextScale = "bubbleTextScale"
        static let trailingPunctuation = "trailingPunctuation"
        static let interceptBindings = "interceptBindings"
        static let escBehaviour = "escBehaviour"
        static let showMenuBarIcon = "showMenuBarIcon"
        static let appDefaultMode = "appDefaultMode"
        static let siteRules = "siteRules"
        static let blockedWords = "blockedWords"
        static let disabledLanguages = "disabledLanguages"
        static let writingLanguages = "writingLanguages"
        static let appLanguagePins = "appLanguagePins"
        static let dismissedHintBundleIDs = "dismissedHintBundleIDs"
        static let appPresentationPreferences = "appPresentationPreferences"
        static let modelUnloadAfterIdle = "modelUnloadAfterIdle"
        static let modelChoice = "modelChoice"
        static let spellingFixesEnabled = "spellingFixesEnabled"
        static let emojiSuggestionsEnabled = "emojiSuggestionsEnabled"
        static let confusableFixEnabled = "confusableFixEnabled"
        static let completeWithinWords = "completeWithinWords"
        static let codeSpanGateEnabled = "codeSpanGateEnabled"
        static let caseHabitEnabled = "caseHabitEnabled"
        static let windowContextEnabled = "windowContextEnabled"
        static let replyContextEnabled = "replyContextEnabled"
        static let clipboardContextEnabled = "clipboardContextEnabled"
        static let showWordCountInMenuBar = "showWordCountInMenuBar"
        static let batterySuggestOnlyOnDemand = "batterySuggestOnlyOnDemand"
        static let batteryShorterCompletions = "batteryShorterCompletions"
        static let askOnlyModeEnabled = "askOnlyModeEnabled"
        static let acceptChainBrakeEnabled = "acceptChainBrakeEnabled"
    }

    // MARK: Reset

    /// Removes every key `SettingsResetPlan` lists, so each setting reads its default again. Returns the
    /// counts the log line carries. Private data, markers and update keys stay.
    @discardableResult
    func resetAllSettings(plan: SettingsResetPlan = .current) -> (removed: Int, kept: Int) {
        let present = Set(defaults.dictionaryRepresentation().keys)
        let outcome = plan.outcome(presentKeys: present)
        for key in outcome.remove { defaults.removeObject(forKey: key) }
        return (outcome.remove.count, outcome.keptCount)
    }

    // MARK: Ask-only mode

    /// "Suggest only when I ask", on any power source. **Defaults to false**: an absent key reads as off.
    var askOnlyModeEnabled: Bool {
        defaults.bool(forKey: Keys.askOnlyModeEnabled)
    }

    func setAskOnlyModeEnabled(_ enabled: Bool) {
        defaults.set(enabled, forKey: Keys.askOnlyModeEnabled)
    }

    // MARK: Accept-chain brake

    /// "Pause after many accepts in a row". **Defaults to false**: an absent key reads as off.
    var acceptChainBrakeEnabled: Bool {
        defaults.bool(forKey: Keys.acceptChainBrakeEnabled)
    }

    func setAcceptChainBrakeEnabled(_ enabled: Bool) {
        defaults.set(enabled, forKey: Keys.acceptChainBrakeEnabled)
    }

    // MARK: Battery

    /// "Suggest only when I ask while on battery". **Defaults to false**: an absent key reads as off.
    var batterySuggestOnlyOnDemand: Bool {
        defaults.bool(forKey: Keys.batterySuggestOnlyOnDemand)
    }

    func setBatterySuggestOnlyOnDemand(_ enabled: Bool) {
        defaults.set(enabled, forKey: Keys.batterySuggestOnlyOnDemand)
    }

    /// "Shorter suggestions on battery" (CT-61). **Defaults to false**: an absent key reads as off.
    var batteryShorterCompletions: Bool {
        defaults.bool(forKey: Keys.batteryShorterCompletions)
    }

    func setBatteryShorterCompletions(_ enabled: Bool) {
        defaults.set(enabled, forKey: Keys.batteryShorterCompletions)
    }

    var policy: AppEnablementPolicy {
        AppEnablementPolicy(
            globallyEnabled: defaults.object(forKey: Keys.globallyEnabled) as? Bool ?? true,
            overrides: defaults.dictionary(forKey: Keys.overrides) as? [String: Bool] ?? [:],
            defaultMode: DefaultMode(storedValue: defaults.string(forKey: Keys.appDefaultMode)),
            siteRules: SiteRule.decode(defaults.object(forKey: Keys.siteRules))
        )
    }

    /// The Languages switches in General. The stored array lists what is switched off (`en`, `de`, `*`
    /// for all other languages); absent means nothing is off. Read on every context assembly, so a flip
    /// applies to the next predict.
    var languagePolicy: LanguagePolicy {
        LanguagePolicy(stored: defaults.object(forKey: Keys.disabledLanguages))
    }

    func setLanguageDisabled(_ selector: LanguageSelector, _ disabled: Bool) {
        var policy = languagePolicy
        if disabled { policy.disabled.insert(selector) } else { policy.disabled.remove(selector) }
        if policy.disabled.isEmpty {
            defaults.removeObject(forKey: Keys.disabledLanguages)
        } else {
            defaults.set(policy.storedValue, forKey: Keys.disabledLanguages)
        }
    }

    /// The languages the user says they write in, an array of base tags under `writingLanguages`.
    /// Absent means no list. Read on every language decision. Holds language codes only.
    var writingLanguages: WritingLanguages {
        WritingLanguages(stored: defaults.object(forKey: Keys.writingLanguages))
    }

    func setWritingLanguages(_ list: WritingLanguages) {
        if list.isEmpty {
            defaults.removeObject(forKey: Keys.writingLanguages)
        } else {
            defaults.set(list.storedValue, forKey: Keys.writingLanguages)
        }
    }

    /// Per-app language pins from the Apps pane, bundle id to base tag under `appLanguagePins`. Read on
    /// every language decision, tolerant of a damaged stored value. Holds language codes only.
    var appLanguagePins: AppLanguagePins {
        AppLanguagePins(decoding: defaults.object(forKey: Keys.appLanguagePins))
    }

    /// `nil` removes the app's pin ("Detect").
    func setAppLanguagePin(_ tag: String?, forBundleID id: String) {
        var pins = appLanguagePins
        pins.set(tag, for: id)
        if pins.encoded.isEmpty {
            defaults.removeObject(forKey: Keys.appLanguagePins)
        } else {
            defaults.set(pins.encoded, forKey: Keys.appLanguagePins)
        }
    }

    /// Bundle IDs whose setup hint the user dismissed with "Don't show again for this app".
    var dismissedHintBundleIDs: Set<String> {
        Set((defaults.array(forKey: Keys.dismissedHintBundleIDs) as? [String]) ?? [])
    }

    func setDismissedHintBundleIDs(_ ids: Set<String>) {
        defaults.set(ids.sorted(), forKey: Keys.dismissedHintBundleIDs)
    }

    /// Per-app ghost style from the Apps pane, bundle id to `"bubble"` under `appPresentationPreferences`.
    /// Read on every continuation paint. An app with no entry is Automatic.
    var appPresentationPreferences: AppPresentationPreferences {
        AppPresentationPreferences(decoding: defaults.object(forKey: Keys.appPresentationPreferences))
    }

    func setAppPresentationPreference(_ preference: PresentationPreference, forBundleID id: String) {
        var prefs = appPresentationPreferences
        prefs.set(preference, for: id)
        if prefs.encoded.isEmpty {
            defaults.removeObject(forKey: Keys.appPresentationPreferences)
        } else {
            defaults.set(prefs.encoded, forKey: Keys.appPresentationPreferences)
        }
    }

    /// Today's accepted words next to the menu-bar icon. Absent means on.
    var showWordCountInMenuBar: Bool {
        defaults.object(forKey: Keys.showWordCountInMenuBar) as? Bool ?? true
    }

    func setShowWordCountInMenuBar(_ enabled: Bool) {
        defaults.set(enabled, forKey: Keys.showWordCountInMenuBar)
    }

    /// The "Never suggest" list, a JSON array of strings under `blockedWords`. Unreadable data reads as empty.
    var blockedWordList: BlockedWordList {
        BlockedWordList(stored: defaults.object(forKey: Keys.blockedWords))
    }

    func setBlockedWordList(_ list: BlockedWordList) {
        defaults.set(list.stored, forKey: Keys.blockedWords)
    }

    /// The Websites section's rules, read from the same key `policy` reads.
    var siteRuleList: SiteRuleList {
        SiteRuleList(rules: SiteRule.decode(defaults.object(forKey: Keys.siteRules)))
    }

    func setSiteRuleList(_ list: SiteRuleList) {
        defaults.set(list.stored, forKey: Keys.siteRules)
    }

    /// Writes the Apps pane's default mode under `appDefaultMode`; `policy` reads it on every call.
    func setDefaultMode(_ mode: DefaultMode) {
        defaults.set(mode.rawValue, forKey: Keys.appDefaultMode)
    }

    func setGloballyEnabled(_ enabled: Bool) {
        defaults.set(enabled, forKey: Keys.globallyEnabled)
    }

    /// `nil` clears the override (app reverts to default/blocklist behavior).
    func setOverride(_ enabled: Bool?, forBundleID id: String) {
        var dict = defaults.dictionary(forKey: Keys.overrides) as? [String: Bool] ?? [:]
        dict[id] = enabled
        defaults.set(dict, forKey: Keys.overrides)
    }

    // MARK: User switches

    /// "Suggest spelling fixes" (General). Absent means on; read per predict.
    var spellingFixesEnabled: Bool {
        defaults.object(forKey: Keys.spellingFixesEnabled) as? Bool ?? true
    }

    func setSpellingFixesEnabled(_ enabled: Bool) {
        defaults.set(enabled, forKey: Keys.spellingFixesEnabled)
    }

    /// One "Mechanical fixes" switch per rule (General); read per predict. Absent means on, except for the
    /// capital rules, which start off.
    func isMechanicalFixEnabled(_ rule: MechanicalFixRuleID) -> Bool {
        defaults.object(forKey: rule.defaultsKey) as? Bool ?? rule.isOnByDefault
    }

    func setMechanicalFixEnabled(_ rule: MechanicalFixRuleID, _ enabled: Bool) {
        defaults.set(enabled, forKey: rule.defaultsKey)
    }

    /// "Suggest emoji after a colon" (General). Absent means on; seeded into the session at launch and on a flip.
    var emojiSuggestionsEnabled: Bool {
        defaults.object(forKey: Keys.emojiSuggestionsEnabled) as? Bool ?? true
    }

    func setEmojiSuggestionsEnabled(_ enabled: Bool) {
        defaults.set(enabled, forKey: Keys.emojiSuggestionsEnabled)
    }

    /// "Fix commonly confused words" (General). Absent means on; seeded into the session at launch and on a flip.
    var confusableFixEnabled: Bool {
        defaults.object(forKey: Keys.confusableFixEnabled) as? Bool ?? true
    }

    func setConfusableFixEnabled(_ enabled: Bool) {
        defaults.set(enabled, forKey: Keys.confusableFixEnabled)
    }

    /// "Complete the word I am typing" (General). Absent means on; seeded into the session at launch and on a flip.
    var completeWithinWords: Bool {
        defaults.object(forKey: Keys.completeWithinWords) as? Bool ?? true
    }

    func setCompleteWithinWords(_ enabled: Bool) {
        defaults.set(enabled, forKey: Keys.completeWithinWords)
    }

    /// "Pause inside code" (General). Absent means on; seeded into the session at launch and on a flip.
    var codeSpanGateEnabled: Bool {
        defaults.object(forKey: Keys.codeSpanGateEnabled) as? Bool ?? true
    }

    func setCodeSpanGateEnabled(_ enabled: Bool) {
        defaults.set(enabled, forKey: Keys.codeSpanGateEnabled)
    }

    /// Casing follows the writer's habit (no UI; set with `defaults write`). Absent means on; seeded
    /// into the session at launch.
    var caseHabitEnabled: Bool {
        defaults.object(forKey: Keys.caseHabitEnabled) as? Bool ?? true
    }

    /// "Window text" (Privacy). Absent means on; read per predict, so a flip needs no relaunch.
    var windowContextEnabled: Bool {
        defaults.object(forKey: Keys.windowContextEnabled) as? Bool ?? true
    }

    func setWindowContextEnabled(_ enabled: Bool) {
        defaults.set(enabled, forKey: Keys.windowContextEnabled)
    }

    /// "Reply context" (Privacy). Absent means on; read per predict.
    var replyContextEnabled: Bool {
        defaults.object(forKey: Keys.replyContextEnabled) as? Bool ?? true
    }

    func setReplyContextEnabled(_ enabled: Bool) {
        defaults.set(enabled, forKey: Keys.replyContextEnabled)
    }

    /// "Use what I copied as context" (Privacy). **Defaults to false**: an absent key reads as off.
    /// `ClipboardContextSource` re-reads the same key on every predict, so a flip needs no relaunch.
    var clipboardContextEnabled: Bool {
        defaults.object(forKey: Keys.clipboardContextEnabled) as? Bool ?? false
    }

    func setClipboardContextEnabled(_ enabled: Bool) {
        defaults.set(enabled, forKey: Keys.clipboardContextEnabled)
    }

    // MARK: Screen-context OCR

    /// The Privacy-panel OCR toggle. **Defaults to false** — an absent key must read as OFF, so a fresh
    /// install never captures the screen and never asks for Screen Recording.
    var screenOCREnabled: Bool {
        defaults.bool(forKey: Keys.screenOCREnabled)
    }

    func setScreenOCREnabled(_ enabled: Bool) {
        defaults.set(enabled, forKey: Keys.screenOCREnabled)
    }

    // MARK: Host appearance matching

    /// The Privacy-pane toggle. **Defaults to false**: an absent key reads as off, so a fresh install
    /// never captures a pixel for the ghost's look and never asks for Screen Recording because of it.
    var hostAppearanceMatchingEnabled: Bool {
        defaults.bool(forKey: Keys.hostAppearanceMatchingEnabled)
    }

    func setHostAppearanceMatchingEnabled(_ enabled: Bool) {
        defaults.set(enabled, forKey: Keys.hostAppearanceMatchingEnabled)
    }

    // MARK: Mid-text completion / FIM

    /// The mid-text (FIM) master gate — `SuggestionSession.fimEnabled`. **Defaults to false.**
    ///
    /// Deliberately **not** surfaced in Settings yet.
    ///
    ///     defaults write com.robinklotz.NextTyped midTextCompletionEnabled -bool YES
    var midTextCompletionEnabled: Bool {
        defaults.bool(forKey: Keys.midTextCompletionEnabled)
    }

    func setMidTextCompletionEnabled(_ enabled: Bool) {
        defaults.set(enabled, forKey: Keys.midTextCompletionEnabled)
    }

    // MARK: Completion length (General pane)

    /// Stored as the **named step**, so re-tuning what a step means never invalidates a stored
    /// preference; an absent or unrecognised value reads as the shipping default (Medium, the
    /// pre-setting behaviour).
    var completionLength: CompletionLength {
        CompletionLength(stored: defaults.string(forKey: Keys.completionLength))
    }

    /// Per-app lengths from the Apps pane; read on every use, tolerant of a bad stored value.
    var appCompletionLengths: AppCompletionLengths {
        AppCompletionLengths(decoding: defaults.object(forKey: Keys.appCompletionLengths))
    }

    /// `nil` removes the app's override ("Default").
    func setAppCompletionLength(_ length: CompletionLength?, forBundleID id: String) {
        var lengths = appCompletionLengths
        lengths.set(length, for: id)
        defaults.set(lengths.encoded, forKey: Keys.appCompletionLengths)
    }

    func setCompletionLength(_ length: CompletionLength) {
        defaults.set(length.rawValue, forKey: Keys.completionLength)
    }

    // MARK: Paint delay (General pane)

    /// How long the user must stop typing before a fresh ghost shows: 0 (right away, the default), 300,
    /// 600 or 1000 ms. Any other stored value reads as 0.
    ///
    ///     defaults write com.robinklotz.NextTyped paintDelayMs -int 600
    var paintDelayMs: Int {
        PaintDelay.milliseconds(stored: defaults.object(forKey: Keys.paintDelayMs) as? Int)
    }

    func setPaintDelayMs(_ ms: Int) {
        defaults.set(PaintDelay.milliseconds(stored: ms), forKey: Keys.paintDelayMs)
    }

    // MARK: Trailing punctuation (Shortcuts pane)

    /// Which accept keys insert trailing punctuation with the word. Stored as the named case; absent
    /// reads as `bothShortcuts`, the behaviour before the picker existed.
    ///
    ///     defaults write com.robinklotz.NextTyped trailingPunctuation -string neither
    var trailingPunctuation: TrailingPunctuation {
        TrailingPunctuation(stored: defaults.string(forKey: Keys.trailingPunctuation))
    }

    func setTrailingPunctuation(_ value: TrailingPunctuation) {
        defaults.set(value.rawValue, forKey: Keys.trailingPunctuation)
    }

    // MARK: Intercept keys and Esc behaviour (Shortcuts pane)

    /// The chords for accept word, accept all and dismiss, stored as JSON. Absent, unreadable or
    /// colliding data reads as the defaults (`Tab`, `⌥Tab`, `Esc`); `InterceptBindings.restored` decides.
    var interceptBindings: InterceptBindings {
        InterceptBindings.restored(from: defaults.data(forKey: Keys.interceptBindings))
    }

    func setInterceptBindings(_ value: InterceptBindings) {
        if value == .defaults {
            defaults.removeObject(forKey: Keys.interceptBindings)
        } else if let data = try? JSONEncoder().encode(value) {
            defaults.set(data, forKey: Keys.interceptBindings)
        } else {
            acLog("[settings]: interceptBindings encode failed, kept the stored value")
        }
    }

    /// What Esc does beyond hiding the ghost. Absent reads as `dismissOnly`, the Esc before the picker.
    ///
    ///     defaults write com.robinklotz.NextTyped escBehaviour -string dismissAndPauseField
    var escBehaviour: EscBehaviour {
        defaults.string(forKey: Keys.escBehaviour).flatMap(EscBehaviour.init(rawValue:)) ?? .dismissOnly
    }

    func setEscBehaviour(_ value: EscBehaviour) {
        defaults.set(value.rawValue, forKey: Keys.escBehaviour)
    }

    // MARK: Readable ghost (General pane)

    /// Standard (default) or higher. The macOS Increase Contrast setting makes it higher on top of this.
    var ghostContrast: GhostContrast {
        GhostContrast(stored: defaults.string(forKey: Keys.ghostContrast))
    }

    func setGhostContrast(_ level: GhostContrast) {
        defaults.set(level.rawValue, forKey: Keys.ghostContrast)
    }

    /// Size step for the bubble text. Default standard (1.0).
    var bubbleTextScale: BubbleTextScale {
        BubbleTextScale(stored: defaults.string(forKey: Keys.bubbleTextScale))
    }

    func setBubbleTextScale(_ scale: BubbleTextScale) {
        defaults.set(scale.rawValue, forKey: Keys.bubbleTextScale)
    }

    // MARK: Spelling variant (CT-20, General pane)

    /// Off / British / Canadian English, stored as the named case. Default off: output is the
    /// model's own spelling, byte-identical to before the setting existed.
    var spellingVariant: SpellingVariant {
        SpellingVariant(stored: defaults.string(forKey: Keys.spellingVariant))
    }

    func setSpellingVariant(_ variant: SpellingVariant) {
        defaults.set(variant.rawValue, forKey: Keys.spellingVariant)
    }

    // MARK: Model unload (General pane)

    /// When the model leaves RAM. Absent, unknown, or `sec15` in a Release build reads as `.automatic`.
    ///
    ///     defaults write com.robinklotz.NextTyped modelUnloadAfterIdle -string min5
    var modelUnloadSetting: ModelUnloadSetting {
        ModelUnloadSetting(
            storedValue: defaults.string(forKey: Keys.modelUnloadAfterIdle),
            allowDebugValues: Self.allowsDebugUnloadValues)
    }

    func setModelUnloadSetting(_ setting: ModelUnloadSetting) {
        defaults.set(setting.rawValue, forKey: Keys.modelUnloadAfterIdle)
    }

    /// The model the user picked. Absent or unknown reads as `.automatic`, today's folder rule.
    /// `MLXPredictionEngine.currentPlan()` reads the same key from `UserDefaults.standard`.
    ///
    ///     defaults write com.robinklotz.NextTyped modelChoice -string 2b
    var modelChoice: ModelChoice {
        ModelChoice(stored: defaults.string(forKey: Keys.modelChoice))
    }

    func setModelChoice(_ choice: ModelChoice) {
        defaults.set(choice.rawValue, forKey: Keys.modelChoice)
    }

    /// The 15-second value exists for the VM harness and only in DEBUG builds.
    static var allowsDebugUnloadValues: Bool {
        #if DEBUG
        true
        #else
        false
        #endif
    }

    // MARK: Menu bar icon (General pane)

    /// Whether the user wants the menu bar icon. **Absent reads as shown**, so the shipping path is
    /// unchanged. `MenuBarIconPolicy` decides whether the icon is inserted; this is only the wish.
    var showMenuBarIcon: Bool {
        defaults.object(forKey: Keys.showMenuBarIcon) as? Bool ?? true
    }

    func setShowMenuBarIcon(_ show: Bool) {
        defaults.set(show, forKey: Keys.showMenuBarIcon)
    }

    // MARK: Personalization (Privacy pane)

    /// Until then it ships off + experimental.
    var personalizationEnabled: Bool {
        defaults.bool(forKey: Keys.personalizationEnabled)
    }

    func setPersonalizationEnabled(_ enabled: Bool) {
        defaults.set(enabled, forKey: Keys.personalizationEnabled)
    }

    /// The **learning-source denylist**: apps that still get completions but are never learned from.
    /// Deliberately its own list, not the Apps-pane off-switch: "don't learn from my password manager's
    /// notes field" and "don't complete in Terminal" are different questions.
    var learningDisabledBundleIDs: Set<String> {
        Set(defaults.stringArray(forKey: Keys.learningDisabled) ?? [])
    }

    func setLearningEnabled(_ enabled: Bool, forBundleID id: String) {
        var disabled = learningDisabledBundleIDs
        if enabled { disabled.remove(id) } else { disabled.insert(id) }
        defaults.set(Array(disabled).sorted(), forKey: Keys.learningDisabled)
    }

    /// Live personalization settings for the controller, read fresh on every use.
    var personalizationSettings: PersonalizationSettings {
        PersonalizationSettings(
            // The harness forces capture off unless a scenario opted into a throwaway profile: a
            // run's typed sentences must never reach the user's profile.
            enabled: policy.globallyEnabled
                && (personalizationEnabled || HarnessEnvironment.personalization == .temp)
                && HarnessEnvironment.personalization != .off,
            // A harness run neutralises the denylist: it is a preference the harness does not control,
            // and one denylisted fixture host silently fails every capture scenario.
            learningDisabledBundleIDs: HarnessEnvironment.neutralisesLearningDenylist
                ? [] : learningDisabledBundleIDs)
    }

    /// Live OCR settings for `ScreenOCRContextProvider`. The per-app switch is read from the SAME
    /// overrides and default mode the completion policy uses, which is what makes an app that is off in
    /// the Apps pane mean **(a)+(b)** for OCR: no OCR while it is focused *and*
    /// excluded from every capture. With "Only apps I turn on" that is every app without a switch-on.
    /// The shipped blocklist stays out of it (`OCRAppScope`).
    var screenOCRSettings: ScreenOCRSettings {
        let policy = self.policy
        return ScreenOCRSettings(
            enabled: policy.globallyEnabled && screenOCREnabled && !HarnessEnvironment.ocrForcedOff,
            appScope: OCRAppScope(policy: policy))
    }
}
