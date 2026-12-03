import AppKit
import NextTypedCore
import KeyboardShortcuts

/// Wires the Core seams to their macOS implementations and runs the prediction loop as a thin
/// **runtime** over the pure-Core `SuggestionSession` reducer: translate tap/AX/async callbacks
/// into `Event`s, hand them to the session, and interpret the returned `Effect`s. ALL the
/// suggestion-decision *policy* — admission gates, echo refill-vs-rerender, type-along, redundancy
/// restore, screenshot click-suppression, the Tab/Esc tap verdict, pause — now lives in the
/// unit-tested reducer; the App owns only IO + timers + the single cancelable predict Task.
///
/// The continuation engine is MLX (`MLXPredictionEngine`); spell-fix is `NSSpellChecker`.
@MainActor
final class AppCoordinator: ObservableObject {
    /// The one coordinator. `NextTypedApp` observes it (the menu bar icon's insertion is scene state)
    /// and `AppDelegate` drives it.
    static let shared = AppCoordinator()

    @Published var isPaused = false {
        didSet {
            guard isPaused != oldValue else { return }
            // Pause/resume is a reducer decision: pausing cancels in-flight work + clears (effects);
            // an explicit resume regenerates, a timed pause running out does not, so a ghost does not appear unasked.
            if !isPaused, expiringPause {
                interpret(session.handle(.pauseExpired))
            } else {
                interpret(session.handle(.setPaused(isPaused)))
            }
            // Any change of the flag replaces a running timed pause; `startTimedPause` sets its own after.
            if !expiringPause { clearTimedPause() }
            logStatusIfChanged()
        }
    }

    /// Model load state, shown in the menu bar. Starts `.loading` (preload() runs at startup). Only the
    /// engine's `loadEvents()` stream moves it, folded through `ModelLoadStatus` (issue `model-status/210`).
    /// The free-disk refusal of the last model load, for the onboarding Model page. Nil while there is room
    /// or no check ran.
    @Published var modelDiskShortfall: ModelDiskVerdict?
    @Published var modelLoadState: ModelLoadState = .loading {
        didSet { if modelLoadState != oldValue { menuBarStateChanged(); logStatusIfChanged() } }
    }

    /// The folder the model weights were loaded from; `nil` until a load has succeeded (Settings → General).
    @Published var modelFolder: URL?

    /// The onboarding Tab practice step (issue `onboarding/148`). Fed by the real loop below; counts
    /// nothing unless the practice field is on screen.
    let tabPractice = TabPracticeModel()

    /// Launch-at-login state for the menu/Settings toggle. Mirrors the live `SMAppService` status;
    /// written only through `setLaunchAtLogin` so it can never show a state the OS didn't grant.
    /// `private(set)` — the UI flips it via the setter (which re-reads the authoritative status), not by
    /// assigning the published value.
    @Published private(set) var launchAtLogin: Bool = LaunchAtLogin.isEnabled

    // MARK: - Settings surface (read/write for the Settings UI)
    //
    // The loop's single source of truth is `settingsStore.policy`, read FRESH from `UserDefaults` on
    // every keystroke at `currentContext` (AppCoordinator.swift ~L337). So a write here takes effect on
    // the next prediction with no extra wiring; these members only exist so the Settings panes can read
    // and mutate the same store. `objectWillChange.send()` keeps the SwiftUI controls in sync with their
    // own writes (the store isn't itself observable).

    /// Global master switch — the "Enable completions" toggle (General pane). Passthrough to the store.
    var isGloballyEnabled: Bool { settingsStore.policy.globallyEnabled }

    func setGloballyEnabled(_ enabled: Bool) {
        settingsStore.setGloballyEnabled(enabled)
        // The profile hands out nothing while completions are off, so a launch with the switch off
        // seeded an empty ignore list. Seed again when completions come on.
        if enabled && isPersonalizationEnabled { seedKeptAsWritten() }
        objectWillChange.send()
    }

    // Mid-text completion (FIM) has no member here on purpose. Unlike the settings above, the reducer
    // holds it as state rather than re-reading the store per keystroke — it changes which *model* a caret
    // routes to, so a flip must tear down the ghost the other path produced (`.setFIMEnabled`). The
    // Settings pair lands with the model, not before it.

    /// The Short / Medium / Long ghost length (General pane). Like the FIM flag — and unlike the
    /// enablement policy, which the loop re-reads per keystroke — the reducer holds this as state: a
    /// flip must repaint the ghost that is *already* showing, and only the reducer knows what that is.
    /// It costs no inference (the buffer is already decoded), so the event repaints rather than
    /// cancelling anything.
    var completionLength: CompletionLength { settingsStore.completionLength }

    /// The paint delay (General pane): 0, 300, 600 or 1000 ms. Read when a ghost is decided, so a change
    /// applies to the next one; a ghost already held keeps waiting on the value read at each check.
    var paintDelayMs: Int { settingsStore.paintDelayMs }

    func setPaintDelayMs(_ ms: Int) {
        settingsStore.setPaintDelayMs(ms)
        objectWillChange.send()
    }

    func setCompletionLength(_ length: CompletionLength) {
        settingsStore.setCompletionLength(length)
        // The reducer holds the length of the app the user types in, so a global flip only reaches it
        // when that app has no override of its own.
        applyEffectiveLength(forApp: lengthAppID, force: true)
        objectWillChange.send()
    }

    /// The language pin of one app in the Apps pane, or `nil` for "Detect".
    func appLanguagePin(forBundleID id: String) -> String? {
        settingsStore.appLanguagePins.pin(for: id)
    }

    func setAppLanguagePin(_ tag: String?, forBundleID id: String) {
        settingsStore.setAppLanguagePin(tag, forBundleID: id)
        objectWillChange.send()
    }

    /// The ghost style of one app in the Apps pane.
    func appPresentationPreference(forBundleID id: String) -> PresentationPreference {
        settingsStore.appPresentationPreferences.preference(for: id)
    }

    func setAppPresentationPreference(_ preference: PresentationPreference, forBundleID id: String) {
        settingsStore.setAppPresentationPreference(preference, forBundleID: id)
        objectWillChange.send()
    }

    /// The text of the last ghost whose forced-bubble line was logged, so the line appears once per ghost.
    private var lastForcedPresentationText: String?

    /// The preference for the app the user types in; logs `[gate]: presentation-forced` once per ghost.
    private func presentationPreference(forGhost text: String) -> PresentationPreference {
        let preference = settingsStore.appPresentationPreferences.preference(for: lengthAppID)
        if let token = preference.gateToken(app: lengthAppID) {
            if lastForcedPresentationText != text { logGateToken(token) }
            lastForcedPresentationText = text
        } else {
            lastForcedPresentationText = nil
        }
        return preference
    }

    /// The override of one app in the Apps pane, or `nil` for "Default".
    func appCompletionLength(forBundleID id: String) -> CompletionLength? {
        settingsStore.appCompletionLengths.override(for: id)
    }

    func setAppCompletionLength(_ length: CompletionLength?, forBundleID id: String) {
        settingsStore.setAppCompletionLength(length, forBundleID: id)
        if id == lengthAppID { applyEffectiveLength(forApp: id, force: true) }
        objectWillChange.send()
    }

    /// The app whose length the reducer currently holds; `nil` before any surface was accepted.
    private var lengthAppID: String?
    private var appliedLength: CompletionLength?

    /// Hands the reducer the length that applies to `app`: its override, else the global step. Runs when a
    /// surface is accepted (so the next ghost uses it) and when a picker changes. The reducer ignores an
    /// unchanged length, and the log line appears once per app switch, never per keystroke.
    func applyEffectiveLength(forApp app: String?, force: Bool = false) {
        let switched = app != lengthAppID
        lengthAppID = app
        let length = effectiveLength(forApp: app)
        if switched || force { logLengthOverride(app: app, length: length) }
        guard force || length != appliedLength else { return }
        appliedLength = length
        // Repaint at the caret the ghost on screen was painted at: the picker's popup menu may still hold
        // the system-wide focus, so a fresh caret read would find none and hide the ghost.
        dispatch(.setCompletionLength(length), caret: shownCaret)
    }

    private func effectiveLength(forApp app: String?) -> CompletionLength {
        settingsStore.appCompletionLengths.effectiveLength(app: app, global: settingsStore.completionLength)
    }

    private func logLengthOverride(app: String?, length: CompletionLength) {
        guard let app, settingsStore.appCompletionLengths.override(for: app) != nil else { return }
        acLog("[gate]: length-app-override app=%@ length=%@", app, length.rawValue)
    }

    // MARK: Reducer settings

    /// Every stored setting the reducer holds, read from the settings store: the completion length
    /// that applies to the app the reducer last saw, the user's details as loaded, and the battery
    /// and ask-only postures as last sent. Launch, "Reset all settings" and the harness reset all
    /// seed the reducer from this one value.
    func currentReducerSettings() -> ReducerSettings {
        ReducerSettings(
            completionLength: effectiveLength(forApp: lengthAppID),
            trailingPunctuation: settingsStore.trailingPunctuation,
            escBehaviour: settingsStore.escBehaviour,
            spellingVariant: settingsStore.spellingVariant,
            emojiSuggestions: settingsStore.emojiSuggestionsEnabled,
            completeWithinWords: settingsStore.completeWithinWords,
            confusableFixes: settingsStore.confusableFixEnabled,
            codeSpanGate: settingsStore.codeSpanGateEnabled,
            caseHabit: settingsStore.caseHabitEnabled,
            blockedWords: settingsStore.blockedWordList,
            myDetails: myDetails,
            fimEnabled: settingsStore.midTextCompletionEnabled,
            batteryPosture: lastBatteryPosture,
            askOnlyMode: lastAskOnlyActive,
            acceptChainBrake: settingsStore.acceptChainBrakeEnabled)
    }

    // MARK: Battery posture

    private let powerObserver = PowerSourceObserver()
    private var powerSource: PowerSource = .ac
    private var lastBatteryPosture = BatteryPosture.normal
    private var lastPowerLine: String?
    /// The last ghost shown and when, for the menu's "Never suggest" action.
    private var lastShownGhost: (text: String, at: Date)?

    /// True while on-demand mode is active; the menu shows a status line from it.
    @Published private(set) var batteryOnDemandActive = false

    /// The assigned force-activate shortcut, for the menu line and the Settings toggle.
    var forceActivateShortcutDescription: String? {
        KeyboardShortcuts.getShortcut(for: .forceActivate).map { "\($0)" }
    }

    var batterySuggestOnlyOnDemand: Bool { settingsStore.batterySuggestOnlyOnDemand }

    func setBatterySuggestOnlyOnDemand(_ enabled: Bool) {
        settingsStore.setBatterySuggestOnlyOnDemand(enabled)
        recomputeBatteryPosture()
        objectWillChange.send()
    }

    // MARK: Reset all settings

    /// Removes the user's settings (not private data, see `SettingsResetPlan`) and makes every holder of
    /// a setting read the defaults again: the reducer, the event tap bindings, the menu bar, the ask-only
    /// and battery postures and the Settings controls.
    func resetAllSettings() {
        for name in [KeyboardShortcuts.Name.togglePause, .forceActivate, .temporaryQuiet] {
            KeyboardShortcuts.reset(name)
        }
        let modelChoiceBefore = settingsStore.modelChoice
        let counts = settingsStore.resetAllSettings()
        acLog("[settings]: reset removed=%d kept=%d", counts.removed, counts.kept)
        // The never-suggest list, the case habit and the user's details are kept by the reset, so
        // their fields arrive unchanged and the reducer does nothing for them.
        let settings = currentReducerSettings()
        logLengthOverride(app: lengthAppID, length: settings.completionLength)
        appliedLength = settings.completionLength
        if !settings.confusableFixes { confusableScoreTask?.cancel() }
        // Repaint at the caret the ghost on screen was painted at: the Settings window holds the
        // focus, so a fresh caret read would find none and hide the ghost.
        dispatch(.applySettings(settings), caret: shownCaret)
        residencyController.setUnloadRule(settingsStore.modelUnloadSetting)
        hostAppearance.invalidate()
        if settingsStore.modelChoice != modelChoiceBefore {
            Task { await predictionEngine.reloadForModelChoice() }
        }
        eventTap.bindings = settingsStore.interceptBindings
        let fimEnabled = settings.fimEnabled
        Task { [predictionEngine] in await predictionEngine.setFIMEnabled(fimEnabled) }
        recomputeAskOnlyMode()
        recomputeBatteryPosture()
        personalization.refreshSaveability()
        refreshLearnedProfileExists()
        showMenuBarIcon = settingsStore.showMenuBarIcon
        menuBarStateChanged()
        objectWillChange.send()
    }

    func noteSettingsResetCancelled() {
        acLog("[settings]: reset-cancelled")
    }

    var askOnlyModeEnabled: Bool { settingsStore.askOnlyModeEnabled }

    func setAskOnlyModeEnabled(_ enabled: Bool) {
        settingsStore.setAskOnlyModeEnabled(enabled)
        recomputeAskOnlyMode()
        objectWillChange.send()
    }

    /// The last ask-only state sent to the reducer, so the event goes out only on a change.
    private var lastAskOnlyActive = false
    private var lastAskOnlyLine: String?

    /// Recomputes ask-only mode from the switch and the shortcut assignment. Clearing the
    /// force-activate shortcut makes the mode inactive and keeps the stored switch, the same way the
    /// battery option behaves; assigning a shortcut again brings the mode back.
    private func recomputeAskOnlyMode() {
        let result = AskOnlyPolicy.mode(
            enabled: settingsStore.askOnlyModeEnabled,
            forceShortcutAssigned: KeyboardShortcuts.getShortcut(for: .forceActivate) != nil)
        let line = "active=\(result.active ? "on" : "off") reason=\(result.reason)"
        if line != lastAskOnlyLine {
            lastAskOnlyLine = line
            #if DEBUG
            acLog("[ask-only]: %@", line)
            #endif
        }
        guard result.active != lastAskOnlyActive else { return }
        lastAskOnlyActive = result.active
        dispatch(.setAskOnlyMode(result.active))
    }

    var batteryShorterCompletions: Bool { settingsStore.batteryShorterCompletions }

    func setBatteryShorterCompletions(_ enabled: Bool) {
        settingsStore.setBatteryShorterCompletions(enabled)
        recomputeBatteryPosture()
        objectWillChange.send()
    }

    /// The last engine cap update, so a quick flip pair reaches the engine in order.
    private var decodeCapTask: Task<Void, Never>?

    /// Recomputes the posture from the power source, the preference and the shortcut assignment.
    /// Dispatches `.setBatteryPosture` only when the posture changed and logs one `[power]` line per
    /// change, including the first one at launch.
    private func recomputeBatteryPosture() {
        let result = BatteryPolicy.posture(
            source: powerSource,
            preferences: BatteryPreferences(
                suggestOnlyOnDemand: settingsStore.batterySuggestOnlyOnDemand,
                shorterCompletions: settingsStore.batteryShorterCompletions),
            forceShortcutAssigned: KeyboardShortcuts.getShortcut(for: .forceActivate) != nil)
        let posture = result.posture
        batteryOnDemandActive = posture.onDemandOnly
        let line = "source=\(powerSource.rawValue) onDemand=\(posture.onDemandOnly ? "on" : "off") "
            + "cap=\(posture.decodeWordCap) reason=\(result.reason)"
        if line != lastPowerLine {
            lastPowerLine = line
            #if DEBUG
            acLog("[power]: %@", line)
            #endif
        }
        guard posture != lastBatteryPosture else { return }
        let capChanged = posture.decodeWordCap != lastBatteryPosture.decodeWordCap
        lastBatteryPosture = posture
        if capChanged {
            let previous = decodeCapTask
            let engine = predictionEngine
            let cap = posture.decodeWordCap
            decodeCapTask = Task {
                await previous?.value
                await engine.setDecodeWordCap(cap)
            }
        }
        dispatch(.setBatteryPosture(posture))
    }

    private func startBatteryObservation() {
        powerObserver.start { [weak self] source in
            self?.powerSource = source
            self?.recomputeBatteryPosture()
        }
        // The package posts this when the user records, clears or resets a shortcut.
        NotificationCenter.default.addObserver(
            forName: Notification.Name("KeyboardShortcuts_shortcutByNameDidChange"),
            object: nil, queue: .main
        ) { [weak self] note in
            guard (note.userInfo?["name"] as? KeyboardShortcuts.Name) == .forceActivate else { return }
            MainActor.assumeIsolated {
                self?.recomputeBatteryPosture()
                self?.recomputeAskOnlyMode()
                self?.objectWillChange.send()   // the Settings toggle's enabled state reads the shortcut
            }
        }
    }

    /// The trailing punctuation picker (Shortcuts pane). The reducer holds it as state, like the
    /// completion length, and the launch seed below takes the same event a later flip does.
    var trailingPunctuation: TrailingPunctuation { settingsStore.trailingPunctuation }

    func setTrailingPunctuation(_ value: TrailingPunctuation) {
        settingsStore.setTrailingPunctuation(value)
        dispatch(.setTrailingPunctuation(value))
        objectWillChange.send()
    }

    // MARK: Rebindable intercept keys and the Esc picker

    /// The chords for accept word, accept all and dismiss. The event tap reads its own copy, set here
    /// at launch and on every rebind, so a keyDown never reads the defaults store.
    var interceptBindings: InterceptBindings { settingsStore.interceptBindings }

    /// Set slot `slot` of `action` (0 the first key, 1 the second) to `chord`, or return why it is
    /// refused (another slot, typing, navigation, macOS, a global shortcut). A refused chord changes
    /// nothing.
    func rebind(_ action: InterceptAction, slot: Int = 0, to chord: KeyChord) -> BindingRefusal? {
        apply(interceptBindings.rebinding(action, slot: slot, to: chord, globalShortcuts: Self.globalShortcutChords()),
              log: "rebind action=\(action.rawValue) slot=\(slot)")
    }

    /// Clear slot `slot` of `action`. Dismiss may end up with no key; accept word and accept all keep
    /// their last one.
    func clearBinding(_ action: InterceptAction, slot: Int) -> BindingRefusal? {
        apply(interceptBindings.removing(action, slot: slot), log: "clear action=\(action.rawValue) slot=\(slot)")
    }

    /// Put `action` back on our default key with no second key. Refused when the default is now
    /// another action's chord.
    func resetBinding(_ action: InterceptAction) -> BindingRefusal? {
        apply(interceptBindings.resetting(action, globalShortcuts: Self.globalShortcutChords()), log: "reset action=\(action.rawValue)")
    }

