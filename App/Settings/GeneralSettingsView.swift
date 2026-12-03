import AppKit
import NextTypedCore
import SwiftUI

/// General pane: the everyday switches. Built from the shared style kit (`App/Settings/Kit/`).
///
/// Section plan. Only sections with a built control appear. Controls other tickets add go here:
///
///     Status        Pause, quiet, model unloaded (only while one is active)
///     Completions   Enable completions
///                   Completion length
///                   Suggest spelling fixes
///                   mid-line toggle (later)
///     Languages     English, German, All other languages
///     Languages I write in   the stated list that narrows detection
///     Battery
///     Spelling      English spelling (CT-20)
///     Model         Model (picker), Loaded, Status, Unload from memory, Model files, memory and delete
///     Menu bar      Show menu bar icon (before Startup)
///     Startup       Launch at login
///
/// The pause hotkey lives in Shortcuts with the other keyboard shortcuts.
struct GeneralSettingsView: View {
    @EnvironmentObject private var coordinator: AppCoordinator
    @StateObject private var ticker = MinuteTicker()

    private func languageToggle(_ title: String, _ selector: LanguageSelector) -> some View {
        SettingsToggleRow(
            title: title,
            isOn: Binding(
                get: { coordinator.isLanguageOn(selector) },
                set: { coordinator.setLanguage(selector, on: $0) }))
    }

    private func mechanicalFixToggle(_ title: String, _ subtitle: String, _ rule: MechanicalFixRuleID) -> some View {
        SettingsToggleRow(
            title: title,
            subtitle: subtitle,
            isOn: Binding(
                get: { coordinator.isMechanicalFixOn(rule) },
                set: { coordinator.setMechanicalFix(rule, on: $0) }))
    }

    /// Language tags the picker offers: the Mac's preferred languages, English and German, and every
    /// language the spell checker has installed, minus the ones already listed.
    private var addableLanguages: [String] {
        let listed = Set(coordinator.writingLanguages.tags)
        var seen = Set<String>()
        let candidates = Locale.preferredLanguages + ["en", "de"] + NSSpellChecker.shared.availableLanguages
        return candidates.map { SpellLanguagePolicy.baseTag(of: $0).lowercased() }
            .filter { !listed.contains($0) && seen.insert($0).inserted }
    }

    private func languageName(_ tag: String) -> String {
        Locale.current.localizedString(forLanguageCode: tag) ?? tag
    }