    private func apply(_ result: Result<InterceptBindings, BindingRefusal>, log: String) -> BindingRefusal? {
        switch result {
        case .success(let next):
            applyInterceptBindings(next)
            return nil
        case .failure(let refusal):
            acLog("[shortcuts]: \(log) refused reason=\(refusal)")
            return refusal
        }
    }

    private func applyInterceptBindings(_ bindings: InterceptBindings) {
        settingsStore.setInterceptBindings(bindings)
        eventTap.bindings = bindings
        objectWillChange.send()
    }

    /// The chords our `KeyboardShortcuts` registrations hold now (pause, force-activate, quiet, show dismissed).
    static func globalShortcutChords() -> [KeyChord] {
        [KeyboardShortcuts.Name.togglePause, .forceActivate, .temporaryQuiet]
            .compactMap { KeyboardShortcuts.getShortcut(for: $0) }
            .map(KeyChord.init(shortcut:))
    }

    var escBehaviour: EscBehaviour { settingsStore.escBehaviour }

    func setEscBehaviour(_ value: EscBehaviour) {
        settingsStore.setEscBehaviour(value)
        dispatch(.setEscBehaviour(value))
        objectWillChange.send()
    }

    /// English spelling variant (CT-20). The reducer applies it to the finished continuation; a flip
    /// clears the ghost showing, so the next prediction arrives in the new spelling.
    var ghostContrast: GhostContrast { settingsStore.ghostContrast }
    var bubbleTextScale: BubbleTextScale { settingsStore.bubbleTextScale }
    func setGhostContrast(_ level: GhostContrast) { settingsStore.setGhostContrast(level) }
    func setBubbleTextScale(_ scale: BubbleTextScale) { settingsStore.setBubbleTextScale(scale) }

    var spellingVariant: SpellingVariant { settingsStore.spellingVariant }

    func setSpellingVariant(_ variant: SpellingVariant) {
        settingsStore.setSpellingVariant(variant)
        dispatch(.setSpellingVariant(variant))
        objectWillChange.send()
    }

    // MARK: Never-suggest list

    var blockedWords: [String] { settingsStore.blockedWordList.entries }

    /// Adds an entry from the field. On failure nothing is stored.
    func addBlockedWord(_ input: String) -> Result<Void, BlockedWordInputError> {
        switch settingsStore.blockedWordList.adding(input) {
        case .success(let list):
            applyBlockedWords(list)
            return .success(())
        case .failure(let error):
            return .failure(error)
        }
    }

    /// How long the menu may still offer the words of a ghost that has just left the screen.
    private static let blockedWordMenuMemory: TimeInterval = 10

    /// The ghost text the menu action works on: the ghost on screen, else the last one painted within
    /// the last 10 s, in case opening the menu hid it before the user chose.
    private var ghostTextForBlockMenu: String? {
        if case .continuation(let ghost) = session.currentPresentation { return ghost.text }
        if let last = lastShownGhost, Date().timeIntervalSince(last.at) < Self.blockedWordMenuMemory {
            return last.text
        }
        return nil
    }

    /// Words of the ghost the menu bar offers for "Never suggest", empty when no ghost is current.
    var blockWordCandidates: [String] {
        guard let text = ghostTextForBlockMenu else { return [] }
        return BlockedWordCandidates.words(inGhost: text)
    }

    /// Adds `word` to the never-suggest list (the Privacy pane's list and storage) and hides the ghost.
    /// A word already on the list is not added again and logs nothing. Never logs the word.
    @discardableResult
    func blockGhostWord(_ word: String) -> Bool {
        let before = settingsStore.blockedWordList
        guard case .success(let list) = before.adding(word), list != before else { return false }
        applyBlockedWords(list)
        lastShownGhost = nil
        overlay.hide()
        interpret([.logGate("blocked-word added source=menu")])
        return true
    }

    func removeBlockedWord(_ entry: String) {
        applyBlockedWords(settingsStore.blockedWordList.removing(entry))
    }

    func removeAllBlockedWords() {
        applyBlockedWords(BlockedWordList())
    }

    private func applyBlockedWords(_ list: BlockedWordList) {
        settingsStore.setBlockedWordList(list)
        dispatch(.setBlockedWords(list))
        objectWillChange.send()
    }

    // MARK: Model unload

    var modelUnloadSetting: ModelUnloadSetting { settingsStore.modelUnloadSetting }

    /// Persist the choice and hand it to the residency controller, so it applies without a relaunch.
    func setModelUnloadSetting(_ setting: ModelUnloadSetting) {
        settingsStore.setModelUnloadSetting(setting)
        residencyController.setUnloadRule(setting)
        objectWillChange.send()
    }

    // MARK: Model choice

    var modelChoice: ModelChoice { settingsStore.modelChoice }

    /// Store the pick and swap the loaded model at once: the engine releases the weights and loads the
    /// chosen model (its local folder, else the pinned Hub download). A pick equal to the stored one
    /// does nothing.
    func setModelChoice(_ choice: ModelChoice) {
        guard choice != settingsStore.modelChoice else { return }
        settingsStore.setModelChoice(choice)
        objectWillChange.send()
        Task { await predictionEngine.reloadForModelChoice() }
    }

    // MARK: Menu bar icon
    //
    // Whether the icon is inserted is `MenuBarIconPolicy` (Core); this block holds the three facts it
    // reads and the one route to Settings that works while the icon is hidden.

    /// The user's wish, mirrored from the store so SwiftUI redraws on a flip.
    @Published private(set) var showMenuBarIcon: Bool = AppSettingsStore().showMenuBarIcon

    /// Re-read at launch and on every activation (`refreshMenuBarAttention`). A model-state change does
    /// not re-read it. A grant revoked while the app runs is therefore noticed on the next activation,
    /// not instantly.
    @Published private(set) var accessibilityMissing: Bool = !Permissions.hasAccessibility

    /// A reopen of the running app asked for Settings and the icon's label has not served it yet.
    @Published var settingsRequestPending = false

    /// The icon is held in the menu bar for the moment it takes its label to serve a reopen.
    @Published private var iconHeldForSettingsRequest = false

    private var lastLoggedMenuBarState: String?

    // MARK: Surface status line

    /// What the last predict run decided, with the app it was reached for. Memory only: never stored, and
    /// it holds no text, no value length and no window title.
    struct LastSurfaceVerdict: Equatable {
        let bundleID: String
        let verdict: SurfaceVerdict
    }

    @Published private(set) var lastSurfaceVerdict: LastSurfaceVerdict?
    private var lastLoggedStatus: String?

    /// The status the menu shows for the last other app. The verdict counts only for the app it was
    /// reached for (an app switch clears it), and a quiet the user just started shows at once.
    var surfaceStatus: SurfaceStatus {
        var verdict = lastSurfaceVerdict.flatMap { $0.bundleID == lastFrontmostBundleID ? $0.verdict : nil }
        if let id = lastFrontmostBundleID, temporarilyQuietBundleIDs.contains(id),
           verdict == nil || verdict == .on {
            verdict = .temporaryQuiet
        }
        return SurfaceStatus.compose(
            paused: isPaused, accessibilityGranted: !accessibilityMissing,
            modelReady: modelLoadState.canPredict, lastVerdict: verdict)
    }

    /// The `.surfaceVerdict` effect: keep it for the app the user is writing in. Our own windows are
    /// ignored; a run never starts there.
    private func noteSurfaceVerdict(_ verdict: SurfaceVerdict) {
        guard let id = NSWorkspace.shared.frontmostApplication?.bundleIdentifier,
              id != Bundle.main.bundleIdentifier else { return }
        // A run that reached this app means the user is writing in it, even when the workspace feed
        // has not reported the switch yet (it can lag a fresh launch).
        if lastFrontmostBundleID != id { lastFrontmostBundleID = id }
        let current = lastSurfaceVerdict.flatMap { $0.bundleID == id ? $0.verdict : nil }
        let held = siteMemory.heldFromHostlessField
        let shown = SurfaceVerdict.nextShown(current: current, incoming: verdict, siteHeldFromHostlessField: held)
        if shown != verdict { acLog("[gate]: status-held app=%@", id) }
        let value = LastSurfaceVerdict(bundleID: id, verdict: shown)
        if lastSurfaceVerdict != value { lastSurfaceVerdict = value }
        logStatusIfChanged()
    }

    /// An app switch ends the verdict's meaning ("Start typing in a text field" until the next run).
    private func clearSurfaceVerdict(forSwitchTo bundleID: String) {
        siteMemory.forget(unlessBundle: bundleID)
        if let site = lastSite, site.bundleID != bundleID { lastSite = nil }
        guard let last = lastSurfaceVerdict, last.bundleID != bundleID else { return }
        lastSurfaceVerdict = nil
        logStatusIfChanged()
    }

    // MARK: Websites

    /// The host the last context of an app had. Memory only; it holds the host and nothing else, and an
    /// app switch drops it.
    struct LastSite: Equatable {
        let bundleID: String
        let host: String
    }

    @Published private(set) var lastSite: LastSite?

    /// The site and the hold, written inside the enablement decision itself so the run's verdict, which
    /// follows it, always reads the hold that belongs to that run. `lastSite` only mirrors it for the menu.
    private let siteMemory = SiteMemory()

    /// Mirrors the remembered site into the published value the menu reads (main actor only).
    private func publishSite(_ kept: SurfaceIdentity?) {
        let next = kept.flatMap { id in id.host.map { LastSite(bundleID: id.bundleID, host: $0) } }
        if lastSite != next { lastSite = next }
    }

    /// The site the menu offers a toggle for: the last host seen in the app the user is writing in.
    var menuSite: LastSite? {
        guard let site = lastSite, site.bundleID == lastFrontmostBundleID else { return nil }
        return site
    }

    /// Effective state on that site: site rules first, then the app's own choice (the predict path's verdict).
    var menuSiteEnabled: Bool {
        guard let site = menuSite else { return false }
        return settingsStore.policy.verdict(for: SurfaceIdentity(bundleID: site.bundleID, host: site.host)) == .enabled
    }

    /// Whether the menu site has a rule of its own, so the app entry can say so.
    var menuSiteHasRule: Bool {
        guard let site = menuSite else { return false }
        return settingsStore.siteRuleList.hasRule(for: site.host)
    }

    /// The menu toggle "Complete on <host>": writes or updates the exact rule for that host.
    func setCompleteOnLastSite(_ enabled: Bool) {
        guard let site = menuSite else { return }
        settingsStore.setSiteRuleList(settingsStore.siteRuleList.settingExact(host: site.host, enabled: enabled))
        lastSurfaceVerdict = nil
        objectWillChange.send()
        logStatusIfChanged()
    }

    /// The Websites section's rules.
    var siteRules: [SiteRule] { settingsStore.siteRuleList.rules }

    /// Adds a rule from the field. On failure nothing is stored.
    func addSiteRule(_ input: String) -> Result<Void, SiteRuleInputError> {
        switch settingsStore.siteRuleList.adding(input) {
        case .success(let list):
            settingsStore.setSiteRuleList(list)
            objectWillChange.send()
            return .success(())
        case .failure(let error):
            return .failure(error)
        }
    }

    func removeSiteRule(pattern: String) {
        settingsStore.setSiteRuleList(settingsStore.siteRuleList.removing(pattern: pattern))
        objectWillChange.send()
    }

    func setSiteRule(pattern: String, enabled: Bool) {
        settingsStore.setSiteRuleList(settingsStore.siteRuleList.setting(pattern: pattern, enabled: enabled))
        objectWillChange.send()
    }

    /// Effective state of the menu target (pause, site rules excluded: the menu knows no host), read from
    /// the same policy the predict path uses, so the toggle and the Apps pane cannot disagree.
    var menuTargetEnabled: Bool {
        guard let id = lastFrontmostBundleID else { return false }
        return settingsStore.policy.isEnabled(forBundleID: id)
    }

    /// The menu toggle "Complete in <App>": writes the permanent override the Apps pane writes. Never
    /// targets NextTyped itself; `lastFrontmostBundleID` already excludes our bundle, and the guard
    /// here keeps that true if the tracking changes.
    func setCompleteInLastApp(_ enabled: Bool) {
        guard let id = lastFrontmostBundleID, id != Bundle.main.bundleIdentifier else { return }
        setAppOverride(enabled, forBundleID: id)
        lastSurfaceVerdict = nil
        logStatusIfChanged()
    }

    private func logStatusIfChanged() {
#if DEBUG
        let status = surfaceStatus.token
        let line = "\(status) app=\(lastSurfaceVerdict?.bundleID ?? lastFrontmostBundleID ?? "-")"
        guard line != lastLoggedStatus else { return }
        lastLoggedStatus = line
        acLog("[status]: %@", line)
#endif
    }

    // MARK: Menu bar word count

    /// Today's accepted words, from the usage store's own counters.
    @Published private(set) var menuBarWords = 0

    var showWordCountInMenuBar: Bool { settingsStore.showWordCountInMenuBar }

    func setShowWordCountInMenuBar(_ enabled: Bool) {
        settingsStore.setShowWordCountInMenuBar(enabled)
        objectWillChange.send()
#if DEBUG
        if enabled { acLog("[menubar]: words=%d", menuBarWords) }
#endif
    }

    /// What the menu-bar label draws next to the icon, or `nil` for the icon alone.
    var menuBarWordsLabel: String? {
        showWordCountInMenuBar ? MenuBarWordCount.label(words: menuBarWords) : nil
    }

    private func todayWordsChanged(_ words: Int) {
        menuBarWords = words
#if DEBUG
        if showWordCountInMenuBar { acLog("[menubar]: words=%d", words) }
#endif
    }

    /// The pending release of a held icon. A newer request cancels it, so an old release cannot drop
    /// a newer hold.
    private var iconHoldRelease: Task<Void, Never>?

    private var menuBarAttention: MenuBarIconPolicy.AttentionReason? {
        MenuBarIconPolicy.attentionReason(
            accessibilityMissing: accessibilityMissing, modelFailed: modelLoadState.isFailed,
            blockingHostNotice: hostNotice?.isBlocking ?? false)
    }

    /// What `MenuBarExtra(isInserted:)` reads.
    var menuBarIconInserted: Bool {
        #if DEBUG
        // A snapshot run (`--render-settings`) is a second copy of the app beside the user's own; an icon
        // from it looks like a second running NextTyped in the menu bar.
        if Self.isSnapshotRun { return false }
        #endif
        return menuBarIconInsertedByPolicy || iconHeldForSettingsRequest
    }

    #if DEBUG
    private static let isSnapshotRun = SettingsSnapshotRenderer.outputDirectory(from: CommandLine.arguments) != nil
    #endif

    /// The policy's answer alone, without the short hold for a reopen.
    private var menuBarIconInsertedByPolicy: Bool {
        MenuBarIconPolicy.isInserted(userWantsIcon: showMenuBarIcon, needsAttention: menuBarAttention != nil)
    }

    func setShowMenuBarIcon(_ show: Bool) {
        settingsStore.setShowMenuBarIcon(show)
        showMenuBarIcon = show
        menuBarStateChanged()
    }

    /// The binding's setter: the user dragged the icon out of the menu bar (Command-drag). Treated as
    /// the toggle, unless the icon is forced, in which case the drag is undone by the next redraw.
    func menuBarIconInsertionChanged(to inserted: Bool) {
        guard inserted != menuBarIconInserted, menuBarAttention == nil, !iconHeldForSettingsRequest else { return }
        setShowMenuBarIcon(inserted)
    }

    func refreshMenuBarAttention() {
        let missing = !Permissions.hasAccessibility
        if missing != accessibilityMissing { accessibilityMissing = missing }
        menuBarStateChanged()
    }

    /// A reopen of the running app (Finder, Spotlight, Dock). Once Settings has been opened in this
    /// process, its window exists and is ordered in front directly, with no icon involved. Only the first
    /// open of a session needs the icon's label (the one place that owns `openSettings`), so a hidden
    /// icon is held for that moment.
    func requestSettingsFromReopen() {
        if SettingsWindowConfigurator.Coordinator.settingsWindow != nil {
            SettingsWindowConfigurator.Coordinator.openAndFront {}
            return
        }
        // Computed from the policy alone: a second reopen during a hold must keep the hold.
        iconHoldRelease?.cancel()
        iconHoldRelease = nil
        if !menuBarIconInsertedByPolicy {
            iconHeldForSettingsRequest = true
            acLog("[menubar]: icon held for settings request")
        }
        settingsRequestPending = true
    }

    /// The label calls this after it has opened Settings. Releases a held icon once the open is under way.
    func settingsRequestServed() {
        settingsRequestPending = false
        guard iconHeldForSettingsRequest else { return }
        iconHoldRelease?.cancel()
        iconHoldRelease = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled, let self else { return }
            self.iconHeldForSettingsRequest = false
            self.iconHoldRelease = nil
            self.menuBarStateChanged()
        }
    }

    private func menuBarStateChanged() {
#if DEBUG
        let state: String
        if let reason = menuBarAttention, !showMenuBarIcon {
            state = "icon forced reason=\(reason.rawValue)"
        } else {
            state = showMenuBarIcon ? "icon shown" : "icon hidden"
        }
        guard state != lastLoggedMenuBarState else { return }
        lastLoggedMenuBarState = state
        acLog("[menubar]: %@", state)
#endif
    }

    // MARK: Temporary per-app quiet
    //
    // A transient layer ABOVE the stored per-app preference and never a write to it: "I have turned
    // TextEdit off" and "quiet for fifteen minutes" are different statements, and a timer that restored
    // a *guessed* value could end up ENABLING an app the user had deliberately disabled. The decision
    // lives in the reducer (which has no access to `AppSettingsStore` at all, so suppress-only is
    // structural); what the App owns is the expiry timer — the `scheduleScreenshotDisarm` shape — and
    // the ledger the menu reads.

    /// Apps currently quiet, for the menu. A mirror of the reducer's set for UI only; the reducer stays
    /// authoritative for the *decision*, and both are written through the two methods below.
    @Published private(set) var temporarilyQuietBundleIDs: Set<String> = []

    private var quietTimers: [String: Task<Void, Never>] = [:]

    /// The app a temporary quiet would apply to — the one the user is *writing in*.
    ///
    /// Deliberately not `NSWorkspace.frontmostApplication`: opening the menu-bar menu activates
    /// NextTyped, so at the moment the user picks "Pause completions in …" the frontmost app is
    /// **us**. The frontmost feed the residency ladder already installs is filtered against our own
    /// bundle ID instead, which is correct for the hotkey path too (a global hotkey does not activate
    /// an agent app, so the last frontmost app IS the app the key was pressed in).
    private(set) var lastFrontmostBundleID: String?

    /// `(bundleID, display name)` of that app, resolved late so the menu never shows a stale name.
    var temporaryQuietTarget: (bundleID: String, name: String)? {
        guard let id = lastFrontmostBundleID else { return nil }
        let name = NSRunningApplication.runningApplications(withBundleIdentifier: id)
            .first?.localizedName ?? id
        return (id, name)
    }

    /// Start (or restart) the quiet for the app the user is writing in.
    func quietCurrentApp(for duration: TemporaryQuietDuration) {
        guard let id = lastFrontmostBundleID else { return }
        quietTimers.removeValue(forKey: id)?.cancel()
        temporarilyQuietBundleIDs.insert(id)
        // The menu's end time and the expiry timer share one wait, so a scaled debug run shows the real end.
        let wait = duration.sleepSeconds(scale: HarnessEnvironment.quietSecondsScale)
        temporaryQuietEnds[id] = Date().addingTimeInterval(TimeInterval(wait))
        dispatch(.temporaryQuietStarted(bundleID: id))
        quietTimers[id] = Task { [weak self] in
            try? await Task.sleep(for: .seconds(wait))
            guard let self, !Task.isCancelled else { return }
            // The timer half of decision 3c: it lifts the quiet and shows nothing. The reducer holds
            // that rule (`resumedExplicitly: false`), so it is pinned by a test rather than by this
            // call site happening not to ask for a ghost.
            self.endTemporaryQuiet(bundleID: id, resumedExplicitly: false)
        }
        #if DEBUG
        acLog("[quiet]: %@ for %d min", id, duration.minutes)
        #endif
    }

    /// End it. `resumedExplicitly` is the user pressing *resume* — an explicit action produces an
    /// immediate result (the reducer regenerates); an expiring timer does not.
    func endTemporaryQuiet(bundleID: String, resumedExplicitly: Bool) {
        quietTimers.removeValue(forKey: bundleID)?.cancel()
        temporarilyQuietBundleIDs.remove(bundleID)
        temporaryQuietEnds.removeValue(forKey: bundleID)
        dispatch(.temporaryQuietEnded(bundleID: bundleID, resumedExplicitly: resumedExplicitly))
        #if DEBUG
        acLog("[quiet]: %@ ended (%@)", bundleID, resumedExplicitly ? "resumed" : "expired")
        #endif
    }

    // MARK: Timed pause (the menu's "Pause for" submenu)

    /// When the running timed pause ends, or `nil` for no pause or the plain toggle. The menu line reads
    /// it. Never stored: a relaunch starts unpaused, as it does for the plain toggle.
    @Published private(set) var pausedUntil: Date?
    private var pauseTimer: Task<Void, Never>?
    /// True only inside `expirePause`, so `isPaused`'s observer sends `.pauseExpired` instead of an
    /// explicit resume.
    private var expiringPause = false
    private var pauseWakeObserver: NSObjectProtocol?

    /// Pause until the end `PauseSchedule` computes for `choice`, replacing any running pause.
    func startTimedPause(_ choice: PauseChoice) {
        let now = Date()
        let end = PauseSchedule.end(for: choice, now: now, calendar: .current)
        isPaused = true
        clearTimedPause()
        pausedUntil = end
        let wait = PauseSchedule.sleepSeconds(forWait: end.timeIntervalSince(now),
                                              scale: HarnessEnvironment.pauseSecondsScale)
        if HarnessEnvironment.pauseSecondsScale != nil {
            // The menu line and the timer share one wait, so a scaled debug run shows the real end.
            pausedUntil = now.addingTimeInterval(wait)
        }
        let deadline = pausedUntil ?? end
        pauseTimer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(wait))
            guard let self, !Task.isCancelled else { return }
            self.expirePause()
        }
        // A sleeping Mac suspends the timer. Compare the wall clock on wake instead of trusting it.
        if pauseWakeObserver == nil {
            pauseWakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, let until = self.pausedUntil,
                          PauseSchedule.hasEnded(until, now: Date()) else { return }
                    self.expirePause()
                }
            }
        }
        #if DEBUG
        acLog("[pause]: timed until=%@ choice=%@", ISO8601DateFormatter().string(from: deadline), choice.logToken)
        #endif
    }

    /// The timer or a wake past the end ran out: unpause, regenerate nothing.
    private func expirePause() {
        guard pausedUntil != nil else { return }
        clearTimedPause()
        expiringPause = true
        isPaused = false
        expiringPause = false
        #if DEBUG
        acLog("[pause]: expired")
        #endif
    }

    private func clearTimedPause() {
        pauseTimer?.cancel()
        pauseTimer = nil
        pausedUntil = nil
    }

    /// The menu's pause line: the end time while a timed pause runs.
    var pausedStatusText: String {
        PauseSchedule.statusText(until: pausedUntil, now: Date(), calendar: .current)
    }

    /// What the pause shortcut does. The registered handler and the debug `hotkey.fire` command both call it.
    func handlePauseHotkey() {
        isPaused.toggle()
    }

    /// The force-activate shortcut took over "Show dismissed suggestion". A binding stored for the old
    /// slot moves to force-activate when that has none, and is deleted either way.
    private func migrateRetiredRedrawShortcut() {
        let defaults = UserDefaults.standard
        let retiredKey = "KeyboardShortcuts_redrawDismissed"
        let plan = RedrawShortcutMigration.plan(
            retired: defaults.string(forKey: retiredKey),
            forceActivate: defaults.string(forKey: "KeyboardShortcuts_forceActivate"))
        guard let token = plan.logToken else { return }
        if case .moveToForceActivate(let value) = plan {
            defaults.set(value, forKey: "KeyboardShortcuts_forceActivate")
        }
        defaults.removeObject(forKey: retiredKey)
        acLog("[settings]: %@", token)
    }

    /// What the force-activate shortcut does, shared with the debug `hotkey.fire` command.
    /// While a dismissed ghost is kept, the press first tries to bring it back (no predict); the reducer
    /// predicts when it no longer fits. A stale memory (typed letter, caret move, expired window) also takes
    /// the redraw event, so `redraw-none reason=` is logged before the predict.
    /// Cost: while a ghost is kept the press waits on an async context read, with one 150 ms retry.
    /// The menu item (`.redrawDismissed`) and this press (`.forceActivateRedrawing`) stay two events on
    /// purpose: only the press falls through to a predict.
    func handleForceActivateHotkey() {
        guard session.hasDismissedMemory() else {
            dispatch(.forceActivate)
            return
        }
        readContextAndDispatch { context, now in .forceActivateRedrawing(context, now: now) }
    }

    /// Seconds on a clock that only moves forward, the time base the reducer's dismissed-ghost memory uses.
    private var monotonicSeconds: Double { ProcessInfo.processInfo.systemUptime }

    /// Whether the menu item "Show dismissed suggestion" can do something now.
    var canRedrawDismissed: Bool { session.canRedrawDismissed(now: monotonicSeconds) }

    /// What the menu item "Show dismissed suggestion" does, also driven by the debug `hotkey.fire` command:
    /// read the text around the caret and let the reducer decide whether the dismissed ghost still fits.
    func handleRedrawDismissedHotkey() {
        readContextAndDispatch { context, now in .redrawDismissed(context, now: now) }
    }

    private func readContextAndDispatch(_ event: @escaping (TypingContext?, Double) -> Event) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            let outcome = await contextAssembler.assembledContext()
            var context: TypingContext?
            if case .context(let assembled)? = outcome { context = assembled }
            // A host can answer the first read with a stale value right after Esc (the VM run that
            // logged a false text-changed). When the text does not fit yet, read once more.
            if canRedrawDismissed, !session.dismissedGhostFits(context, now: monotonicSeconds) {
                try? await Task.sleep(nanoseconds: 150_000_000)
                if case .context(let again)? = await contextAssembler.assembledContext() { context = again }
            }
            dispatch(event(context, monotonicSeconds))
        }
    }

    /// The hotkey: quiet the current app for the default step, or resume it if it is already quiet.
    /// A key cannot carry a duration — the menu is where one is chosen.
    func toggleTemporaryQuietFromHotkey() {
        guard let id = lastFrontmostBundleID else { return }
        if temporarilyQuietBundleIDs.contains(id) {
            endTemporaryQuiet(bundleID: id, resumedExplicitly: true)
        } else {
            quietCurrentApp(for: TemporaryQuietDuration.hotkeyDefault)
        }
    }

    // MARK: Settings status (General and Apps)

    /// When each active quiet ends, for the Status section and the Apps row captions.
    @Published private(set) var temporaryQuietEnds: [String: Date] = [:]

    /// The model's memory tier, published by `ModelResidencyController`.
    @Published private(set) var residencyState: ModelResidencyPolicy.ModelState = .loaded

    /// Lines for the General Status section. Empty while nothing is paused, quieted or unloaded.
    func settingsStatusLines(now: Date = Date()) -> [StatusLine] {
        SettingsStatusSummary.lines(
            paused: isPaused, quiets: activeQuiets(), residency: residencyState,
            lowMemoryHold: modelLoadState == .heldForMemory, now: now)
    }

    /// The quiet for one app, if it is active; the Apps row reads its caption from it.
    func quiet(forBundleID id: String) -> SettingsStatusSummary.Quiet? {
        activeQuiets().first { $0.bundleID == id }
    }

    private func activeQuiets() -> [SettingsStatusSummary.Quiet] {
        temporaryQuietEnds.map { id, until in
            let name = NSRunningApplication.runningApplications(withBundleIdentifier: id)
                .first?.localizedName ?? id
            return SettingsStatusSummary.Quiet(bundleID: id, appName: name, until: until)
        }
    }

    /// The Resume button of a status line. It calls the same paths as the menu: `isPaused = false`, and
    /// `endTemporaryQuiet(resumedExplicitly: true)`, which regenerates at the caret.
    func perform(_ action: StatusLine.Action) {
        switch action {
        case .resumeAll: isPaused = false
        case .resumeApp(let bundleID): endTemporaryQuiet(bundleID: bundleID, resumedExplicitly: true)
        }
    }

    #if DEBUG
    /// Snapshot fixtures only (`paused`, `quiet`): sets the pause flag and one quiet with 11 min 10 s left,
    /// without starting the expiry timer. Passing `nil` clears both.
    func debugSetStatus(paused: Bool, quietBundleID: String?) {
        isPaused = paused
        if let id = quietBundleID {
            temporaryQuietEnds = [id: Date().addingTimeInterval(11 * 60 + 10)]
            if !addedAppSources.contains(where: { $0.bundleID == id }) {
                addedAppSources.append(AppListing.Source(bundleID: id, name: "Calculator"))
            }
        } else {
            temporaryQuietEnds = [:]
            addedAppSources.removeAll { $0.bundleID == "com.apple.calculator" }
        }
    }
    #endif

    // MARK: User switches

    var isCodeSpanGateEnabled: Bool { settingsStore.codeSpanGateEnabled }
    func setCodeSpanGateEnabled(_ enabled: Bool) {
        settingsStore.setCodeSpanGateEnabled(enabled)
        objectWillChange.send()
        dispatch(.setCodeSpanGate(enabled))
    }

    var isEmojiSuggestionsEnabled: Bool { settingsStore.emojiSuggestionsEnabled }
    func setEmojiSuggestionsEnabled(_ enabled: Bool) {
        settingsStore.setEmojiSuggestionsEnabled(enabled)
        objectWillChange.send()
        dispatch(.setEmojiSuggestions(enabled))
    }

    var isConfusableFixEnabled: Bool { settingsStore.confusableFixEnabled }
    func setConfusableFixEnabled(_ enabled: Bool) {
        settingsStore.setConfusableFixEnabled(enabled)
        objectWillChange.send()
        if !enabled { confusableScoreTask?.cancel() }
        dispatch(.setConfusableFixes(enabled))
    }

    var isAcceptChainBrakeEnabled: Bool { settingsStore.acceptChainBrakeEnabled }
    func setAcceptChainBrakeEnabled(_ enabled: Bool) {
        settingsStore.setAcceptChainBrakeEnabled(enabled)
        objectWillChange.send()
        dispatch(.setAcceptChainBrake(enabled))
    }

    var isCompleteWithinWordsEnabled: Bool { settingsStore.completeWithinWords }
    func setCompleteWithinWordsEnabled(_ enabled: Bool) {
        settingsStore.setCompleteWithinWords(enabled)
        objectWillChange.send()
        dispatch(.setCompleteWithinWords(enabled))
    }

    var isSpellingFixesEnabled: Bool { settingsStore.spellingFixesEnabled }
    func setSpellingFixesEnabled(_ enabled: Bool) {
        settingsStore.setSpellingFixesEnabled(enabled)
        objectWillChange.send()
    }

    func isMechanicalFixOn(_ rule: MechanicalFixRuleID) -> Bool { settingsStore.isMechanicalFixEnabled(rule) }
    func setMechanicalFix(_ rule: MechanicalFixRuleID, on enabled: Bool) {
        settingsStore.setMechanicalFixEnabled(rule, enabled)
        objectWillChange.send()
    }

    /// A General-pane Languages switch: on means suggestions for that language.
    func isLanguageOn(_ selector: LanguageSelector) -> Bool {
        !settingsStore.languagePolicy.disabled.contains(selector)
    }

    func setLanguage(_ selector: LanguageSelector, on: Bool) {
        settingsStore.setLanguageDisabled(selector, !on)
        objectWillChange.send()
    }

    /// The General-pane "Languages I write in" list; empty means detection alone decides.
    var writingLanguages: WritingLanguages { settingsStore.writingLanguages }

    func setWritingLanguages(_ list: WritingLanguages) {
        settingsStore.setWritingLanguages(list)
        objectWillChange.send()
    }

    var isWindowContextEnabled: Bool { settingsStore.windowContextEnabled }
    func setWindowContextEnabled(_ enabled: Bool) {
        settingsStore.setWindowContextEnabled(enabled)
        objectWillChange.send()
    }

    var isReplyContextEnabled: Bool { settingsStore.replyContextEnabled }
    func setReplyContextEnabled(_ enabled: Bool) {
        settingsStore.setReplyContextEnabled(enabled)
        objectWillChange.send()
    }

    var isClipboardContextEnabled: Bool { settingsStore.clipboardContextEnabled }
    func setClipboardContextEnabled(_ enabled: Bool) {
        settingsStore.setClipboardContextEnabled(enabled)
        objectWillChange.send()
    }

    /// Per-app overrides for the Apps pane. `nil` = follow default/blocklist; `true`/`false` = force on/off.
    var perAppOverrides: [String: Bool] { settingsStore.policy.overrides }

    /// The Apps pane picker: what an app without an override does.
    var appDefaultMode: DefaultMode {
        #if DEBUG
        if let forced = debugAppDefaultMode { return forced }
        #endif
        return settingsStore.policy.defaultMode
    }

    func setAppDefaultMode(_ mode: DefaultMode) {
        settingsStore.setDefaultMode(mode)
        objectWillChange.send()
    }

    func appOverride(forBundleID id: String) -> Bool? { settingsStore.policy.overrides[id] }

    func setAppOverride(_ enabled: Bool?, forBundleID id: String) {
        settingsStore.setOverride(enabled, forBundleID: id)
        objectWillChange.send()
    }

    /// Effective on/off for an app (global switch + blocklist + override) — the Apps-pane row caption.
    func isEnabled(forBundleID id: String) -> Bool { settingsStore.policy.isEnabled(forBundleID: id) }

    // MARK: Screen-context OCR (Privacy pane)

    /// The OCR toggle's state. **Never** just the stored preference: OCR is only actually running when
    /// the OS also grants Screen Recording, so the switch reflects the effective state and can't show a
    /// capability the user didn't grant (the `LaunchAtLogin` precedent).
    var isScreenOCREnabled: Bool { settingsStore.screenOCREnabled && Permissions.hasScreenRecording }

    /// True when the user enabled OCR but the OS grant is missing or was revoked — the Privacy pane
    /// shows a repair row with an Open-Settings deep link for this case.
    var screenOCRNeedsPermission: Bool {
#if DEBUG
        if let debugScreenOCRNeedsPermission { return debugScreenOCRNeedsPermission }
#endif
        return settingsStore.screenOCREnabled && !Permissions.hasScreenRecording
    }

    /// True while screen-context OCR is switched on in the settings, whether or not the OS grant is
    /// there yet. The Setup pane shows its Optional section (Screen Recording) only then.
    var screenOCRRequested: Bool {
#if DEBUG
        if let debugScreenOCRRequested { return debugScreenOCRRequested }
#endif
        return settingsStore.screenOCREnabled
    }

    /// Apply the OCR toggle. Turning it **on** prompts for Screen Recording; turning it off is
    /// unconditional and immediate. The pre-permission explainer is presented by the Privacy pane
    /// *before* this is called.
    ///
    /// The stored flag records the user's **intent**; whether OCR actually runs is
    /// `intent && Permissions.hasScreenRecording`, re-read live at every use (`isScreenOCREnabled`, and
    /// the provider's own gate). That split matters because a **first** grant is not observable in this
    /// process: macOS shows the dialog, `CGRequestScreenCaptureAccess()` returns false, and preflight
    /// keeps returning false until the app is relaunched. Persisting that false would silently discard
    /// the user's choice *and* leave `screenOCRNeedsPermission` — the repair row that explains the
    /// relaunch — permanently unreachable. Intent is therefore kept, and the UI shows the honest state:
    /// the toggle reads off until the OS agrees, with the repair row saying why. No capture can happen
    /// on intent alone.
    func setScreenOCREnabled(_ enabled: Bool) {
        guard enabled else {
            settingsStore.setScreenOCREnabled(false)
            objectWillChange.send()
            return
        }
        if !Permissions.hasScreenRecording {
            Permissions.requestScreenRecordingPrompt()
        }
        settingsStore.setScreenOCREnabled(true)
        objectWillChange.send()
    }

    // MARK: Host appearance matching (Privacy pane)

    /// The switch's state. Like screen text, never just the stored preference: the probe only runs
    /// while macOS also grants Screen Recording.
    var isHostAppearanceEnabled: Bool { settingsStore.hostAppearanceMatchingEnabled && Permissions.hasScreenRecording }

    /// True when the user turned the probe on but macOS has not granted Screen Recording (yet).
    var hostAppearanceNeedsPermission: Bool {
        settingsStore.hostAppearanceMatchingEnabled && !Permissions.hasScreenRecording
    }

    /// Turning it on asks for Screen Recording unless it is held. The Privacy pane shows the explainer
    /// first. The stored flag is the user's intent, as for screen text: a first grant shows only after a relaunch.
    func setHostAppearanceMatchingEnabled(_ enabled: Bool) {
        if enabled, !Permissions.hasScreenRecording { Permissions.requestScreenRecordingPrompt() }
        settingsStore.setHostAppearanceMatchingEnabled(enabled)
        hostAppearance.invalidate()
        objectWillChange.send()
    }

    // MARK: Personalization (Privacy pane)

    /// The style-profile toggle. Ships **off** pending the `eval/probe_personalization.py` GO — with it
    /// off, capture stores nothing and the prompt is byte-identical to today's.
    var isPersonalizationEnabled: Bool {
        #if DEBUG
        if let forced = debugPersonalizationEnabled { return forced }
        #endif
        return settingsStore.personalizationEnabled
    }

    #if DEBUG
    /// Snapshot renderer only: shows the personalization-on state without writing the user's defaults.
    var debugPersonalizationEnabled: Bool?
    /// Snapshot renderer only: shows the "Only apps I turn on" Apps pane without writing the user's defaults.
    var debugAppDefaultMode: DefaultMode?
    #endif

    /// Apps added with "Add app..." in Settings. Lives as long as the process, so switching panes keeps them.
    var addedAppSources: [AppListing.Source] = []

    func setPersonalizationEnabled(_ enabled: Bool) {
        settingsStore.setPersonalizationEnabled(enabled)
        // Both edges go through the controller's push, so `learnedProfileIsUnreadable` keeps a single
        // owner. Clearing the flag here instead would make the coordinator a second writer, which is how
        // the two get to disagree.
        if enabled { personalization.preload() } else { personalization.refreshSaveability() }
        if enabled { seedKeptAsWritten() }
        objectWillChange.send()
        refreshLearnedProfileExists()
    }

    /// Whether the learned profile holds anything. The menu bar reads it to decide whether to offer
    /// "Stop learning and delete profile"; a menu cannot await the store, so it is pushed.
    /// Staleness is bounded: while learning is off the profile only changes through a reset, and
    /// while it is on the menu item shows regardless.
    @Published private(set) var learnedProfileExists = false

    /// A file-existence check, not a decrypt: it never touches the Keychain, so it is safe at launch
    /// with learning off, and a leftover profile whose key is lost still counts (deleting is the repair).
    func refreshLearnedProfileExists() {
        learnedProfileExists = personalization.profileFileExists()
    }

    /// Key-free, current check of the profile file for the Privacy delete row.
    func learnedProfileFileExists() -> Bool { personalization.profileFileExists() }

    /// Menu-bar visibility of "Stop learning and delete profile".
    var showsStopLearningMenuItem: Bool {
        StopLearningMenuPolicy.isVisible(
            personalizationEnabled: isPersonalizationEnabled,
            profileFileExists: learnedProfileExists)
    }

    /// The menu's one step: learning off first (so nothing is captured while the delete runs), then the
    /// same `resetLearnedProfile()` the Privacy pane calls. Usage statistics are untouched.
    func stopLearningAndDeleteProfile() async {
        setPersonalizationEnabled(false)
        acLog("[style]: stop learning requested from menu bar")
        await resetLearnedProfile()
    }

    /// True while the encrypted profile exists but cannot be read, so learning is silently RAM-only. The
    /// Privacy pane and the transparency view show a repair row for this; without it the failure is
    /// invisible at exactly the surface built to make the feature transparent.
    ///
    /// **Pushed, not polled.** The store enters this state at preload and leaves it at a commit's retry —
    /// neither of which a view is watching. Refreshing it when a settings pane appears would leave a
    /// stale warning standing after the retry had already fixed it.
    @Published private(set) var learnedProfileIsUnreadable = false

    /// The learning-source denylist, surfaced per row in the Apps pane.
    func isLearningEnabled(forBundleID id: String) -> Bool {
        !settingsStore.learningDisabledBundleIDs.contains(id)
    }

    func setLearningEnabled(_ enabled: Bool, forBundleID id: String) {
        settingsStore.setLearningEnabled(enabled, forBundleID: id)
        objectWillChange.send()
    }

    /// The "what NextTyped has learned from you" view: the user sees the profile through the app, so
    /// the store itself can stay encrypted.
    func learnedProfile() async -> StyleProfile {
        #if DEBUG
        if let debugLearnedProfile { return debugLearnedProfile }
        #endif
        return await personalization.learnedProfile()
    }

    #if DEBUG
    /// Snapshot renderer only: a seeded profile for the learned-profile page, never read from or written
    /// to disk.
    var debugLearnedProfile: StyleProfile?
    #endif

    /// Load the kept-as-written words from the profile into the session's ignore list.
    func seedKeptAsWritten() {
        Task { [personalization] in
            let words = await personalization.keptAsWritten()
            guard !words.isEmpty else { return }
            dispatch(.keptAsWrittenLoaded(words))
        }
    }

    /// Remove one row of the learned list. Returns `false` when the commit failed, and the view then
    /// keeps the row. A removed kept word also leaves this session's ignore list, which would otherwise
    /// keep suppressing its correction until the next launch.
    func removeLearnedItem(_ item: LearnedItem) async -> Bool {
        guard await personalization.remove(item) else { return false }
        if case .keptWord(let word) = item {
            dispatch(.keptWordRemoved(word))
        }
        return true
    }

    // MARK: My details

    /// The user's own details, as stored. The reducer offers a value after a cue with no prediction.
    @Published private(set) var myDetails = MyDetails()
    /// True while a stored details file exists that could not be opened. Saving is refused then, so
    /// fields the user did not retype are not lost; the delete row is the repair.
    @Published private(set) var myDetailsUnreadable = false

    /// Read the stored details at launch and hand them to the session.
    func loadMyDetails() {
        Task {
            let (details, unreadable) = await personalization.myDetails()
            myDetails = details
            myDetailsUnreadable = unreadable
            dispatch(.setMyDetails(details))
        }
    }

    func saveMyDetails(_ details: MyDetails) async -> MyDetailsSaveResult {
        let result = await personalization.saveMyDetails(details)
        switch result {
        case .saved:
            myDetails = details
            myDetailsUnreadable = false
            dispatch(.setMyDetails(details))
        case .unreadable:
            myDetailsUnreadable = true
        case .notSaved:
            break
        }
        return result
    }

    /// The Privacy delete row also clears the details, so a stored details file counts as something
    /// to delete. The menu item keeps asking about the profile alone.
    func storedDetailsFileExists() -> Bool { personalization.myDetailsFileExists() }

    /// One-click reset: in-memory buffer, resident profile, the encrypted file AND the Keychain key.
    /// The details are sealed with that key, so they are deleted with it.
    func resetLearnedProfile() async {
        await personalization.reset()
        myDetails = MyDetails()
        myDetailsUnreadable = false
        dispatch(.setMyDetails(MyDetails()))
        // The ignore list is part of the profile: empty it in the session too.
        dispatch(.keptAsWrittenCleared)
        refreshLearnedProfileExists()
        objectWillChange.send()
    }

    // MARK: Usage statistics (Statistics pane)

    /// The counters behind the Statistics pane — this store's whole transparency surface.
    func usageStatistics() async -> UsageStatistics {
#if DEBUG
        if let debugUsageStatistics { return debugUsageStatistics }
#endif
        return await statistics.statistics()
    }