    private var writingLanguagesSection: some View {
        Section {
            ForEach(coordinator.writingLanguages.tags, id: \.self) { tag in
                HStack {
                    Text(languageName(tag))
                    Spacer()
                    Button("Remove") {
                        coordinator.setWritingLanguages(WritingLanguages(
                            tags: coordinator.writingLanguages.tags.filter { $0 != tag }))
                    }
                    .buttonStyle(.borderless)
                }
            }
            Menu("Add language") {
                ForEach(addableLanguages, id: \.self) { tag in
                    Button(languageName(tag)) {
                        coordinator.setWritingLanguages(WritingLanguages(
                            tags: coordinator.writingLanguages.tags + [tag]))
                    }
                }
            }
        } header: {
            Text("Languages I write in")
        } footer: {
            Text("When the list has languages, NextTyped picks among those when it reads what you are writing, "
                 + "so a short German line is not taken for English. Text in another language is handled as before. "
                 + "Empty means NextTyped detects the language on its own. Only language codes are stored.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    var body: some View {
        Form {
            statusSection

            Section {
                // The loop reads `settingsStore.policy` per keystroke, so this takes effect at once.
                // Per-app exceptions live in the Apps pane.
                SettingsToggleRow(
                    title: "Enable completions",
                    subtitle: "When off, NextTyped stays in the menu bar and shows nothing.",
                    isOn: Binding(
                        get: { coordinator.isGloballyEnabled },
                        set: { coordinator.setGloballyEnabled($0) }))

                // Display only: the model already decodes an 8-word clause and this picks how much of it is
                // painted, so a change costs no inference and applies to the ghost on screen.
                Picker("Completion length", selection: Binding(
                    get: { coordinator.completionLength },
                    set: { coordinator.setCompletionLength($0) })) {
                        Text("Short (about 3 words)").tag(CompletionLength.short)
                        Text("Medium (about 5 words)").tag(CompletionLength.medium)
                        Text("Long (about 8 words)").tag(CompletionLength.long)
                        Text("Current word only").tag(CompletionLength.word)
                    }

                // Held in the app shell only: inference starts at once and the ghost paints after the pause.
                Picker("Show suggestions", selection: Binding(
                    get: { coordinator.paintDelayMs },
                    set: { coordinator.setPaintDelayMs($0) })) {
                        Text("Right away").tag(0)
                        Text("After 0.3 s").tag(300)
                        Text("After 0.6 s").tag(600)
                        Text("After 1 s").tag(1000)
                    }

                // Ask-only mode needs a way to ask, so the switch stays disabled until the
                // force-activate shortcut is assigned, like the battery option further down.
                SettingsToggleRow(
                    title: "Suggest only when I ask",
                    subtitle: coordinator.forceActivateShortcutDescription == nil
                        ? "Assign the \"Suggest something here\" shortcut in Settings → Shortcuts first."
                        : "A suggestion appears only when you press the shortcut. Spelling fixes keep working.",
                    isOn: Binding(
                        get: { coordinator.askOnlyModeEnabled },
                        set: { coordinator.setAskOnlyModeEnabled($0) }))
                    .disabled(coordinator.forceActivateShortcutDescription == nil)

                // The gate wraps the whole spell checker and is read per predict, so a flip applies to
                // the next keystroke. Continuation ghosts are not affected.
                SettingsToggleRow(
                    title: "Suggest spelling fixes",
                    subtitle: "Shows a likely correction for the word you are typing. Tab applies it.",
                    isOn: Binding(
                        get: { coordinator.isSpellingFixesEnabled },
                        set: { coordinator.setSpellingFixesEnabled($0) }))
                SettingsToggleRow(
                    title: "Fix commonly confused words",
                    subtitle: "Marks a word like das or their when the sentence reads better with its partner, dass or there. Tab applies it. Uses the model.",
                    isOn: Binding(
                        get: { coordinator.isConfusableFixEnabled },
                        set: { coordinator.setConfusableFixEnabled($0) }))
                SettingsToggleRow(
                    title: "Complete the word I am typing",
                    subtitle: "Off, a suggestion appears only after a space, a new line or punctuation. Spelling fixes still appear.",
                    isOn: Binding(
                        get: { coordinator.isCompleteWithinWordsEnabled },
                        set: { coordinator.setCompleteWithinWordsEnabled($0) }))
                SettingsToggleRow(
                    title: "Pause after many accepts in a row",
                    subtitle: "After 8 Tab accepts with no typing between, the next suggestion waits until you type.",
                    isOn: Binding(
                        get: { coordinator.isAcceptChainBrakeEnabled },
                        set: { coordinator.setAcceptChainBrakeEnabled($0) }))
                SettingsToggleRow(
                    title: "Suggest emoji after a colon",
                    subtitle: "Typing a colon and two letters, like :daumen, offers an emoji. Tab applies it.",
                    isOn: Binding(
                        get: { coordinator.isEmojiSuggestionsEnabled },
                        set: { coordinator.setEmojiSuggestionsEnabled($0) }))
                SettingsToggleRow(
                    title: "Pause inside code",
                    subtitle: "No suggestions while the caret is inside backticks or an open code block. Spelling fixes still show.",
                    isOn: Binding(
                        get: { coordinator.isCodeSpanGateEnabled },
                        set: { coordinator.setCodeSpanGateEnabled($0) }))
            } header: {
                Text("Completions")
            } footer: {
                Text("With a delay set, a suggestion appears only after you stop typing for that long. "
                     + "Spelling fixes and suggestions you request with a shortcut appear at once. "
                     + "A completion is at most this long, and shorter when the model offers less. "
                     + "Tab accepts one word at a time. "
                     + "Current word only finishes the word you are typing and never suggests the next one.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section {
                mechanicalFixToggle("Double spaces", "Two spaces in a row become one.", .doubleSpace)
                mechanicalFixToggle("Repeated words", "The same word twice in a row, like the the, loses the second one.", .repeatedWord)
                mechanicalFixToggle("Space after a period", "A period followed straight by a capitalised word gets a space.", .spaceAfterPeriod)
                mechanicalFixToggle("Capital I", "In English text, a lone i followed by a space becomes I. Off until you turn it on.", .loneI)
                mechanicalFixToggle("Capital after a sentence end", "In English text, a lowercase word after a sentence end gets a capital. Off until you turn it on. Abbreviations like e.g. are left alone.", .sentenceCapital)
            } header: {
                Text("Mechanical fixes")
            } footer: {
                Text("Fixes for typing slips that Slack, web chats and some editors do not correct. "
                     + "They show like a spelling fix and Tab applies them. URLs, file names and abbreviations are left alone.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section {
                // Read per predict, so a flip applies to the next keystroke. Stored as the list of
                // switched-off languages under `disabledLanguages`.
                languageToggle("English", .tag("en"))
                languageToggle("German", .tag("de"))
                languageToggle("All other languages", .allOthers)
            } header: {
                Text("Languages")
            } footer: {
                Text("Short or mixed text always gets suggestions, because the language cannot be told reliably.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            writingLanguagesSection

            Section {
                Picker("Ghost contrast", selection: Binding(
                    get: { coordinator.ghostContrast },
                    set: { coordinator.setGhostContrast($0) })) {
                        Text("Standard").tag(GhostContrast.standard)
                        Text("Higher").tag(GhostContrast.higher)
                    }
                if NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast {
                    Text("macOS Increase Contrast is on, so suggestions use higher contrast.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Picker("Bubble text size", selection: Binding(
                    get: { coordinator.bubbleTextScale },
                    set: { coordinator.setBubbleTextScale($0) })) {
                        Text("Standard").tag(BubbleTextScale.standard)
                        Text("Larger").tag(BubbleTextScale.larger)
                        Text("Largest").tag(BubbleTextScale.largest)
                    }
            } header: {
                Text("Readability")
            } footer: {
                Text("Higher contrast darkens the suggestion in light mode and lightens it in dark mode. The size applies to the suggestion bubble only; text shown inline keeps the font of the app you type in.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section {
                // Post-decode word map (CT-20): the model writes American-leaning English and the
                // map rewrites whole words in the suggestion. The Swiss option replaces the sharp s in German
                // suggestions. Suggestions in any other detected language pass through unchanged. Never touches what you typed.
                Picker("Spelling variant", selection: Binding(
                    get: { coordinator.spellingVariant },
                    set: { coordinator.setSpellingVariant($0) })) {
                        Text("As written by the model").tag(SpellingVariant.off)
                        Text("British (colour, organise)").tag(SpellingVariant.british)
                        Text("Canadian (colour, organize)").tag(SpellingVariant.canadian)
                        Text("German (Switzerland): ss instead of \u{DF}").tag(SpellingVariant.swissGerman)
                    }
            } header: {
                Text("Spelling")
            } footer: {
                Text("British and Canadian rewrite English completions only. German (Switzerland) writes ss for \u{DF} in German completions only. The text you typed is never changed.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section {
                Toggle("Suggest only when I ask while on battery", isOn: Binding(
                    get: { coordinator.batterySuggestOnlyOnDemand },
                    set: { coordinator.setBatterySuggestOnlyOnDemand($0) }))
                    .disabled(coordinator.forceActivateShortcutDescription == nil)
                Toggle("Shorter suggestions on battery", isOn: Binding(
                    get: { coordinator.batteryShorterCompletions },
                    set: { coordinator.setBatteryShorterCompletions($0) }))
            } header: {
                Text("Battery")
            } footer: {
                Text((coordinator.forceActivateShortcutDescription == nil
                      ? "Assign the \"Suggest something here\" shortcut in Settings → Shortcuts first. "
                      : "On battery, a suggestion appears only when you press the shortcut. "
                        + "Spelling fixes keep working. ")
                     + "Shorter suggestions stop after 5 words on battery instead of 8.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section {
                Picker("Model", selection: Binding(
                    get: { coordinator.modelChoice },
                    set: { coordinator.setModelChoice($0) })) {
                        ForEach(ModelChoice.allCases, id: \.self) { Text($0.pickerLabel).tag($0) }
                    }
                SettingsValueRow(title: "Loaded", value: MLXPredictionEngine.displayName)
                LabeledContent("Status") { modelBadge }
                Picker("Unload from memory", selection: Binding(
                    get: { coordinator.modelUnloadSetting },
                    set: { coordinator.setModelUnloadSetting($0) })) {
                        ForEach(ModelUnloadSetting.pickerCases(
                            allowDebugValues: AppSettingsStore.allowsDebugUnloadValues), id: \.self) {
                            Text(Self.label(for: $0)).tag($0)
                        }
                    }
                modelFilesRow
            } header: {
                Text("Model")
            } footer: {
                Text(unloadFooter).font(.caption).foregroundStyle(.secondary)
            }

            Section {
                Toggle("Show menu bar icon", isOn: Binding(
                    get: { coordinator.showMenuBarIcon },
                    set: { coordinator.setShowMenuBarIcon($0) }))
            } header: {
                Text("Menu bar")
            } footer: {
                Text("To get it back, open NextTyped again from Applications.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("Startup") {
                SettingsToggleRow(
                    title: "Launch at login",
                    isOn: Binding(
                        get: { coordinator.launchAtLogin },
                        set: { coordinator.setLaunchAtLogin($0) }))
            }
        }
        .formStyle(.grouped)
        .onAppear { ticker.start(); refreshStorageSummary() }
        .onChange(of: coordinator.modelLoadState) { _, _ in refreshStorageSummary() }
        .onChange(of: coordinator.modelFolder) { _, _ in refreshStorageSummary() }
        .onDisappear { ticker.stop() }
        // Once a second while the pane is on screen; the task ends when the pane goes away.
        .task {
            while !Task.isCancelled {
                footprintBytes = MLXPredictionEngine.physFootprintBytes()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    /// Pause, temporary quiet and the model's memory state, only while one of them is active. The lines
    /// come from `SettingsStatusSummary`; Resume calls the same coordinator paths as the menu.
    @ViewBuilder private var statusSection: some View {
        let lines = coordinator.settingsStatusLines(now: ticker.now)
        if !lines.isEmpty {
            Section {
                ForEach(lines, id: \.text) { line in
                    SettingsStatusRow(
                        symbol: line.action == nil ? "memorychip" : "pause.circle",
                        title: line.text,
                        badge: StatusBadge(kind: line.kind == .attention ? .attention : .off,
                                           label: line.action == .resumeAll ? "Paused" : (line.kind == .attention ? "Quiet" : "Unloaded")),
                        action: line.action.map { action in
                            (title: "Resume", perform: { coordinator.perform(action) })
                        })
                }
            } header: {
                Text("Status")
            }
        }
    }

    private static func label(for setting: ModelUnloadSetting) -> String {
        switch setting {
        case .automatic: "Automatically"
        case .min2: "After 2 minutes idle"
        case .min5: "After 5 minutes idle"
        case .min15: "After 15 minutes idle"
        case .hour1: "After 1 hour idle"
        case .never: "Never"
        case .sec15: "After 15 seconds idle (debug)"
        }
    }

    /// The figures follow the model that loaded (`ShippingModel.memoryFigures`).
    private var unloadFooter: String {
        let figures = ShippingModel.memoryFigures(
            localDirectory: MLXPredictionEngine.localModelDirectoryForThisLaunch(),
            choice: coordinator.modelChoice)
        return ModelChoice.recommendationLine(physicalMemoryBytes: ProcessInfo.processInfo.physicalMemory)
            + " Automatic loads the 4B from ~/Models, then the 2B from ~/Models, and otherwise downloads the 4B. "
            + "Picking a model loads it at once and downloads it when its folder is missing. "
            + "Idle means you have not typed in a field NextTyped completes. "
            + "While loaded, the model uses about \(figures.loaded); unloaded, the app uses about "
            + "\(figures.unloaded), and the model reloads in a few seconds when you type again. "
            + "Automatically unloads 2.5 minutes after you leave the app you were writing in, and when the "
            + "screen locks or the Mac sleeps. When free memory runs low, for example while a game or "
            + "another local AI model runs, the model always unloads and stays out until memory recovers."
    }

    /// The Setup requirement row shows the same state with a Retry button; here it is a badge only.
    private var modelBadge: StatusBadge {
        switch coordinator.modelLoadState {
        case .ready: StatusBadge(kind: .ok, label: "Ready")
        case .loading: StatusBadge(kind: .attention, label: "Loading")
        case .downloading(let fraction):
            StatusBadge(kind: .attention, label: "Downloading \(Int((fraction * 100).rounded()))%")
        case .failed: StatusBadge(kind: .error, label: "Failed")
        case .unloaded: StatusBadge(kind: .off, label: "Unloaded")
        case .heldForMemory: StatusBadge(kind: .off, label: "Unloaded, memory low")
        case .missing: StatusBadge(kind: .attention, label: "Deleted")
        }
    }

    @State private var footprintBytes: Int64? = MLXPredictionEngine.physFootprintBytes()
    @State private var confirmingDelete = false

    /// Size, location and the Finder button for the model folder in use, then the delete row when the
    /// app downloaded the model itself. The summary walks the folder tree, so it is cached in state and
    /// read again only when the pane appears and when the load state or the folder changes (a load or
    /// a delete publishes both through the coordinator). The one-second memory tick never touches it.
    @State private var storageSummary: ModelStorageSummary?

    private func refreshStorageSummary() {
        storageSummary = coordinator.modelStorageSummary()
    }

    @ViewBuilder private var modelFilesRow: some View {
        if let summary = storageSummary {
            modelFilesContent(summary)
        } else {
            Color.clear.frame(height: 0)
                .onAppear { refreshStorageSummary() }
        }
    }

    @ViewBuilder private func modelFilesContent(_ summary: ModelStorageSummary) -> some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Model files")
                Text(summary.location == .missing
                     ? (coordinator.modelLoadState == .missing
                        ? "Deleted. It downloads again when you type."
                        : "Available after the model has loaded")
                     : "\(summary.sizeLabel) on disk")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                if let path = summary.path {
                    Text(path)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                }
            }
            Spacer(minLength: 8)
            Button("Show in Finder") {
                if let path = summary.path { reveal(URL(fileURLWithPath: path, isDirectory: true)) }
            }
            .disabled(summary.path == nil)
        }
        LabeledContent("Memory in use") {
            Text(ModelStorageSummary.memoryLabel(footprintBytes: footprintBytes)).monospacedDigit()
        }
        LabeledContent("Memory tier") { Text(coordinator.residencyState.tierLabel) }
        if summary.isDeletable {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Delete downloaded model")
                    Text("Frees \(summary.sizeLabel). Never a folder you chose yourself.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Button("Delete...", role: .destructive) { confirmingDelete = true }
            }
            .confirmationDialog(
                "Delete the downloaded model?", isPresented: $confirmingDelete, titleVisibility: .visible
            ) {
                Button("Delete \(summary.sizeLabel)", role: .destructive) {
                    coordinator.deleteDownloadedModel()
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This frees \(summary.sizeLabel) in the Hugging Face cache, which other tools may share. The model downloads again the next time NextTyped needs it.")
            }
        }
    }

    /// Selects the folder in its parent, so Finder shows the directory that holds `config.json`.
    private func reveal(_ folder: URL) {
        #if DEBUG
        acLog("[settings]: model folder %@", folder.path)
        #endif
        NSWorkspace.shared.activateFileViewerSelecting([folder])
    }
}