#if DEBUG
    /// Snapshot fixture `statistics-filled` (`SettingsSnapshotFixture`): a fixed value returned instead of
    /// the store's. DEBUG only; the store itself is never written.
    var debugUsageStatistics: UsageStatistics?

    /// Snapshot fixtures `ocr-waiting` and `profile-unreadable`: force the two Privacy-pane notices.
    /// DEBUG only; neither touches the settings store or the personalization store.
    var debugScreenOCRNeedsPermission: Bool? {
        didSet { objectWillChange.send() }
    }

    /// Snapshot fixture `ocr-on`: the OCR switch is on, so the Setup pane shows its Optional section.
    var debugScreenOCRRequested: Bool? {
        didSet { objectWillChange.send() }
    }

    func debugSetLearnedProfileUnreadable(_ unreadable: Bool) {
        learnedProfileIsUnreadable = unreadable
    }

    /// Snapshot page `privacy-my-details`: the section with filled fields, or with the unreadable notice.
    /// Only the published copy changes; nothing is written to disk or sent to the session.
    func debugSetMyDetails(_ details: MyDetails, unreadable: Bool) {
        myDetails = details
        myDetailsUnreadable = unreadable
    }
#endif

    /// One-click reset: the pending batch, the resident counters and the file.
    func resetUsageStatistics() async {
        await statistics.reset()
        objectWillChange.send()
    }

    // Core seams ← app implementations.
    private let settingsStore = AppSettingsStore()

    /// The personalization profile: own-inserted capture + the frozen front-most segment. The encrypted
    /// store is a separate actor so its scan/decrypt work stays off the main actor.
    private lazy var personalization = PersonalizationController(
        store: StyleProfileStore(),
        settings: { [settingsStore] in settingsStore.personalizationSettings })

    /// Local usage statistics: accepted words per day and per app plus a measured typing rate,
    /// collected against the same fail-closed eligibility proof personalization uses. Counts and
    /// bundle IDs only — never text.
    private lazy var statistics = UsageStatisticsController(store: UsageStatisticsStore())

    /// Screen-context OCR — off by default; reads its settings live from the same store, so the
    /// Privacy toggle and the Apps pane take effect on the next pass with no extra wiring.
    private lazy var ocrProvider = ScreenOCRContextProvider(
        settings: { [settingsStore] in settingsStore.screenOCRSettings })

    /// The composed provider: AX assembles the context, OCR adds `ocrContext` on top. With OCR off
    /// this is a pass-through, so the default build behaves exactly as before.
    private lazy var contextProvider: ContextProvider = CompositeContextProvider(
        ax: AXContextProvider(reportCoverage: { [weak self] surface, observation in
            Task { @MainActor in self?.observeCoverage(observation, on: surface) }
        }), ocr: ocrProvider)

    /// The context assembler: the predict path's one question about the surface. It owns the
    /// composition the App used to perform inline — the per-app rejection alongside the provider's
    /// secure-field/chrome rejections, the fail-closed eligibility proof, and the personalization
    /// segment resolved *before* the context is handed on.
    ///
    /// `verdict` is a closure on purpose: the policy is re-read from `UserDefaults` on **every** call,
    /// which is what makes an Apps-pane switch take effect on the next prediction with no relaunch.
    private lazy var contextAssembler: ContextAssembling = ContextAssembler(
        provider: contextProvider,
        verdict: { [weak self, settingsStore] surface in
            // The assembler awaits this closure off the main actor; `lastSite` is @Published, so hop.
            let kept = self?.siteMemory.note(surface)
            Task { @MainActor [weak self] in self?.publishSite(kept) }
            return settingsStore.policy.verdict(for: surface)
        },
        log: { line in
            // DEBUG-only like every other `[gate]:` consumer: a Release build must not write the bundle ID
            // and timing of a disabled app (password managers) to the unified log. DEBUG: `acLog` feeds the
            // diagnostics tally. Release counts the token and logs nothing.
            #if DEBUG
            acLog("%@", line)
            #else
            DiagnosticsTallyHub.shared.record(line: line)
            #endif
        },
        personalization: EligibilityProofFanout(
            personalization: personalization, statistics: statistics,
            onSurface: { [weak self] id in self?.applyEffectiveLength(forApp: id) }),
        languagePolicy: { [settingsStore] in settingsStore.languagePolicy },
        languageIdentifier: NaturalLanguageIdentifier(),
        writingLanguages: { [settingsStore] in settingsStore.writingLanguages },
        appLanguagePins: { [settingsStore] in settingsStore.appLanguagePins },
        readsLanguage: { [settingsStore] in settingsStore.confusableFixEnabled },
        clipboard: ClipboardContextSource.livePort())
    /// The engine. Real MLX unless the harness asked for the scripted fake — the choice is
    /// launch-time and env-driven, never a user setting.
    private let predictionEngine: PredictionEngine
    /// Typed handle on the fake when it is in use, so the harness channel can script/reset it.
    private let fakeEngine: FakePredictionEngine?

    init() {
        if HarnessEnvironment.engine == .fake {
            let fake = FakePredictionEngine()
            fakeEngine = fake
            predictionEngine = fake
        } else {
            fakeEngine = nil
            predictionEngine = MLXPredictionEngine()
        }
        // A census verdict raises or clears the tap-leak notice.
        eventTap.census.onVerdict = { [weak self] verdict in self?.applyTapCensus(verdict) }
        // Secure Input held by another app blinds the tap.
        secureInput.onTransition = { [weak self] transition in self?.applySecureInput(transition) }
        secureInput.start()
    }

    /// The menu notice for another app that interferes with our tap. The board picks by priority.
    @Published private(set) var hostNotice: HostNotice?
    private var hostNoticeBoard = HostNoticeBoard()

    private let secureInput = SecureInputMonitor()

    private func applySecureInput(_ transition: SecureInputTransition) {
        switch transition {
        case .enteredBlocked(let holder):
            acLog("[gate]: secure-input holder=%@", holder?.bundleID ?? "unknown")
            hostNoticeBoard.raise(.secureInputBlocked(holderName: holder?.name))
            dispatch(.eventTapBlinded)
        case .leftBlocked:
            acLog("[secure-input]: cleared")
            hostNoticeBoard.clear(.secureInputBlocked)
        case .enteredExpectedSecureField:
            acLog("[secure-input]: expected-secure-field")
        }
        publishHostNotice()
    }

    /// Setup hints for verified hosts (`HostHintPolicy`). The policy starts from the stored dismissals.
    private lazy var hostHints = HostHintPolicy(dismissedBundleIDs: settingsStore.dismissedHintBundleIDs)

    private func observeCoverage(_ observation: CoverageObservation, on surface: SurfaceIdentity) {
        switch hostHints.observe(observation, on: surface) {
        case .show(let hint):
            acLog("[hint]: shown host=%@", hint.id)
            hostNoticeBoard.raise(.setupHint(hint))
        case .clear:
            hostNoticeBoard.clear(.setupHint)
        case nil:
            return
        }
        publishHostNotice()
    }

    /// "Don't show again for this app" in the menu.
    func dismissSetupHint(_ hint: HostHint) {
        hostHints.dismiss(hint)
        settingsStore.setDismissedHintBundleIDs(hostHints.dismissedBundleIDs)
        acLog("[hint]: dismissed host=%@", hint.id)
        hostNoticeBoard.clear(.setupHint)
        publishHostNotice()
    }

    private func publishHostNotice() {
        hostNotice = hostNoticeBoard.current
        menuBarStateChanged()
    }

    private func applyTapCensus(_ verdict: EventTapLeakVerdict) {
        switch verdict {
        case .healthy:
            hostNoticeBoard.clear(.eventTapLeak)
        case .leakSuspected(let pid, _):
            let name = NSRunningApplication(processIdentifier: pid)?.localizedName
            hostNoticeBoard.raise(.eventTapLeak(ownerName: name))
        }
        publishHostNotice()
    }
    /// `[spell]:` and `[gate]:` lines name the typed word, so they exist in DEBUG builds only (a
    /// Release build writes no typed text to the unified log). The "Suggest spelling fixes"
    /// switch gates the whole checker, read per predict.
    private let spellChecker: SpellChecker = MechanicalFixSpellChecker(
        base: GatedSpellChecker(
        base: LanguageAwareSpellChecker(
            words: VariantAwareWordSpelling(
                base: SystemWordSpelling(),
                installed: NSSpellChecker.shared.availableLanguages,
                preferred: Locale.preferredLanguages,
                spellingVariant: { AppSettingsStore().spellingVariant }),
            identifier: NaturalLanguageIdentifier(),
            typoGateEnabled: { UserDefaults.standard.bool(forKey: "typoSuspectGateEnabled") },
            writingLanguages: { AppSettingsStore().writingLanguages },
            appLanguagePins: { AppSettingsStore().appLanguagePins },
            log: AppCoordinator.spellLog),
        isEnabled: { AppSettingsStore().spellingFixesEnabled },
        // On when absent: a word the user already wrote earlier keeps no spelling strike.
        vetoEnabled: { UserDefaults.standard.object(forKey: "spellVetoEnabled") as? Bool ?? true },
        log: { acLog("%@", $0) }),
        // The rules are deterministic text patterns and a spelling correction on the same word wins;
        // each rule has its own switch, independent of "Suggest spelling fixes".
        checker: MechanicalFixChecker(
            isEnabled: { AppSettingsStore().isMechanicalFixEnabled($0) },
            // The capital rules read the paragraph's language the way the spell fix does.
            language: { text, app in
                SpellLanguageDetector(identifier: NaturalLanguageIdentifier(),
                                      writingLanguages: { AppSettingsStore().writingLanguages },
                                      appLanguagePins: { AppSettingsStore().appLanguagePins })
                    .verdict(for: text, app: app)
            },
            log: { acLog("%@", $0) }))
    #if DEBUG
    private static let spellLog: @Sendable (String) -> Void = { acLog("%@", $0) }
    #else
    private static let spellLog: @Sendable (String) -> Void = { DiagnosticsTallyHub.shared.record(line: $0) }
    #endif
    private let caretLocator = CaretLocator()
    private let inserter = KeyEventSynthesizer()
    private let overlay = OverlayWindowController()
    private let eventTap = EventTapController()
    private let axFocusObserver = AXFocusObserver()

    /// The single consumer of `PredictionEngine.loadEvents()`.
    private var modelEventsTask: Task<Void, Never>?

    /// "Unload model now" in the menu: the residency policy decides, and a second press does nothing.
    func unloadModelNow() { residencyController.unloadNow() }

    /// The idle RAM-reclaim ladder: a pure-Core `ModelResidencyPolicy` driven by this App
    /// effect-interpreter. `lazy` so it can share the one `predictionEngine` instance. AppCoordinator
    /// feeds it the two events it is the natural source of — `predictionActivity` (after a real predict)
    /// and `contextSwitch` (on a focus change); the controller owns the rest (tick, NSWorkspace
    /// away-signals, screen-lock, memory-pressure).
    private lazy var residencyController = ModelResidencyController(engine: predictionEngine)

    /// The pure-Core suggestion-decision reducer. Holds what used to be the App's `acceptance` /
    /// `lifecycle` / `postInsertRenderPending` / `lastContext`/`lastSuggestion` /
    /// `screenshotArmed` fields, plus the inlined policy around them — all now unit-tested.
    private var session = SuggestionSession(
        tabGrace: TabGrace.isEnabled(milliseconds: AppCoordinator.tabGraceMs),
        rapidTabSwallow: RapidTabSwallow.isEnabled(milliseconds: AppCoordinator.rapidTabSwallowMs))

    /// The Tab grace window: how long a fresh ghost is on screen before `Tab` is ours. A `defaults`
    /// key read once at launch, the `snapshotReuseEnabled` shape:
    ///
    ///     defaults write com.robinklotz.NextTyped tabGraceMs -int 300
    ///     defaults delete com.robinklotz.NextTyped tabGraceMs   # back to shipping (150)
    ///
    /// 0 turns it off, and the reducer is then built without the grace, so no clock runs at all.
    nonisolated private static let tabGraceMs = TabGrace.milliseconds(
        stored: UserDefaults.standard.object(forKey: "tabGraceMs") as? Int)

    /// How long after a `Tab` that took the last word of a ghost one more `Tab` is swallowed. A
    /// `defaults` key read once at launch, the `tabGraceMs` shape:
    ///
    ///     defaults write com.robinklotz.NextTyped rapidTabSwallowMs -int 500
    ///     defaults delete com.robinklotz.NextTyped rapidTabSwallowMs   # back to shipping (300)
    ///
    /// 0 turns it off, and the reducer is then built without it, so no clock runs at all.
    nonisolated private static let rapidTabSwallowMs = RapidTabSwallow.milliseconds(
        stored: UserDefaults.standard.object(forKey: "rapidTabSwallowMs") as? Int)

    /// The clock for the newest rapid-Tab window (`.scheduleRapidTabWindow` → `.rapidTabWindowExpired`).
    private var rapidTabTask: Task<Void, Never>?
    /// The clock of the newest `Tab` accept's landing check (`.scheduleLandingTimeout`).
    private var landingTimeoutTask: Task<Void, Never>?
    /// How long a `Tab` accept waits for a host echo before the landing is read anyway.
    private static let landingTimeoutMs = 400
    /// A failed landing read is repeated once after this wait: web and Electron hosts report their text
    /// a little after the insert, and a stale read would give the key back although the word landed.
    private static let landingRereadMs = 200

    /// The grace clock for the newest unsettled ghost (`.scheduleSettle` → `.ghostSettled`). Like the
    /// screenshot disarm, the settled *state* is the reducer's; this is only the timer.
    private var settleTask: Task<Void, Never>?
    /// Which generation owns `settleTask`. Paints finish out of order (a correction awaits twice, a
    /// continuation once), so an older `.scheduleSettle` can arrive after a newer one.
    private var settleSlot = SettleClockSlot()

    // MARK: Harness observability — DEBUG-only; no-ops in release.
    #if DEBUG
    /// The monotonic session-event counter: bumped on every reducer entry (`dispatch` / `interceptKey`),
    /// stamped on the `[present]`/`[hide]` log lines and returned in every snapshot, so a log line and a
    /// channel reply can be joined on it.
    private var seq = 0
    private var harnessServer: HarnessServer?
    private var predictCount = 0
    private var lastPredict: (seq: Int, text: String, ms: Double, trigger: String)?
    private var lastSurface: (bundleID: String, charsBefore: Int)?
    /// The caret geometry the LAST paint was computed from. Coarse frame truth (never pixel alignment):
    /// it is what lets a scenario tell a caret-anchored bubble from a line-start-anchored one on the
    /// Electron marker path.
    private var lastCaret: CaretInfo?
    #endif
    /// The caret the ghost now on screen was painted at; nil while nothing shows. A repaint that changes
    /// no input to the caret (the completion-length flip) reuses it instead of re-reading the focused
    /// element.
    private var shownCaret: CaretInfo?

    /// Re-issued by `.schedulePredict` (which cancels the previous), reused for the viewport
    /// reposition.
    private var inFlight: Task<Void, Never>?

    /// The 12 s screenshot-disarm timer (`.scheduleScreenshotDisarm` → `.screenshotDisarmExpired`).
    /// Arm/disarm *state* lives in the reducer; this is just the clock.
    private var disarmTask: Task<Void, Never>?
    /// The Esc field-pause timer. The pause itself is the reducer's state; this is the clock.
    private var fieldPauseTask: Task<Void, Never>?

    // Pinch-zoom is an NSEvent gesture a `CGEventTap` can't observe (no `CGEventType` for magnify);
    // these monitors funnel it — and the tap's scroll — into `handleViewportChange` so a visible
    // suggestion follows the host text instead of freezing at its pre-zoom position/size.
    private var viewportMonitors: [Any] = []

    /// Samples the host's pixels for the ghost's colour and size when the opt-in switch is on.
    private lazy var hostAppearance = HostAppearanceController(
        isEnabled: { [settingsStore] in settingsStore.hostAppearanceMatchingEnabled })

    // Gesture monitors are best-effort and miss some zooms (OS-dependent — confirmed: esp. zoom-OUT),
    // leaving a stale overlay. While a suggestion is visible, this light poll re-reads ONLY the caret rect
    // (a cheap probe) and triggers a full re-paint of `session.currentPresentation` on a geometry change
    // DURING IDLE — a reliable catch-all for zoom/scroll/window-move the events miss. Gated OFF while typing
    // flows. Stops when nothing shown.
    private var geometryPoll: Task<Void, Never>?
    private var lastProbeRect: CGRect?
    #if DEBUG
    // Churn tooling: renders-vs-ticks over the current poll window, logged periodically so the poll's
    // redundancy is measurable rather than inferred. DEBUG-only; reset when the poll (re)starts.
    private var pollTickCount = 0
    private var pollRenderCount = 0
    #endif

    // Typing-active gate for the geometry poll: a keystroke within `typingQuietWindow` means the typing
    // path owns re-rendering, so the idle poll stays quiet. `lastProbeRect` still tracks the caret every
    // tick, so the first idle tick after typing stops has a fresh baseline (no spurious fire).
    private let pollClock = ContinuousClock()
    private var lastTypingAt: ContinuousClock.Instant?
    private let typingQuietWindow: Duration = .milliseconds(300)

    // MARK: Lifecycle

    func start() async {
        // Offer to move the app to Applications before anything asks for Accessibility. When the moved
        // copy is launching, this instance is quitting and must not start the loop.
        if MoveToApplications.runAtLaunch() { return }
        refreshMenuBarAttention()
        refreshLearnedProfileExists()
        // The style store reports whether it can actually save; the Privacy pane and the transparency
        // view read it off this published flag.
        personalization.onProfileSaveabilityChanged = { [weak self] unreadable in
            self?.learnedProfileIsUnreadable = unreadable
        }

        #if DEBUG
        acLog("[session]: tabGraceMs=%d", Self.tabGraceMs)
        acLog("[session]: rapidTabSwallowMs=%d", Self.rapidTabSwallowMs)
        #endif
        // Seed the reducer with every persisted setting. The user's details are still empty here;
        // `loadMyDetails` sends them once the vault has been read.
        //
        // The engine gets the mid-text (FIM) setting from the SAME snapshot: the reducer decides
        // whether a mid-text caret may show a bridge, the engine decides which model answers the
        // predict (`FIMSite.route`), and a disagreement between the two would let a mid-text caret
        // predict *forward*, a bridge-shaped ghost that ignores the suffix. `await`ed before anything
        // can type, so no predict can observe the two out of step.
        let launchSettings = currentReducerSettings()
        dispatch(.applySettings(launchSettings))
        eventTap.bindings = settingsStore.interceptBindings
        loadMyDetails()
        if isPersonalizationEnabled { seedKeptAsWritten() }
        await predictionEngine.setFIMEnabled(launchSettings.fimEnabled)
        startBatteryObservation()
        recomputeAskOnlyMode()
        // The launch value, once: a flip that happened inside `startBatteryObservation` is already
        // queued in `decodeCapTask`, and this runs after it.
        await decodeCapTask?.value
        await predictionEngine.setDecodeWordCap(lastBatteryPosture.decodeWordCap)
        // Warm the MLX model in the background (first run downloads it). Non-blocking: until it is
        // loaded, predict() returns an empty suggestion, so early keystrokes simply show nothing.
        // The result drives the menu-bar status (Loading model… → Model ready / failed).
        //
        // One task consumes the engine's ordered event stream and is the only writer of the state, so
        // launch, Retry, an unload and a reload inside a predict all show up the same way.
        let events = await predictionEngine.loadEvents()
        modelEventsTask = Task { [weak self] in
            for await event in events {
                guard let self else { return }
                self.modelLoadState = ModelLoadStatus.apply(event, to: self.modelLoadState)
                // The Model page's disk message: set by the refusal, cleared when a load starts again.
                if case .diskTooSmall(let verdict) = event {
                    self.modelDiskShortfall = verdict
                } else if event == .loadingStarted {
                    self.modelDiskShortfall = nil
                }
                if event == .ready {
                    self.residencyController.modelLoaded()
                    await self.publishLoadedModelFolder()
                }
            }
        }
        Task { await predictionEngine.preload() }
        migrateRetiredRedrawShortcut()
        // Global pause/resume hotkey. Toggles the SAME `isPaused` the menu item does, so pause flows
        // through the one SuggestionSession pause event — no new pause semantics. Ships unassigned; the
        // user records a shortcut in Settings → General. Independent of Accessibility (KeyboardShortcuts
        // installs its own global monitor), so registered unconditionally.
        KeyboardShortcuts.onKeyUp(for: .togglePause) { [weak self] in
            self?.handlePauseHotkey()
        }
        // Force-activate asks for a suggestion where our own cold-start gates declined to offer one;
        // the quiet hotkey silences the current app for the default step (or resumes it). Neither can
        // reach past a setting the user made: force overrides only our gates, and the quiet may only
        // suppress.
        KeyboardShortcuts.onKeyUp(for: .forceActivate) { [weak self] in
            self?.handleForceActivateHotkey()
        }
        KeyboardShortcuts.onKeyUp(for: .temporaryQuiet) { [weak self] in
            self?.toggleTemporaryQuietFromHotkey()
        }
        // Seed the frontmost app the two above act on: the workspace notification only fires on a
        // *change*, so without this the first press before any app switch would have no target.
        if let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier,
           front != Bundle.main.bundleIdentifier {
            lastFrontmostBundleID = front
        }
        // Start the idle RAM-reclaim ladder: sets the MLX cache cap + installs the away-signal /
        // memory-pressure / tick sources. Independent of Accessibility, so it runs unconditionally here.
        //
        // Screen-context OCR rides the SAME system signals rather than installing a second set of
        // observers: hard off on lock/display-sleep/system-sleep — where it also drops its cache — and the
        // frontmost feed drives the v1 app-level recency used by the ambient ranking. Installed before
        // `start()` so no signal is missed.
        residencyController.onPowerStateChange = { [weak self] state in
            guard let self else { return }
            state == .off ? self.ocrProvider.setPowerState(.off) : self.ocrProvider.resumeAfterPowerOff()
        }
        residencyController.onModelStateChange = { [weak self] state in
            self?.residencyState = state
        }
        DiagnosticsExporter.usageShares = { [weak self] in self?.statistics.cachedShares ?? (nil, nil) }
        DiagnosticsExporter.modelState = { [weak self] in
            (self?.modelLoadState ?? .loading, self?.residencyState ?? .loaded)
        }
        residencyController.onFrontmostAppChange = { [weak self] bundleID in
            self?.ocrProvider.noteFrontmostApp(bundleID)
            // …and the app a temporary quiet / a force-activate press applies to. Our own activation
            // (opening the menu or Settings) is ignored, which is exactly what makes this usable from a
            // menu item: by the time the user clicks one, we are the frontmost app.
            if let bundleID, bundleID != Bundle.main.bundleIdentifier {
                self?.lastFrontmostBundleID = bundleID
                self?.clearSurfaceVerdict(forSwitchTo: bundleID)
            }
        }
        residencyController.start()
        // Decrypt + parse the style profile now (no-op while the toggle is off) so the first context
        // switch doesn't pay it on the predict path. It stays resident from here — deliberately NOT on the
        // residency ladder (and residency is what makes selection reload-free).
        personalization.preload()
        // …and the counters behind the Statistics pane, so the first flush pays no decode.
        statistics.onTodayWordsChange = { [weak self] words in self?.todayWordsChanged(words) }
        statistics.preload()
        NotificationCenter.default.addObserver(
            forName: .NSCalendarDayChanged, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.statistics.dayChanged() }
        }
        // Guide the user through Accessibility: a window with live status + a Request button.
        // (Suppressed under the harness — a run must never pop a window in front of the fixture.)
        if !HarnessEnvironment.suppressOnboarding { PermissionsOnboarding.presentIfNeeded(coordinator: self) }
        startHarnessServerIfRequested()
        // Start the loop. The tap needs Accessibility; until granted this is a no-op until
        // `retryStartIfNeeded()` runs once the user grants it.
        await startTapIfPossible()
        // One-time nudge to disable macOS's own inline prediction. Gated on Accessibility so it doesn't
        // stack over the permission-onboarding window above, and only fires once NextTyped is actually
        // producing ghosts — the only time the double-ghost it warns about is real. On a first launch
        // where the user grants Accessibility mid-session, the nudge defers to the next launch (still
        // "on launch", just the first usable one). One-time + soft-read in the nudge.
        if Permissions.hasAccessibility, !HarnessEnvironment.suppressOnboarding {
            InlinePredictionNudge.presentIfNeeded()
        }
    }

    /// Called when the app is re-activated (e.g. returning from System Settings after granting
    /// Accessibility): bring the loop up if it isn't already running.
    func retryStartIfNeeded() async {
        refreshMenuBarAttention()
        await startTapIfPossible()
    }

    /// Toggle launch-at-login, routed through the menu/Settings toggle. Applies the change, then re-reads
    /// the **authoritative** `SMAppService` status so a denial (the user turned the app off in System
    /// Settings → Login Items) leaves the toggle reflecting reality, not the click.
    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            try LaunchAtLogin.setEnabled(enabled)
        } catch {
            acLog("[login]: set launch-at-login=%d failed: %@", enabled ? 1 : 0, String(describing: error))
        }
        launchAtLogin = LaunchAtLogin.isEnabled
    }

    /// Reads the folder the engine loaded its weights from, once a load has succeeded.
    private func publishLoadedModelFolder() async {
        #if DEBUG
        // Test seam for the storage scenarios: a fake engine loads no folder, so a default names one.
        if let folder = UserDefaults.standard.string(forKey: "debugModelFolder"), !folder.isEmpty {
            // Stand-in weights, only under /tmp/, so a scenario never points at a real folder.
            if folder.hasPrefix("/tmp/"), !FileManager.default.fileExists(atPath: folder) {
                try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
                FileManager.default.createFile(
                    atPath: folder + "/weights.bin", contents: Data(count: 1_048_576))
            }
            modelFolder = URL(fileURLWithPath: folder, isDirectory: true)
            return
        }
        #endif
        guard modelLoadState == .ready,
              let engine = predictionEngine as? MLXPredictionEngine else { return }
        modelFolder = await engine.loadedModelDirectory
    }

    /// The model's files as Settings → General shows them: size, location and whether deleting is offered.
    func modelStorageSummary() -> ModelStorageSummary {
        ModelDiskReader.storageSummary(loadedFolder: modelFolder)
    }

    /// Delete the model the app downloaded itself. Refuses anything the summary does not call deletable,
    /// so a folder the user put in `~/Models` is never touched. The engine unloads first, then the
    /// folder goes, then the state reads "Model deleted" (Setup shows it as not set up).
    func deleteDownloadedModel() {
        let summary = modelStorageSummary()
        guard summary.isDeletable, let path = summary.path else {
            acLog("[settings]: model delete refused location=%@", String(describing: summary.location))
            return
        }
        Task {
            await predictionEngine.unloadAfterModelDeletion()
            residencyController.unloadNow()
            do {
                try FileManager.default.removeItem(atPath: path)
            } catch {
                acLog("[settings]: model delete failed: %@", String(describing: error))
                return
            }
            acLog("[settings]: model deleted bytes=%lld", summary.sizeBytes ?? -1)
            modelFolder = nil
            modelLoadState = ModelLoadStatus.apply(.removed, to: modelLoadState)
        }
    }

    /// Retry a failed model load: the menu-bar Retry button after a download failed (no
    /// network / low disk). Resets to `.loading` and re-runs the load.
    func retryModelLoad() {
        guard modelLoadState == .failed else { return }
        Task { await predictionEngine.retryLoad() }
    }

    /// Feeds `ModelResidencyPolicy.focusChanged`: editable = the eligibility floor AND the enablement
    /// verdict, the same two questions the predict path asks. The AX probe runs off the main actor (it has
    /// its own short messaging timeouts), so a hung host app cannot block the main thread; the verdict is
    /// read fresh on the main actor, so an Apps-pane switch applies on the next focus. A skip logs
    /// `[gate]: prewarm-skip`.
    private func residencyFocusChanged() {
        focusProbeGeneration += 1
        let generation = focusProbeGeneration
        // Our own window answers AX in-process, on the calling thread, and its SwiftUI views need the
        // main thread, so it is probed here (see `AXContextProvider.currentContext()`).
        if AXContextProvider.ownProcessIsFrontmost() {
            finishResidencyFocusChanged(probe: AXContextProvider.eligibilityFloor(), generation: generation)
            return
        }
        Task.detached(priority: .utility) { [weak self] in
            let probe = AXContextProvider.eligibilityFloor()
            await self?.finishResidencyFocusChanged(probe: probe, generation: generation)
        }
    }

    /// Counts focus probes so a slow probe for an earlier focus cannot overwrite a newer answer.
    private var focusProbeGeneration = 0

    private func finishResidencyFocusChanged(probe: (rejection: ContextRejection?, bundleID: String?), generation: Int) {
        guard generation == focusProbeGeneration else { return }
        // A deleted model must not download again at the next focus. Typing still brings it back.
        if modelLoadState == .missing {
            acLog("[gate]: prewarm-skip reason=model-deleted")
            return
        }
        let rejection = FocusEditability.rejection(
            floor: probe.rejection, bundleID: probe.bundleID,
            verdict: { settingsStore.policy.verdict(for: $0) })
        #if DEBUG
        if let rejection { acLog("[gate]: prewarm-skip reason=%@", rejection.rawValue) }
        #endif
        residencyController.focusChanged(editable: rejection == nil, app: probe.bundleID)
    }

    private func startTapIfPossible() async {
        guard Permissions.hasAccessibility else { return }
        // `EventTapController.start` no-ops if the tap is already running.
        await eventTap.start { [weak self] event in
            self?.handleTap(event) ?? .passThrough
        }
        // Authoritative caret-moved / focus-changed trigger (start is idempotent).
        axFocusObserver.onCaretMoved = { [weak self] in self?.dispatch(.hostEcho) }
        axFocusObserver.onFocusChanged = { [weak self] in
            self?.dispatch(.focusChanged)
            self?.hostAppearance.invalidate()
            // A focus change is a context boundary: drop the KV-cache + flush.
            self?.residencyController.contextSwitch()
            self?.residencyFocusChanged()
            // …and the ONE cadence at which personalization commits what was typed in the field we just
            // left and re-selects the injected exemplars. Riding the same signal is what makes the
            // re-selection free: the cache is being invalidated anyway.
            self?.personalization.contextSwitch()
            // Same boundary for the usage counters: commit what was written in the field we just left,
            // or discard it if that field never proved eligible.
            self?.statistics.contextSwitch()
        }
        axFocusObserver.start()
        installViewportMonitors()
    }

    func stop() {
        #if DEBUG
        harnessServer?.stop()
        #endif
        eventTap.stop()
        // Best-effort write-through of the usage counters. Nothing async is
        // guaranteed to run out of `applicationWillTerminate`, so the store's short debounce — not this
        // call — is what bounds what a quit costs.
        statistics.shutdown()
        axFocusObserver.stop()
        residencyController.stop()
        inFlight?.cancel()
        repositionTask?.cancel()
        disarmTask?.cancel()
        for timer in quietTimers.values { timer.cancel() }
        quietTimers.removeAll()
        stopGeometryPoll()
        for monitor in viewportMonitors { NSEvent.removeMonitor(monitor) }
        viewportMonitors.removeAll()
    }

    // MARK: The synchronous tap callback (runs on the main run-loop thread)

    /// Translate a classified `TapEvent` into the reducer's interface and return its synchronous verdict
    /// to macOS. Tab/Esc go through `interceptKey` (their `TapDecision` depends on whether something is
    /// showing); everything else is a `handle` event that passes through. The reducer owns the pause /
    /// screenshot-arm / regenerate decisions, so this method has no policy of its own.
    private func handleTap(_ event: TapEvent) -> TapDecision {
        switch event {
        case .command(let key):
            // `Tab` / `⌥Tab`: the reducer decides suppress-vs-passThrough, and only ever suppresses
            // while a ghost is visible.
            bumpSeq()
            // What is on screen decides whether the write this returns is an *accepted completion* or an
            // applied correction — they produce the same effect shapes, and only a continuation counts.
            // Read before the intercept, because the intercept consumes it.
            let showing = session.currentPresentation
            let (decision, effects) = session.interceptKey(key)
            logIntercept(String(describing: key), decision, effects)
            let acceptedWords = AcceptedWordCount.inEffects(effects, showing: showing)
            statistics.noteAccepted(
                words: acceptedWords,
                characters: AcceptedWordCount.charactersInEffects(effects, showing: showing),
                text: AcceptedWordCount.textInEffects(effects, showing: showing))
            if acceptedWords > 0 { tabPractice.noteAccepted(key) }
            interpret(effects)
            return decision

        case .dismiss:
            // Esc: hard clear + mute proactive regen, but still reach the host — except during an armed
            // ⌘⇧3/4/5 window, where the reducer keeps the ghost.
            bumpSeq()
            let (decision, effects) = session.interceptKey(.escape, now: monotonicSeconds)
            logIntercept("escape", decision, effects)
            interpret(effects)
            return decision

        case .character(let typed):
            lastTypingAt = pollClock.now   // keep the idle geometry poll quiet while typing
            // Own-inserted capture: typed characters are the primary style-forming source. Buffered
            // here, committed only against the eligibility proof from the predict path.
            personalization.noteTyped(typed)
            // Keystrokes for the measured typing rate. Buffered like the capture above and committed
            // against the same eligibility proof, so menus and password fields never enter the figure.
            statistics.noteTyped()
            dispatch(.typed(typed))
            return .passThrough

        case .caretMove(let deletion, let lineBreak):
            // A delete shrinks the host text — so shrink the capture buffer with it, or the profile would
            // learn characters the user removed. A Return types no character but DOES break the line, and
            // without recording it two lines would be learned as one concatenated run.
            if let deletion { personalization.noteDeletion(deletion) }
            if lineBreak { personalization.noteTyped("\n") }
            dispatch(.caretMove)
            return .passThrough

        case .pointer:
            dispatch(.pointer)
            return .passThrough

        case .viewportChange:
            // A re-paint of `currentPresentation` at fresh pixels — geometry, never a re-decide — so it
            // stays App-side and doesn't enter the reducer.
            handleViewportChange()
            return .passThrough

        case .screenshotShortcut:
            dispatch(.screenshotShortcut)
            return .passThrough

        case .ignore:
            return .passThrough
        }
    }

    // MARK: Event dispatch + effect interpretation (the reducer boundary)

    /// The `interceptKey` counterpart of `dispatch`'s event log: the synchronous Tab/→/Esc verdicts were
    /// previously invisible in the DEBUG log. Logs even with no effects — for intercepts the *decision*
    /// (and the armed-Esc no-op) is the interesting part; fires only on intercept-candidate keys, not
    /// per keystroke.
    private func logIntercept(_ key: String, _ decision: TapDecision, _ effects: [Effect]) {
        #if DEBUG
        acLog("[session]: intercept(%@) → %@%@", key, String(describing: decision),
              effects.isEmpty ? "" : ", " + describe(effects))
        #endif
    }

    /// Hand an `Event` to the reducer and interpret the resulting effects. The single place AX/timer
    /// callbacks re-enter the loop.
    private func dispatch(_ event: Event, caret: CaretInfo? = nil) {
        bumpSeq()
        let effects = session.handle(event)
        #if DEBUG
        // Settings flips log even when they produce nothing: pause/resume is a user-visible feature
        // whose no-op arms are exactly the interesting ones, and a silent `[]` is why the missing
        // resume-regeneration had to be found by a human rather than read out of a run log. Input
        // events stay effect-gated — they fire per keystroke.
        if !effects.isEmpty || Self.alwaysLogged(event) {
            acLog("[session]: %@ → %@", describe(event), effects.isEmpty ? "no effects" : describe(effects))
        }
        #endif
        interpret(effects, caret: caret)
    }

    #if DEBUG
    /// The trigger as it appears in the `[skeleton]` line. `caretMove` is kept verbatim for the
    /// ordinary navigation case — scenarios and run bundles grep it — while the accept refill names
    /// itself, because "which kind of caret move was this" is exactly what `WordCompletionGate`
    /// decides on.
    private static func describe(_ trigger: SuggestionTrigger) -> String {
        switch trigger {
        case .typing: return "typing"
        case .acceptRefill: return "acceptRefill"
        default: return "caretMove"
        }
    }

    /// Events logged regardless of whether they produced effects — see `dispatch`.
    private static func alwaysLogged(_ event: Event) -> Bool {
        switch event {
        case .setPaused, .setFIMEnabled, .setCompletionLength, .setSpellingVariant, .setEmojiSuggestions, .setCompleteWithinWords, .setConfusableFixes, .setBlockedWords,
             .setCodeSpanGate, .setCaseHabit, .setTrailingPunctuation, .setBatteryPosture, .setAskOnlyMode, .setAcceptChainBrake, .setEscBehaviour, .fieldPauseExpired,
             .applySettings: return true
        // A force-activate that produced nothing is precisely the interesting case: a press answered
        // by silence is the complaint this feature exists to avoid making.
        case .forceActivate, .temporaryQuietStarted, .temporaryQuietEnded, .redrawDismissed,
             .forceActivateRedrawing: return true
        // Once per ghost, and the one line that says when `Tab` became ours.
        case .ghostSettled, .rapidTabWindowExpired: return true
        default: return false
        }
    }
    #endif

    /// Execute a batch of effects **in list order**, carrying an already-fetched caret through to any
    /// `.present` so a freshly-predicted ghost renders at the caret the predict Task already read.
    ///
    /// Every effect ran synchronously during the walk except a `.present` of something, which scheduled a
    /// detached `Task` and returned; that paint therefore landed after the whole rest of the batch. The
    /// two arms of one effect case ran on two different schedules, so `[.present(x), .present(.none)]` hid
    /// *first* and painted second — the reverse of what the reducer asked for. Nothing produces that batch
    /// today; this was a trap, and its failure mode is a ghost painted over `reducer=none`, the class of
    /// bug it took the harness to catch.
    ///
    /// So: the walk runs each effect in turn, and when it reaches the one effect that **cannot** finish
    /// synchronously — painting needs the caret, which is an `await` onto the `CaretLocator` actor — it
    /// hands the *remainder of the batch* to the same `Task`, after the paint. The synchronous hide is
    /// untouched and stays immediate whenever it precedes a paint, which is what keeps a stale ghost from
    /// lingering. Every other batch still ends in its `.present`.
    ///
    /// Deliberately neither of the two shapes the ticket sketched: making the paint synchronous would
    /// mean hoisting the caret read out of `present`, which `repaint()` (the geometry poll, whose whole
    /// point is a *fresh* read) cannot give up; and interpreting the whole batch inside one Task would
    /// give up the immediate hide the comment below protects. This keeps both.
    private func interpret(_ effects: [Effect], caret: CaretInfo? = nil) {
        for (index, effect) in effects.enumerated() {
            switch effect {
            case .insert(let text):
                #if DEBUG
                // Harness stand-in for a host whose input ignores synthetic keys (a canvas editor with a
                // hidden input): the insert is dropped, so the landing check sees nothing arrive.
                if UserDefaults.standard.bool(forKey: "debugDropAcceptInsert") { break }
                #endif
                inserter.insert(text)
                personalization.noteOwnInsert(text)
            case .replace(let charactersBack, let replacement):
                inserter.replace(charactersBack: charactersBack, with: replacement)
                // Mirror the edit in the capture buffer: the misspelling the user typed is gone, the accepted
                // correction takes its place.
                for _ in 0..<charactersBack { personalization.noteDeletion(.backward) }
                personalization.noteOwnInsert(replacement)
            case .present(.none):
                dropHeldPaint(.hidden)
                // Hide synchronously so a stale ghost vanishes immediately (no lingering overlap).
                statistics.noteGhostHidden()
                overlay.hide()
                stopGeometryPoll()
                logHide()
            case .present(let presentation):
                // Read both flags at every paint so a stale one never leaks into a later batch.
                let fresh = session.takeFreshTypingGhost()
                let decidedOther = session.takeFreshNonTypingGhost()
                if case .continuation = presentation {
                    // A type-along trim while a paint is held: nothing is on screen yet, and the held
                    // paint reads the current presentation when the user pauses.
                    if heldPaint != nil && !fresh {
                        // A new force-activate, refill or caret-move ghost paints now and ends the hold;
                        // anything else is a type-along trim of the held ghost.
                        if decidedOther { dropHeldPaint(.stale) } else { continue }
                    }
                    if fresh, holdPaint(presentation, remainder: Array(effects[(index + 1)...])) { return }
                } else {
                    // A spelling correction is never held and replaces a held continuation, so Tab
                    // reaches the correction instead of the held ghost.
                    dropHeldPaint(.stale)
                }
                // The asynchronous one. Everything still queued behind it runs after it, on the same Task,
                // so the batch keeps the order the reducer wrote it in.
                let remainder = Array(effects[(index + 1)...])
                Task { [weak self] in
                    guard let self else { return }
                    await self.present(presentation, caret: caret)
                    self.interpret(remainder, caret: caret)
                }
                return
            case .schedulePredict(let trigger, let debounceMs):
                runPredict(trigger: trigger, debounceMs: debounceMs)
            case .runInference:
                // `PredictRun` is this effect's one named consumer: it plucks the case out of phase 1's
                // list because the work continues on the SAME Task, and hands everything else back here
                // as a batch. So reaching this arm means an effect list containing `.runInference` was
                // executed by something other than the run — the effect would be silently dropped, which
                // is exactly what the old `break` did and why the case looked unhandled.
                assertionFailure("Effect.runInference reached the interpreter; its only consumer is PredictRun")
            case .cancelInFlight:
                inFlight?.cancel()
            case .scheduleScreenshotDisarm(let seconds):
                runScreenshotDisarm(seconds: seconds)
            case .scheduleSettle(let generation):
                // Reached after the `.present` it follows has painted (the walk resumes behind the
                // paint), so the grace counts from what the user could actually see.
                runSettleClock(generation: generation)
            case .scheduleRapidTabWindow(let generation):
                runRapidTabWindow(generation: generation)
            case .scheduleLandingTimeout(let generation):
                runLandingTimeout(generation: generation)
            case .scheduleFieldPauseExpiry(let seconds, let generation):
                runFieldPauseExpiry(seconds: seconds, generation: generation)
            case .surfaceVerdict(let verdict):
                noteSurfaceVerdict(verdict)
            case .persistKeptAsWritten(let word):
                personalization.noteKeptAsWritten(word)
            case .scoreConfusable(let candidate, let token):
                runConfusableScore(candidate, token: token)
            case .logGate(let token):
                logGateToken(token)
            case .verifyAcceptLanding(let expectedBefore, let inserted, let verdictGeneration):
                logAcceptLanding(expectedBefore: expectedBefore, inserted: inserted, verdictGeneration: verdictGeneration)
            case .passThroughTab:
                inserter.postTab()
            case .logAccept(let token):
                noteAccept(token)
            }
        }
    }

    /// The one confusable score in flight. A newer request replaces it; the reducer drops the answer of
    /// a request that is no longer the pending one.
    private var confusableScoreTask: Task<Void, Never>?

    /// Scores a confusable candidate off the main actor through the engine's scorer and hands the
    /// result back to the reducer. A typing predict cancels the score inside the engine.
    private func runConfusableScore(_ candidate: ConfusableCandidate, token: Int) {
        confusableScoreTask?.cancel()
        guard let scorer = predictionEngine as? any ContinuationScorer else {
            dispatch(.confusableScoreFailed(token: token, reason: .noScorer))
            return
        }
        confusableScoreTask = Task.detached(priority: .utility) { [weak self] in
            let event = await ConfusableScoreRunner.run(candidate: candidate, token: token, scorer: scorer)
            await MainActor.run { self?.dispatch(event) }
        }
    }

    /// Reads the host's text before the caret after an accept's echo and logs whether the insert landed.
    /// Nothing is repaired; only a `Tab` accept may end in the key being posted back to the host. The AX read runs on the main actor
    /// like the other focus reads of our own process.
    private func logAcceptLanding(expectedBefore: String, inserted: String, verdictGeneration: Int?) {
        if let verdictGeneration {
            Task { [weak self] in
                guard let self else { return }
                var outcome = self.readAcceptLanding(expectedBefore: expectedBefore, inserted: inserted)
                if outcome == .missing || outcome == .unverifiable(.diverged) {
                    try? await Task.sleep(for: .milliseconds(Self.landingRereadMs))
                    if Task.isCancelled { return }
                    outcome = self.readAcceptLanding(expectedBefore: expectedBefore, inserted: inserted)
                }
                self.dispatch(.acceptLandingChecked(outcome, generation: verdictGeneration))
            }
            return
        }
        noteAccept(readAcceptLanding(expectedBefore: expectedBefore, inserted: inserted).logToken)
    }

    private func readAcceptLanding(expectedBefore: String, inserted: String) -> AcceptLandingOutcome {
        var host = AXContextProvider.focusedTextBeforeCaret()
        #if DEBUG
        // Harness stand-in for a surface that exposes no text (Mail's compose body): the read returns nothing.
        if UserDefaults.standard.bool(forKey: "debugAcceptLandingBlind") { host = nil }
        #endif
        return AcceptLandingCheck.classify(
            before: expectedBefore, inserted: inserted, hostTextBeforeCaret: host)
    }

    /// One `[accept]:` line per accept. Release counts the token in the diagnostics tally and logs nothing.
    private func noteAccept(_ token: String) {
        #if DEBUG
        acLog("[accept]: %@", token)
        #else
        DiagnosticsTallyHub.shared.record(line: "[accept]: \(token)")
        #endif
    }

    // MARK: Paint delay (opt-in, General pane)

    private var heldPaint: Task<Void, Never>?

    private func logGateToken(_ token: String) {
        // Observability only: a gate suppression is otherwise indistinguishable in the log from every
        // other `present(none)`, and the gates' operating conditions are only answerable as a rate.
        // DEBUG builds log the token; Release counts it in the diagnostics tally and logs nothing.
        #if DEBUG
        acLog("[gate]: %@", token)
        #else
        DiagnosticsTallyHub.shared.record(line: "[gate]: \(token)")
        #endif
    }

    private func msSinceLastKey() -> Int? {
        guard let lastTypingAt else { return nil }
        let d = pollClock.now - lastTypingAt
        return Int(d.components.seconds * 1000 + d.components.attoseconds / 1_000_000_000_000_000)
    }

    /// Hold the paint of a fresh typing ghost until the user has typed nothing for the paint delay.
    /// Returns true when it took over the rest of the batch: the effects behind the `.present` (the Tab
    /// grace clock among them) run after the real paint, so the grace counts from what the user sees.
    /// Inference is never delayed; only this paint is.
    private func holdPaint(_ presentation: Presentation, remainder: [Effect]) -> Bool {
        let delay = paintDelayMs
        // A newer ghost replaces a held one, whether it is held in turn or paints now.
        dropHeldPaint(.stale)
        guard case .wait(let firstWait) = PaintHold.verdict(
            delayMs: delay, msSinceLastKey: msSinceLastKey(), presentation: presentation)
        else { return false }
        logGateToken("paint-held ms=\(firstWait)")
        session.setPaintHeld(true)
        heldPaint = Task { [weak self] in
            var wait = firstWait
            while true {
                try? await Task.sleep(for: .milliseconds(wait))
                guard let self, !Task.isCancelled else { return }
                let current = self.session.currentPresentation
                switch PaintHold.verdict(delayMs: self.paintDelayMs,
                                         msSinceLastKey: self.msSinceLastKey(), presentation: current) {
                case .wait(let ms):
                    wait = ms
                case .dropHidden:
                    self.heldPaint = nil
                    self.session.setPaintHeld(false)
                    self.logGateToken("paint-dropped reason=\(PaintDropReason.hidden.rawValue)")
                    return
                case .paintNow:
                    self.heldPaint = nil
                    self.session.setPaintHeld(false)
                    await self.present(current, caret: nil)
                    self.interpret(remainder)
                    return
                }
            }
        }
        return true
    }

    /// End a held paint that will not happen, and say why.
    private func dropHeldPaint(_ reason: PaintDropReason) {
        guard let task = heldPaint else { return }
        task.cancel()
        heldPaint = nil
        session.setPaintHeld(false)
        logGateToken("paint-dropped reason=\(reason.rawValue)")
    }

    // MARK: Prediction

    /// The `.schedulePredict` interpreter: one cancelable Task whose **body** is the pure-Core
    /// `PredictRun`. The sequence — debounce, context, caret, phase 1, spell-check, predict, phase 2, and
    /// the six `Task.isCancelled` checks between them — lives in the module and is unit-tested there.
    /// What stays here is the slot and the real adapters.
    ///
    /// **Cancellation is inherited structurally**: cancelling this Task is observed by the module's own
    /// `Task.isCancelled` checks, so a superseded pipeline still never dispatches a stale event.
    ///
    /// **The retain cycle is broken at the adapters, not here** — `PredictRun` is a struct holding eight
    /// strong existentials, so an adapter with a strong coordinator reference would make
    /// `coordinator → Task → PredictRun → adapter → coordinator` a cycle. Every adapter that touches the
    /// coordinator holds it **weakly** instead.
    ///
    /// The deleted body did the same job differently, and the difference is worth naming: it was `[weak
    /// self]` + `guard let self`, which aborted a run whose coordinator was *already* gone and then held
    /// it strongly for the rest — so a mid-run deallocation could not happen at all. Holding it strongly
    /// is exactly what must not come back, so the abort is reproduced in its old position (the `guard`
    /// below, before the debounce) and mid-run liveness is enforced where it costs the least:
    /// `LivenessGatedAssembler` answers `nil`, which is the one gate the whole tail hangs off — no focus
    /// registration, no caret read, no eligibility proof, and phase 1 then drops the run.
    private func runPredict(trigger: SuggestionTrigger, debounceMs: Int) {
        let run = PredictRun<CaretInfo>(
            wait: TaskSleepWait(),
            context: LivenessGatedAssembler(coordinator: self, assembler: contextAssembler),
            focus: FocusTrackingAdapter(observer: axFocusObserver),
            caret: CaretReadingAdapter(locator: caretLocator),
            reducer: ReducerPortAdapter(coordinator: self),
            spellChecker: spellChecker,
            engine: predictionEngine,
            activity: ActivitySinkAdapter(coordinator: self))
        inFlight?.cancel()
        inFlight = Task { [weak self] in
            // The old `guard let self`, in its old place: a coordinator already gone when the Task starts
            // aborts before the debounce rather than sleeping out a run nobody will read.
            guard self != nil else { return }
            await run.run(trigger: trigger, debounceMs: debounceMs)
        }
    }

    // MARK: The App side of the `PredictRun` ports
    //
    // Four bridging methods, each the one thing Core cannot do for itself. They are `fileprivate` so the
    // adapters at the foot of this file — deliberately separate types, so each holds only what it needs —
    // can reach them.

    /// The reducer port's `handle`: bump the harness sequence counter, then hand the event to the
    /// reducer.
    ///
    /// Deliberately **no** `[session]` log line. The predict path calls `session.handle` directly and has
    /// always bypassed `dispatch`, so no such line exists today for `.contextReady` or
    /// `.predictionArrived`; adding one here would put three new DEBUG lines into every predict, and into
    /// every harness run bundle. Worth doing on purpose one day, never worth doing as a side effect of a
    /// cutover.
    fileprivate func predictHandle(_ event: Event) -> [Effect] {
        bumpSeq()
        return session.handle(event)
    }

    /// The reducer port's `execute`: the batch walk, carrying the caret **this run** read so a
    /// freshly-decided ghost paints where the predict looked. The list-order guarantee lives in
    /// `interpret(_:caret:)` and is untouched by the cutover.
    fileprivate func predictExecute(_ effects: [Effect], caret: CaretInfo?) {
        interpret(effects, caret: caret)
    }

    /// The `[skeleton]` line — an observable harness scenarios assert on, which is why the port requires
    /// it and the module calls it only when a context was obtained.
    fileprivate func predictNoteContextObtained(_ context: TypingContext, trigger: SuggestionTrigger) {
        #if DEBUG
        acLog("[skeleton]: %@ — %d chars before caret, app=%@",
              Self.describe(trigger),
              context.textBeforeCaret.count, context.bundleID ?? "?")
        #endif
    }

    /// The one post-predict activity signal, fanned out (because residency, the OCR cadence and the
    /// harness `predicts` counter are the same statement — they fire together and only after a **real**
    /// predict, never on the gated correction-only path).
    ///
    /// The `#if DEBUG` split lives here rather than in the module: `PredictRun` builds the whole payload
    /// unconditionally, because a payload that exists only in DEBUG is a payload no test can assert on.
    /// Residency and OCR fire in every configuration; only the three harness counters are DEBUG-gated,
    /// which is exactly where the `#if DEBUG` sat before the cutover.
    fileprivate func predictRecordActivity(_ activity: PredictActivity) {
        #if DEBUG
        predictCount += 1
        // `seq` is read BEFORE the final `.predictionArrived` bumps it — same as before the cutover,
        // where these three assignments sat between the predict and the last `bumpSeq()`.
        lastPredict = (seq, activity.suggestionText, activity.elapsedMs,
                       activity.trigger == .typing ? "typing" : "caretMove")
        lastSurface = (activity.app ?? "?", activity.prefixLength)
        #endif
        // Prediction-relevant activity: a predict ran into an editable, gates-passed field, so this —
        // NOT raw keystrokes — is what keeps the model warm and resets the idle clock.
        residencyController.predictionActivity(app: activity.app)
        // The length is read when the activity arrives, not at predict start. A change in between is rare and harmless.
        LatencyTallyHub.shared.record(activity, length: settingsStore.completionLength)
        // The same activity signal gates the OCR cadence — writing keeps screen-context fresh;
        // gaming / watching a film runs no passes at all.
        ocrProvider.notePredictionActivity()
    }

    // MARK: Screenshot disarm timer

    /// Start/restart the 12 s screenshot-disarm clock; on elapse, tell the reducer to disarm. The
    /// arm/disarm *state* is the reducer's — this is just the timer.
    private func runScreenshotDisarm(seconds: Int) {
        disarmTask?.cancel()
        disarmTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Double(seconds)))
            guard let self, !Task.isCancelled else { return }
            self.dispatch(.screenshotDisarmExpired)
        }
    }

    // MARK: Tab grace clock

    /// Start the grace clock for `generation`, superseding any older one; on elapse, tell the reducer
    /// that ghost has settled. The cancel is load-bearing: there is one clock, and the reducer ignores a
    /// stale generation's `.ghostSettled`. So an older generation whose paint finished late must not
    /// take the clock from a newer one, or the newer ghost never settles and its `Tab` reaches the host
    /// as a literal tab. `settleSlot` refuses that older claim.
    private func runSettleClock(generation: Int) {
        guard settleSlot.claim(generation: generation) else {
            #if DEBUG
            acLog("[session]: settle clock for generation %d skipped, a newer one owns it", generation)
            #endif
            return
        }
        settleTask?.cancel()
        let ms = Self.tabGraceMs
        settleTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(ms))
            guard let self, !Task.isCancelled else { return }
            self.dispatch(.ghostSettled(generation: generation))
        }
    }

    /// The rapid-Tab clock: on elapse, tell the reducer which window ran out. A newer window replaces
    /// the task; the reducer ignores a stale generation.
    private func runRapidTabWindow(generation: Int) {
        rapidTabTask?.cancel()
        let ms = Self.rapidTabSwallowMs
        rapidTabTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(ms))
            guard let self, !Task.isCancelled else { return }
            self.dispatch(.rapidTabWindowExpired(generation: generation))
        }
    }

    /// The landing clock of a `Tab` accept: a host that ignores the synthetic key sends no echo, so after
    /// this wait the reducer asks for the verdict anyway. An echo that arrived first made it a no-op.
    private func runLandingTimeout(generation: Int) {
        landingTimeoutTask?.cancel()
        landingTimeoutTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(Self.landingTimeoutMs))
            guard let self, !Task.isCancelled else { return }
            self.dispatch(.acceptLandingTimedOut(generation: generation))
        }
    }

    /// The Esc field-pause clock: on elapse, tell the reducer which pause ran out. A newer Esc
    /// replaces the task; the generation guards a timer that fires anyway.
    private func runFieldPauseExpiry(seconds: Int, generation: Int) {
        fieldPauseTask?.cancel()
        fieldPauseTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Double(seconds)))
            guard let self, !Task.isCancelled else { return }
            self.dispatch(.fieldPauseExpired(generation: generation))
        }
    }

    // MARK: Viewport changes (zoom / scroll) — a pure re-paint, App-side

    /// Trackpad pinch-zoom is an `NSEvent` gesture that a `CGEventTap` cannot see (there's no
    /// `CGEventType` for magnify), so without this the overlay freezes at its pre-zoom frame while
    /// the host text rescales. Scroll rides the tap; these monitors add the zoom gesture. Both
    /// funnel into `handleViewportChange`. Idempotent — safe to call on every activation.
    private func installViewportMonitors() {
        guard viewportMonitors.isEmpty else { return }
        let global = NSEvent.addGlobalMonitorForEvents(matching: [.magnify, .smartMagnify]) { [weak self] _ in
            MainActor.assumeIsolated {
                #if DEBUG
                acLog("[viewport]: .magnify gesture (global monitor)")
                #endif
                self?.handleViewportChange()
            }
        }
        if let global { viewportMonitors.append(global) }
        let local = NSEvent.addLocalMonitorForEvents(matching: [.magnify, .smartMagnify]) { [weak self] event in
            MainActor.assumeIsolated { self?.handleViewportChange() }
            return event
        }
        if let local { viewportMonitors.append(local) }
    }

    /// Zoom or scroll moved/resized the host text under a VISIBLE suggestion. The caret didn't move,
    /// so we re-paint the SAME presentation (no re-inference, no re-decide) at the fresh geometry: hide
    /// it during the gesture, then re-render once it settles (~150 ms). A bare scroll/zoom with nothing
    /// on screen is ignored, and so is a ghost the paint delay still holds: it is not on screen, and
    /// the gesture must not draw it early. The reposition has its own slot, so a gesture never cancels
    /// a predict run that is still debouncing or decoding behind the visible ghost.
    private func handleViewportChange() {
        if isPaused { return }
        switch ViewportRepaint.verdict(presentation: session.currentPresentation,
                                       paintHeld: heldPaint != nil) {
        case .ignore(let reason):
            if reason == .paintHeld { logGateToken("viewport-ignored reason=\(reason.rawValue)") }
            return
        case .reposition:
            break
        }
        #if DEBUG
        acLog("[viewport]: change → hide + reposition")
        #endif
        hostAppearance.invalidate()              // zoom or scroll: measure the host's look again
        overlay.hide()
        stopGeometryPoll()                       // stay hidden during the gesture; repaint restarts it
        repositionTask?.cancel()
        repositionTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(150))
            guard let self, !Task.isCancelled, !self.isPaused else { return }
            // A paint hold may have started during the gesture; its own task draws that ghost.
            guard self.heldPaint == nil else { return }
            await self.repaint()
        }
    }

    /// The pending repaint after a scroll or zoom. Separate from `inFlight` so a gesture flood
    /// collapses to one re-render without touching a predict run.
    private var repositionTask: Task<Void, Never>?

    // MARK: Rendering

    /// Paint a presentation. Correction → prefix-diff strike; continuation → the sliding display window;
    /// `.none` → hide. The App owns caret geometry + inline-vs-bubble; the reducer only said *what*.
    private func present(_ presentation: Presentation, caret providedCaret: CaretInfo?) async {
        switch presentation {
        case .none:
            statistics.noteGhostHidden()
            overlay.hide()
            stopGeometryPoll()
            logHide()
        case .correction(let correction):
            statistics.noteGhostHidden()
            let caret: CaretInfo?
            if let providedCaret { caret = providedCaret } else { caret = await caretLocator.caretInfo() }
            // Characters, not UTF-16 units: the AX range below is in UTF-16, so a word with an emoji or
            // other surrogate pair measures one unit short. Misspelled words are plain letters, so this holds.
            let measured = CorrectionPlacement.measuredRange(charactersBack: correction.charactersBackFromCaret,
                                                             originalLength: correction.original.count)
            var wordRect = await caretLocator.wordBounds(charactersBack: measured.charactersBack, length: measured.length,
                                                           usesMarkerGeometry: caret?.usesMarkerGeometry ?? false)
            guard session.currentPresentation == presentation else { return }   // superseded while awaiting
            // A confusable word sits up to four words left of the caret, so after a wrap it can be on an
            // earlier line. An inline strike would land on the wrong text there; the bubble draws the
            // pair itself.
            if case .confusable = correction.kind, let rect = wordRect, let caret,
               !CorrectionPlacement.isOnCaretLine(wordMidY: Double(rect.midY), caretTop: Double(caret.axRect.minY),
                                                  caretHeight: Double(caret.axRect.height)) {
                wordRect = nil
                logGateToken("confusable-off-line")
            }
            overlay.showCorrection(correction.original, replacement: correction.replacement,
                                   wordRect: wordRect, typedAfter: correction.typedAfter, caret: caret,
                                   style: hostAppearance.style(forCaret: caret))
            recordCaret(caret)
            ensureGeometryPoll()
            logPresent()
        case .continuation(let ghost):
            let caret: CaretInfo?
            if let providedCaret { caret = providedCaret } else { caret = await caretLocator.caretInfo() }
            // Re-paint guard: this paint was decided BEFORE the caret `await`; if the reducer moved on
            // meanwhile (a type-along exhausted the buffer → `present(none)` hid synchronously), painting
            // now would resurrect a ghost the reducer no longer holds — the harness caught a lone "s"
            // visible over `reducer=none` (scenario boundary-refill). Paint only what is current.
            guard session.currentPresentation == presentation else { return }
            // Paint only the sliding display window (≤5 words); the buffer keeps the rest so `Tab` peels
            // it with no re-inference. Geometry is computed from the drawn window.
            // `consumesPrecedingSpace`: the accept will replace the space before the caret, so the ghost
            // is painted one space-width further left — the preview must read `Winter. Es`, which is
            // what `Tab` produces, not `Winter . Es`.
            lastShownGhost = (ghost.text, Date())
            overlay.showContinuation(ghost.text,
                                     consumesPrecedingSpace: ghost.consumesPrecedingSpace,
                                     caret: caret,
                                     style: hostAppearance.style(forCaret: caret),
                                     preference: presentationPreference(forGhost: ghost.text))
            tabPractice.noteGhost()
            statistics.noteGhostPainted(position: session.ghostWordPosition)
            recordCaret(caret)
            ensureGeometryPoll()
            logPresent()
        }
    }

    /// Re-paint whatever the reducer currently wants shown, at fresh caret geometry — used by the
    /// viewport reposition and the idle geometry poll. Pure re-paint: it never re-decides the suggestion.
    private func repaint() async {
        await present(session.currentPresentation, caret: nil)
    }

    // MARK: Geometry poll (catches zoom/scroll the gesture monitors miss)

    /// Poll the caret geometry while a suggestion is visible. Idempotent — one task at a time.
    private func ensureGeometryPoll() {
        guard geometryPoll == nil else { return }
        geometryPoll = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(200))
                guard let self, !Task.isCancelled else { return }
                await self.pollCaretGeometry()
            }
        }
    }

    private func stopGeometryPoll() {
        geometryPoll?.cancel()
        geometryPoll = nil
        lastProbeRect = nil
        shownCaret = nil
        #if DEBUG
        pollTickCount = 0
        pollRenderCount = 0
        #endif
    }

    /// Cheap probe (caret rect only). If it moved/resized under a still-visible suggestion (zoom,
    /// scroll, window move) **while idle** without any event firing, re-paint at the fresh geometry. The
    /// `GeometryPoll.shouldRerender` decision (pure Core) suppresses the tick while typing flows — the
    /// typing path already re-rendered that keystroke. The baseline rect is refreshed every tick (incl.
    /// while typing-paused) so the first idle tick compares against the current caret.
    private func pollCaretGeometry() async {
        guard !isPaused, session.currentPresentation != .none else { stopGeometryPoll(); return }
        guard let probe = await caretLocator.caretRectProbe() else { return }
        let baseline = lastProbeRect
        lastProbeRect = probe
        let shouldRender = GeometryPoll.shouldRerender(
            probe: caretProbe(probe),
            baseline: baseline.map(caretProbe),
            typingActive: isTypingActive())
        if shouldRender {
            #if DEBUG
            acLog("[viewport]: poll detected idle geometry change → re-render")
            #endif
            await repaint()
        }
        recordPollChurn(rendered: shouldRender)
    }

    /// True while the typing path is actively re-rendering (a keystroke within `typingQuietWindow`),
    /// so the idle geometry poll defers to it instead of firing a redundant render.
    private func isTypingActive() -> Bool {
        guard let lastTypingAt else { return false }
        return pollClock.now - lastTypingAt < typingQuietWindow
    }

    /// Bridge the AX `CGRect` caret probe into the pure-Core `CaretProbe` the poll decision consumes
    /// (mirrors `CaretLocator.glyphBox` → `GlyphBox`). Only origin + height matter for change detection.
    private func caretProbe(_ r: CGRect) -> CaretProbe {
        CaretProbe(minX: Double(r.minX), minY: Double(r.minY), height: Double(r.height))
    }

    /// Record one poll tick (and whether it re-rendered) and periodically surface the renders-vs-ticks
    /// ratio (~every 5 s) so the poll's churn is measurable, not inferred from the per-fire log line.
    /// DEBUG-only tooling — a no-op in release.
    #if DEBUG
    private func recordPollChurn(rendered: Bool) {
        pollTickCount += 1
        if rendered { pollRenderCount += 1 }
        guard pollTickCount % 25 == 0 else { return }
        let pct = Double(pollRenderCount) / Double(pollTickCount) * 100
        acLog("[viewport]: poll churn %d/%d renders/ticks (%.0f%%) over this poll window",
              pollRenderCount, pollTickCount, pct)
    }
    #else
    private func recordPollChurn(rendered: Bool) {}
    #endif

    // MARK: Harness channel — DEBUG-only

    private func bumpSeq() {
        #if DEBUG
        seq += 1
        #endif
    }

    private func recordCaret(_ caret: CaretInfo?) {
        shownCaret = caret
        #if DEBUG
        lastCaret = caret
        #endif
    }

    /// The presentation-truth log line: what the overlay *actually* shows after a paint, stamped with
    /// `seq` so it joins the channel snapshot. Reads the panel, not the reducer, on purpose.
    private func logPresent() {
        #if DEBUG
        let st = overlay.state()
        let m = st.main
        acLog("[present] seq=%d kind=%@ mode=%@ visible=%d text=\"%@\" frame=%.0f,%.0f,%.0f,%.0f%@",
              seq, m.kind, m.mode, m.visible ? 1 : 0, m.text,
              m.frame.minX, m.frame.minY, m.frame.width, m.frame.height,
              st.overflow.visible ? " overflow=\"\(st.overflow.text)\"" : "")
        #endif
    }

    private func logHide() {
        #if DEBUG
        acLog("[hide] seq=%d", seq)
        #endif
    }

    private func startHarnessServerIfRequested() {
        #if DEBUG
        guard let path = HarnessEnvironment.socketPath else { return }
        // Say what the harness overrode, not just that it launched. A neutralised learning denylist is
        // invisible in a bundle otherwise — and "the run's outcome depended on state nothing recorded"
        // is the defect this override exists to fix; leaving the override itself unrecorded would move
        // that silence one layer up rather than end it.
        if HarnessEnvironment.neutralisesLearningDenylist {
            let denied = settingsStore.learningDisabledBundleIDs
            acLog("[harness]: learning denylist neutralised (%d entr%@ ignored)",
                  denied.count, denied.count == 1 ? "y" : "ies")
        }
        let server = HarnessServer(path: path) { [weak self] json in
            await MainActor.run {
                let request = (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: Any] ?? [:]
                let reply = self?.handleHarnessRequest(request) ?? ["error": "gone"]
                let data = (try? JSONSerialization.data(withJSONObject: reply)) ?? Data("{}".utf8)
                return String(decoding: data, as: UTF8.self)
            }
        }
        server.start()
        harnessServer = server
        #endif
    }

    #if DEBUG
    private func handleHarnessRequest(_ request: [String: Any]) -> [String: Any] {
        switch request["cmd"] as? String {
        case "ping":
            return ["ok": true, "t": AppLogClock.millisSinceLaunch()]
        case "snapshot":
            return snapshot()
        case "accessibility.request":
            // Raise the system Accessibility prompt for THIS app (the onboarding window is suppressed
            // under the harness, so this is how a run can ask for the grant without a UI click).
            let opts = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
            let trusted = AXIsProcessTrustedWithOptions(opts)
            return ["ok": true, "trusted": trusted]
        case "onboarding.open":
            // The onboarding window is suppressed under the harness; a scenario opens it on purpose
            // to drive the Tab demo with real keys.
            PermissionsOnboarding.present(coordinator: self)
            return ["ok": true]
        case "reset":
            inFlight?.cancel()
            disarmTask?.cancel()
            settleTask?.cancel()
            settleSlot = SettleClockSlot()
            fieldPauseTask?.cancel()
            heldPaint?.cancel()
            heldPaint = nil
            session = SuggestionSession(
                tabGrace: TabGrace.isEnabled(milliseconds: Self.tabGraceMs),
                rapidTabSwallow: RapidTabSwallow.isEnabled(milliseconds: Self.rapidTabSwallowMs))
            let resetSettings = currentReducerSettings()
            appliedLength = resetSettings.completionLength
            dispatch(.applySettings(resetSettings))
            overlay.hide()
            stopGeometryPoll()
            predictCount = 0
            lastPredict = nil
            LatencyTallyHub.shared.reset()
            Task { [predictionEngine, fakeEngine] in
                await fakeEngine?.reset()
                await predictionEngine.invalidateKVCache()
            }
            acLog("[harness]: reset seq=%d", seq)
            return ["ok": true, "seq": seq]
        case "block-ghost-word":
            // Same code path as the menu item. `n` counts the menu's words from 1.
            let words = blockWordCandidates
            guard let n = request["n"] as? Int, n >= 1, n <= words.count else { return ["error": "n: 1...\(words.count)"] }
            return ["ok": true, "added": blockGhostWord(words[n - 1])]
        case "my-details.set":
            // Same save path as the Privacy pane. The value is never logged.
            guard let raw = request["field"] as? String, let field = MyDetailsField(rawValue: raw),
                  let value = request["value"] as? String else { return ["error": "field, value"] }
            var details = myDetails
            switch field {
            case .name: details.name = value
            case .email: details.email = value
            case .phone: details.phone = value
            case .address: details.postalAddress = value
            case .signOff: details.signOff = value
            }
            Task { _ = await saveMyDetails(details) }
            return ["ok": true]
        case "census.run":
            eventTap.census.runNow()
            return ["ok": true]
        case "focus.renotify":
            // Delivers the focused-element notification again with no focus change behind it, the way
            // a host re-notifies one.
            axFocusObserver.renotifyFocusedElementForHarness()
            return ["ok": true]
        case "hotkey.fire":
            // Runs the handler a global shortcut is registered with, without the operating system's
            // key routing. It proves the handler and the reducer, not the registration.
            switch request["name"] as? String {
            case "pause": handlePauseHotkey()
            case "force": handleForceActivateHotkey()
            case "quiet": toggleTemporaryQuietFromHotkey()
            case "redraw": handleRedrawDismissedHotkey()
            default: return ["error": "name: pause|force|quiet|redraw"]
            }
            acLog("[harness]: hotkey.fire %@", request["name"] as? String ?? "")
            return ["ok": true]
        case "latency":
            // Logs one `[latency]:` line per series and hands the same lines back.
            return ["ok": true, "lines": LatencyTallyHub.shared.logAll()]
        case "diagnostics.export":
            guard let path = request["path"] as? String, path.hasPrefix("/") else { return ["error": "path"] }
            return DiagnosticsExporter.exportForHarness(to: path)
        case "fake.script":
            guard let fake = fakeEngine else { return ["error": "engine is not fake"] }
            let raw = request["rules"] as? [[String: Any]] ?? []
            let rules = raw.map {
                FakePredictionEngine.Rule(suffix: $0["suffix"] as? String ?? "",
                                          answer: $0["answer"] as? String ?? "",
                                          latencyMs: $0["latencyMs"] as? Int ?? 0)
            }
            Task { await fake.setRules(rules) }
            acLog("[harness]: fake.script rules=%d", rules.count)
            return ["ok": true, "rules": rules.count]
        case "fake.score":
            guard let fake = fakeEngine else { return ["error": "engine is not fake"] }
            let raw = request["rules"] as? [[String: Any]] ?? []
            let rules = raw.map {
                FakePredictionEngine.ScoreRule(leftSuffix: $0["leftSuffix"] as? String ?? "",
                                               candidate: $0["candidate"] as? String ?? "",
                                               score: ($0["score"] as? NSNumber)?.doubleValue
                                                   ?? FakePredictionEngine.unscriptedScore,
                                               latencyMs: $0["latencyMs"] as? Int ?? 0)
            }
            Task { await fake.setScoreRules(rules) }
            acLog("[harness]: fake.score rules=%d", rules.count)
            return ["ok": true, "rules": rules.count]
        default:
            return ["error": "unknown cmd"]
        }
    }

    /// The snapshot: reducer intent + overlay fact side by side.
    private func snapshot() -> [String: Any] {
        let reducer: [String: Any]
        switch session.currentPresentation {
        case .none:                   reducer = ["kind": "none"]
        case .continuation(let g):    reducer = ["kind": "continuation", "text": g.text,
                                                 "settled": session.isPresentationSettled]
        case .correction(let c):      reducer = ["kind": "correction", "text": "\(c.original)→\(c.replacement)",
                                                 "settled": session.isPresentationSettled]
        }
        let st = overlay.state()
        func panel(_ p: OverlayWindowController.PanelState) -> [String: Any] {
            ["visible": p.visible, "kind": p.kind, "text": p.text, "mode": p.mode,
             "frame": [p.frame.minX, p.frame.minY, p.frame.width, p.frame.height],
             "colour": p.colour]
        }
        var out: [String: Any] = [
            "seq": seq,
            "t": AppLogClock.millisSinceLaunch(),
            "paused": isPaused,
            "model": modelLoadState.menuLabel,
            "modelReady": modelLoadState.canPredict,
            "engine": fakeEngine == nil ? "real" : "fake",
            "accessibility": Permissions.hasAccessibility,
            "reducer": reducer,
            "overlay": ["main": panel(st.main), "overflow": panel(st.overflow)],
            "predictCount": predictCount,
            "status": surfaceStatus.token,
            "menuBarWords": menuBarWords,
            "statsRetention": ["measured": statistics.retentionMeasuredToday,
                               "kept": statistics.retentionKeptToday],
        ]
        if let lp = lastPredict {
            out["lastPredict"] = ["seq": lp.seq, "text": lp.text, "ms": lp.ms, "trigger": lp.trigger]
        }
        if let ls = lastSurface {
            out["surface"] = ["bundleID": ls.bundleID, "charsBefore": ls.charsBefore]
        }
        if let c = lastCaret {
            out["caret"] = ["x": c.axRect.minX, "y": c.axRect.minY,
                            "w": c.axRect.width, "h": c.axRect.height,
                            "marker": c.usesMarkerGeometry, "textToRight": c.hasTextToRight]
        }
        return out
    }
    #endif

    // MARK: DEBUG describe helpers

    #if DEBUG
    private func describe(_ event: Event) -> String {
        switch event {
        case .typed(let s):              return "typed(\(s.debugDescription))"
        case .caretMove:                 return "caretMove"
        case .pointer:                   return "pointer"
        case .screenshotShortcut:        return "screenshotShortcut"
        case .screenshotDisarmExpired:   return "screenshotDisarmExpired"
        case .hostEcho:                  return "hostEcho"
        case .acceptLandingChecked(let outcome, _): return "acceptLandingChecked(\(outcome.logToken))"
        case .acceptLandingTimedOut(let g): return "acceptLandingTimedOut(\(g))"
        case .focusChanged:              return "focusChanged"
        case .contextReady(_, _, let t, _): return "contextReady(\(t))"
        case .predictionArrived:         return "predictionArrived"
        case .typoSuspected:             return "typoSuspected"
        case .firstWordsArrived:         return "firstWordsArrived"
        case .eventTapBlinded:           return "eventTapBlinded"
        case .redrawDismissed:           return "redrawDismissed"
        case .forceActivateRedrawing:    return "forceActivateRedrawing"
        case .keptAsWrittenLoaded(let w): return "keptAsWrittenLoaded(\(w.count))"
        case .keptAsWrittenCleared:      return "keptAsWrittenCleared"
        case .keptWordRemoved:           return "keptWordRemoved"
        case .setConfusableFixes(let e): return "setConfusableFixes(\(e))"
        case .confusableScored(let t, _, _): return "confusableScored(\(t))"
        case .confusableScoreFailed(let t, let r): return "confusableScoreFailed(\(t), \(r.rawValue))"
        case .runCancelled:              return "runCancelled"
        case .setPaused(let p):          return "setPaused(\(p))"
        case .pauseExpired:            return "pauseExpired"
        case .setFIMEnabled(let e):      return "setFIMEnabled(\(e))"
        case .setCompletionLength(let l): return "setCompletionLength(\(l.rawValue))"
        case .setBatteryPosture(let p):  return "setBatteryPosture(onDemand=\(p.onDemandOnly) cap=\(p.decodeWordCap))"
        case .setAskOnlyMode(let a):     return "setAskOnlyMode(\(a))"
        case .setAcceptChainBrake(let e): return "setAcceptChainBrake(\(e))"
        case .setSpellingVariant(let v): return "setSpellingVariant(\(v.rawValue))"
        case .setEmojiSuggestions(let e): return "setEmojiSuggestions(\(e))"
        case .setCompleteWithinWords(let e): return "setCompleteWithinWords(\(e))"
        case .setCodeSpanGate(let e): return "setCodeSpanGate(\(e))"
        case .setCaseHabit(let e): return "setCaseHabit(\(e))"
        case .setBlockedWords(let l):    return "setBlockedWords(count=\(l.entries.count))"
        case .setMyDetails:              return "setMyDetails"
        case .setTrailingPunctuation(let v): return "setTrailingPunctuation(\(v.rawValue))"
        case .setEscBehaviour(let v): return "setEscBehaviour(\(v.rawValue))"
        case .fieldPauseExpired(let g): return "fieldPauseExpired(\(g))"
        case .forceActivate:             return "forceActivate"
        case .temporaryQuietStarted(let id):
            return "temporaryQuietStarted(\(id))"
        case .temporaryQuietEnded(let id, let explicit):
            return "temporaryQuietEnded(\(id), \(explicit ? "resumed" : "expired"))"
        case .ghostSettled(let generation): return "ghostSettled(\(generation))"
        case .rapidTabWindowExpired(let generation): return "rapidTabWindowExpired(\(generation))"
        case .applySettings(let settings): return "applySettings(\(settings.logSummary))"
        }
    }

    private func describe(_ effects: [Effect]) -> String {
        effects.map { effect in
            switch effect {
            case .insert:                  return "insert"
            case .replace:                 return "replace"
            case .present(.none):          return "present(none)"
            case .present(.continuation):  return "present(continuation)"
            case .present(.correction):    return "present(correction)"
            case .schedulePredict(let t, _): return "schedulePredict(\(t))"
            case .runInference:            return "runInference"
            case .cancelInFlight:          return "cancelInFlight"
            case .scheduleScreenshotDisarm: return "scheduleScreenshotDisarm"
            case .scheduleSettle(let generation): return "scheduleSettle(\(generation))"
            case .scheduleRapidTabWindow(let generation): return "scheduleRapidTabWindow(\(generation))"
            case .scheduleFieldPauseExpiry: return "scheduleFieldPauseExpiry"
            case .persistKeptAsWritten:    return "persistKeptAsWritten"
            case .scoreConfusable(_, let token): return "scoreConfusable(\(token))"
            case .logGate(let token):      return "logGate(\(token))"
            case .verifyAcceptLanding:     return "verifyAcceptLanding"
            case .passThroughTab:          return "passThroughTab"
            case .scheduleLandingTimeout(let g): return "scheduleLandingTimeout(\(g))"
            case .logAccept(let token):    return "logAccept(\(token))"
            case .surfaceVerdict(let v):   return "surfaceVerdict(\(v))"
            }
        }.joined(separator: ", ")
    }
    #endif
}

// MARK: - `PredictRun` adapters
//
// `PredictRun`'s ports in their real form. Each is a separate type holding only what it needs, and every
// one that reaches `AppCoordinator` holds it **weakly** — see `runPredict` for why that is the whole
// retain-cycle story and what it replaces.

/// The debounce (`PredictWaiting`).
///
/// `try? await Task.sleep` and nothing else: sleep-then-cancel, so a newer keystroke cancelling the
/// enclosing Task wakes this immediately and the module's `Task.isCancelled` check turns that into a
/// dropped run. **`Task.sleep` throwing on cancellation is load-bearing** — a non-cancellable wait would
/// leave every superseded run sitting out its full debounce before noticing. The duration is reducer
/// policy and arrives as a parameter (`SuggestionSession.debounceMs(for:)`).
@MainActor
private struct TaskSleepWait: PredictWaiting {
    func wait(milliseconds: Int) async {
        try? await Task.sleep(for: .milliseconds(milliseconds))
    }
}

/// Both consumers of the **one** eligibility proof, behind Core's single `ContextPersonalizing` port.
///
/// The proof is one fact — "the predict path produced a real context for this surface" — and two
/// subsystems ride it: own-text capture and usage statistics (which counts
/// only what was accepted into a surface that proved eligible). Fanning out **here** keeps
/// that shared dependency visible and keeps `ContextAssembler` from growing a second personalization-
/// shaped parameter for a collaborator that is not personalization. Whoever adds a third consumer adds
/// it to this type, not to the Core seam.
///
/// `segment` belongs to personalization alone — statistics has no notion of a prompt-front segment.
@MainActor
private struct EligibilityProofFanout: ContextPersonalizing {
    let personalization: PersonalizationController
    let statistics: UsageStatisticsController
    let onSurface: @MainActor (String?) -> Void

    func noteEligibleSurface(bundleID: String?) {
        onSurface(bundleID)
        personalization.noteEligibleSurface(bundleID: bundleID)
        statistics.noteEligibleSurface(bundleID: bundleID)
    }

    func segment(for context: TypingContext) async -> String? {
        await personalization.segment(for: context)
    }
}

/// The context assembler behind a **liveness gate**.
///
/// Not a delegation for its own sake: it is the one place mid-run coordinator liveness can be enforced
/// without holding the coordinator strongly for the run's duration, and it is enough on its own, because
/// a `nil` context is what skips the focus registration and the caret read and drops the run at phase 1.
@MainActor
private struct LivenessGatedAssembler: ContextAssembling {
    weak var coordinator: AppCoordinator?
    let assembler: ContextAssembling

    func assembledContext() async -> ContextOutcome? {
        guard coordinator != nil else { return nil }
        return await assembler.assembledContext()
    }
}

/// Registering the focused element's selection notification — the `hostEcho` source. Holds the observer
/// directly (it does not reference the coordinator except through its own `[weak self]` callbacks), so
/// no weak dance is needed here.
@MainActor
private struct FocusTrackingAdapter: FocusTracking {
    let observer: AXFocusObserver
    func ensureTrackingFocusedElement() { observer.ensureTrackingFocusedElement() }
}

/// The caret read, filled in with the App's `CaretInfo`. `CaretLocator` is an actor and knows nothing
/// of the coordinator, so this holds it strongly.
@MainActor
private struct CaretReadingAdapter: CaretReading {
    typealias Caret = CaretInfo
    let locator: CaretLocator

    func readCaret() async -> CaretReadout<CaretInfo>? {
        guard let info = await locator.caretInfo() else { return nil }
        return CaretReadout(caret: info, facts: CaretFacts(hasTextToRight: info.hasTextToRight))
    }
}

/// The run's door to the reducer (not reopened). **Weak** coordinator. A deallocated coordinator
/// answers `[]`, which drops the run at phase 1 — the `guard let inference` there returns before
/// anything downstream can run.
@MainActor
private struct ReducerPortAdapter: SuggestionReducing {
    typealias Caret = CaretInfo
    weak var coordinator: AppCoordinator?

    func handle(_ event: Event) -> [Effect] { coordinator?.predictHandle(event) ?? [] }

    func execute(_ effects: [Effect], caret: CaretInfo?) {
        coordinator?.predictExecute(effects, caret: caret)
    }

    func noteContextObtained(_ context: TypingContext, trigger: SuggestionTrigger) {
        coordinator?.predictNoteContextObtained(context, trigger: trigger)
    }
}

/// The one post-predict activity sink, fanned out by the coordinator. **Weak** coordinator.
@MainActor
private struct ActivitySinkAdapter: PredictActivityRecording {
    weak var coordinator: AppCoordinator?
    func recordPredict(_ activity: PredictActivity) { coordinator?.predictRecordActivity(activity) }
}
