import AppKit
import NextTypedCore
import SwiftUI

/// Privacy pane: the canonical disclosure home for the context sources and the enable surface for
/// screen-context OCR.
///
/// Two principles shape this screen:
///   - Off by default, granted explicitly. The OCR toggle ships off. Turning it on shows a
///     pre-permission explainer first (what is captured, what is excluded, what is never stored), and
///     only then triggers the OS dialog. A denial reverts the switch, so the UI never claims a
///     capability the OS did not grant.
///   - Disclose the residuals, do not bury them. The scrub chain has real, documented holes (background
///     secure rects, browser-rendered credentials). They sit in a visible "Not guaranteed" fact, never
///     in a collapsed group.
struct PrivacySettingsView: View {
    @EnvironmentObject private var coordinator: AppCoordinator
    @State private var showingExplainer = false
    @State private var showingAppearanceExplainer = false
    @ObservedObject private var updater = UpdateController.shared
    @State private var showingLearned = false
    @State private var confirmingRepairReset = false
    /// Whether the learned profile holds nothing. Starts true so the delete row is never enabled for a
    /// profile that has not been read yet; `refreshProfileState()` corrects it.
    @State private var profileIsEmpty = true
    /// macOS blocks pasteboard reading ("Paste from Other Apps"). Re-read when the pane appears and when
    /// the app becomes active again, which is where the user returns from System Settings.
    @State private var clipboardOSDenied = false

    var body: some View {
        Form {
            Section {
                SettingsStatusRow(
                    symbol: "lock.shield", title: "Everything runs on this Mac",
                    subtitle: "What you type, the apps you use and your screen stay on this Mac. There is no telemetry; "
                        + "the update check below is the only network use.",
                    badge: StatusBadge(kind: .ok, label: "No telemetry"))
            }

            cursorSection
            windowSection
            replySection
            clipboardSection
            screenTextSection
            appearanceSection
            writingStyleSection
            MyDetailsSection()
            NeverSuggestSection()
            updateCheckSection
            deleteSection
        }
        .formStyle(.grouped)
        .task { await refreshProfileState() }
        .onAppear {
            updater.refreshAutomaticChecks()
            clipboardOSDenied = PasteboardReader.accessIsDenied(NSPasteboard.general)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            clipboardOSDenied = PasteboardReader.accessIsDenied(NSPasteboard.general)
        }
        .sheet(isPresented: $showingExplainer) {
            ScreenRecordingExplainer(
                onContinue: {
                    showingExplainer = false
                    coordinator.setScreenOCREnabled(true)
                },
                onCancel: { showingExplainer = false })
        }
        .sheet(isPresented: $showingAppearanceExplainer) {
            AppearanceProbeExplainer(
                onContinue: {
                    showingAppearanceExplainer = false
                    coordinator.setHostAppearanceMatchingEnabled(true)
                },
                onCancel: { showingAppearanceExplainer = false })
        }
        .sheet(isPresented: $showingLearned, onDismiss: { Task { await refreshProfileState() } }) {
            LearnedProfileView(onClose: { showingLearned = false })
                .environmentObject(coordinator)
        }
        .confirmationDialog(Self.resetTitle, isPresented: $confirmingRepairReset, titleVisibility: .visible) {
            Button("Delete and start over", role: .destructive) { resetProfile() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(Self.resetMessage)
        }
    }

    // MARK: One card per source
    //
    // Each source is its own section: the header names the source, the first row is its switch (or its
    // fixed state), and the disclosure facts sit in a "What this reads and keeps" group under it. The
    // facts stay word for word. A non-guarantee is never inside a group..

    private static let keptTransient = "Used for the current completion, then discarded. Never saved, "
        + "never learned from."

    private var cursorSection: some View {
        Section {
            SettingsStatusRow(
                symbol: "text.cursor", title: "Cannot be turned off",
                subtitle: "Completions cannot work without the text you are typing.",
                badge: StatusBadge(kind: .ok, label: "Always on"))
            factsGroup([
                ("Reads", "The text of the field you are typing in, through Accessibility, only while "
                          + "you type. Password and secure fields are never read."),
                ("Kept", Self.keptTransient),
            ])
        } header: {
            Text("Text around your cursor")
        }
    }

    private var windowSection: some View {
        Section {
            SettingsToggleRow(
                title: "Use window text",
                subtitle: "Other text in this window, such as earlier parts of a long document.",
                isOn: Binding(
                    get: { coordinator.isWindowContextEnabled },
                    set: { coordinator.setWindowContextEnabled($0) }))
            factsGroup([
                ("Reads", "Other text in the same window, such as the earlier part of a long document, "
                          + "through Accessibility, only while you type."),
                ("Kept", Self.keptTransient),
            ])
        } header: {
            Text("Visible text in the current window")
        }
    }

    private var replySection: some View {
        Section {
            SettingsToggleRow(
                title: "Use reply context",
                subtitle: "On chat surfaces, the other person's last message. Your own messages are never used.",
                isOn: Binding(
                    get: { coordinator.isReplyContextEnabled },
                    set: { coordinator.setReplyContextEnabled($0) }))
            factsGroup([
                ("Reads", "On chat surfaces, the other person's last message, through Accessibility, "
                          + "only while you type. Your own messages are never fed back."),
                ("Kept", Self.keptTransient),
            ])
        } header: {
            Text("The message you are replying to")
        }
    }

    private var clipboardState: ClipboardRowState {
        ClipboardRowState.resolve(enabled: coordinator.isClipboardContextEnabled, osDenied: clipboardOSDenied)
    }

    private var clipboardSection: some View {
        Section {
            HStack(alignment: .top) {
                SettingsToggleRow(
                    title: "Use what I copied as context",
                    subtitle: "Off by default. Text you copied a moment ago can help the next words fit.",
                    isOn: Binding(
                        get: { coordinator.isClipboardContextEnabled },
                        set: { coordinator.setClipboardContextEnabled($0) }))
                switch clipboardState {
                case .off: StatusBadge(kind: .off, label: "Off")
                case .on: StatusBadge(kind: .ok, label: "On")
                case .blockedByOS: StatusBadge(kind: .attention, label: "Blocked by macOS")
                }
            }
            if clipboardState == .blockedByOS {
                SettingsNotice(
                    kind: .attention, title: "macOS blocks clipboard reading for NextTyped",
                    message: "The switch is on, but nothing is read. Allow NextTyped under Paste from Other "
                             + "Apps in System Settings, in the Privacy & Security section.") {
                    Button("Open Settings") { Permissions.openSettings(for: .pasteboard) }
                }
            }
            factsGroup(ClipboardRowState.disclosure)
        } header: {
            Text("What you copied")
        }
    }

    private var screenTextSection: some View {
        Section {
            HStack(alignment: .top) {
                SettingsToggleRow(
                    title: "Read on-screen text",
                    subtitle: "Off by default. macOS asks for Screen Recording permission when you turn it on.",
                    isOn: Binding(
                        get: { coordinator.isScreenOCREnabled },
                        set: { wantsOn in
                            // The explainer comes before the OS dialog: the user should know what they are
                            // granting while they still have a choice about it.
                            if wantsOn { showingExplainer = true } else { coordinator.setScreenOCREnabled(false) }
                        }))
                if coordinator.screenOCRNeedsPermission { screenTextBadge }
            }

            if coordinator.screenOCRNeedsPermission {
                // macOS reports a first grant only after a relaunch, so "granted but still off" is a real,
                // expected state. The notice says so instead of looking broken.
                SettingsNotice(
                    kind: .attention, title: "Waiting for Screen Recording permission",
                    message: "The switch shows off because nothing is read yet. Allow NextTyped under Screen "
                             + "Recording in System Settings, then quit and reopen it.") {
                    Button("Open Settings") { Permissions.openSettings(for: .screenRecording) }
                    Button("Turn off") { coordinator.setScreenOCREnabled(false) }
                }
            }

            // The residual stays visible, outside the group.
            SettingsFacts(rows: [
                ("Not guaranteed", "Passwords or codes rendered inside a browser tab, or in a background "
                                   + "window, may not be detectable."),
            ])

            factsGroup([
                ("Reads", "Text you can see on screen, such as a reference document in another window or "
                          + "an app that does not expose its text to Accessibility, like Mail's message "
                          + "body. Needs the Screen Recording permission."),
                ("Never captured", "Password managers and banking apps. Capture stops while a password "
                                   + "field is focused and while the screen is locked or asleep. Card "
                                   + "numbers, IBANs, one-time codes, passwords typed after \"password:\" or "
                                   + "\"token=\", private keys, API keys from well-known services, login "
                                   + "tokens (JWTs) and passwords inside links are removed from recognised text. "
                                   + "With \"Complete in\" set to \"Every app\", an app you switched off in the Apps pane is "
                                   + "never read or captured. With \"Only apps I turn on\", only apps you switched on "
                                   + "are read or captured. Apps the Apps pane shows as \"Off, blocklisted\", such as Terminal, are "
                                   + "read with \"Every app\" unless you switch them off."),
                ("Kept", "Recognised on this Mac and used for the current completion only. Never saved to "
                         + "disk, never leaves your Mac."),
            ])
        } header: {
            Text("Screen text (OCR)")
        }
    }

    // MARK: Ghost appearance

    private var appearanceSection: some View {
        Section {
            HStack(alignment: .top) {
                SettingsToggleRow(
                    title: "Match the ghost to the app",
                    subtitle: "Off by default. Uses the colours and text size next to your cursor so the ghost "
                        + "stays readable on dark editors and light pages. Needs Screen Recording permission.",
                    isOn: Binding(
                        get: { coordinator.isHostAppearanceEnabled },
                        set: { wantsOn in
                            if !wantsOn { coordinator.setHostAppearanceMatchingEnabled(false) }
                            else if Permissions.hasScreenRecording { coordinator.setHostAppearanceMatchingEnabled(true) }
                            else { showingAppearanceExplainer = true }
                        }))
                appearanceBadge
            }
            if coordinator.hostAppearanceNeedsPermission {
                SettingsNotice(
                    kind: .attention, title: "Waiting for Screen Recording permission",
                    message: "The switch shows off because nothing is measured yet. Allow NextTyped under "
                             + "Screen Recording in System Settings, then quit and reopen it.") {
                    Button("Open Settings") { Permissions.openSettings(for: .screenRecording) }
                    Button("Turn off") { coordinator.setHostAppearanceMatchingEnabled(false) }
                }
            }
            factsGroup([
                ("Reads", "A small strip of pixels left of your cursor, only after a suggestion is due in a "
                          + "field. Never in password fields. NextTyped's own windows are left out. macOS "
                          + "shows its screen recording indicator while it measures."),
                ("Kept", "The picture is reduced to two colours and a text height in memory and dropped at "
                         + "once. Only those numbers are kept, until you leave the field. Never saved to "
                         + "disk, never used as context for the model, never leaves your Mac."),
            ])
        } header: {
            Text("Ghost appearance")
        }
    }

    private var appearanceBadge: StatusBadge {
        if coordinator.hostAppearanceNeedsPermission { return StatusBadge(kind: .attention, label: "Waiting for permission") }
        if coordinator.isHostAppearanceEnabled { return StatusBadge(kind: .ok, label: "On") }
        return StatusBadge(kind: .off, label: "Off")
    }

    private var screenTextBadge: StatusBadge {
        if coordinator.screenOCRNeedsPermission { return StatusBadge(kind: .attention, label: "Waiting for permission") }
        if coordinator.isScreenOCREnabled { return StatusBadge(kind: .ok, label: "On") }
        return StatusBadge(kind: .off, label: "Off")
    }

    // MARK: Update check

    /// The update check is the one network use the app has. It reads nothing from the Mac, so it sits
    /// beside the context sources as a disclosure, not a switch.
    private var updateCheckSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 8) {
                SettingsStatusRow(
                    symbol: "arrow.triangle.2.circlepath", title: "Update check",
                    badge: updater.automaticChecks
                        ? StatusBadge(kind: .ok, label: "Automatic")
                        : StatusBadge(kind: .off, label: "Manual only"))
                SettingsFacts(rows: Self.updateCheckFacts)
            }
            .padding(.vertical, 2)
        } header: {
            Text("Updates")
        }
    }

    static let updateCheckFacts: [(label: String, text: String)] = [
        ("Reads", "Nothing on this Mac. Not your text, your apps or your files."),
        ("Sends", "One request for the update list. The server sees your IP address and the app version, "
                  + "nothing else. It happens once a day while automatic checks are on, and each time you "
                  + "choose Check for Updates. Switch it in Settings → About."),
    ]

    // MARK: Writing style

    private var writingStyleSection: some View {
        Section {
            HStack(alignment: .top) {
                SettingsToggleRow(
                    title: "Learn my writing style",
                    subtitle: "Off by default.",
                    isOn: Binding(
                        get: { coordinator.isPersonalizationEnabled },
                        set: { coordinator.setPersonalizationEnabled($0) }))
                if coordinator.isPersonalizationEnabled {
                    StatusBadge(kind: .attention, label: "Experimental")
                }
            }

            if coordinator.learnedProfileIsUnreadable {
                ProfileNotSavingNotice(title: "Nothing is being saved") {
                    Button("Delete and start over", role: .destructive) { confirmingRepairReset = true }
                }
            }

            LabeledContent("What was learned") {
                Button("Show what was learned…") { showingLearned = true }
            }

            factsGroup([
                ("Learns", "Only text you typed or accepted in this app's completions. Pasted text, "
                           + "quoted replies and anything already in a document are never learned, "
                           + "because they never pass through the keyboard. Password and secure fields "
                           + "are excluded. You can turn learning off per app in the Apps pane."),
                ("Stored", "Encrypted on this Mac, in your own Application Support folder. Never sent "
                           + "anywhere, never used to train a model. It is only quoted back to the "
                           + "local model as context. Deleting it removes the file and its key."),
            ])

            DisclosureGroup("How this works") {
                // The honest reason this ships off: the privacy question is settled, the quality
                // question is not measured yet.
                Text("NextTyped can learn how you write, from a few of your own sentences and the "
                     + "words you use often, and use them as context so completions sound like you. It "
                     + "ships off because it is still being measured. Until it demonstrably improves "
                     + "completions, it is not worth the context it takes up.")
                .font(.subheadline).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }
            .disclosureGroupStyle(WholeRowDisclosureStyle())
        } header: {
            Text("Writing style")
        }
        .onChange(of: coordinator.isPersonalizationEnabled) { _, _ in
            Task { await refreshProfileState() }
        }
    }

    /// The destructive action sits in a section of its own, apart from the switches above it.
    private var deleteSection: some View {
        Section {
            SettingsDestructiveRow(
                title: "Delete learned profile",
                // A profile file on disk counts as present, readable or not: deleting it is the repair.
                isEnabled: ProfileDeleteRowPolicy.isEnabled(
                    profileIsEmpty: profileIsEmpty,
                    unreadableLatched: coordinator.learnedProfileIsUnreadable,
                    fileExists: coordinator.learnedProfileFileExists()
                        || coordinator.storedDetailsFileExists() || !coordinator.myDetails.isEmpty),
                confirmTitle: Self.resetTitle,
                confirmMessage: Self.resetMessage,
                action: resetProfile)
        } header: {
            Text("Delete")
        } footer: {
            Text("Removes the encrypted writing-style profile, your details and their key.")
        }
    }

    private func factsGroup(_ rows: [(label: String, text: String)]) -> some View {
        DisclosureGroup("What this reads and keeps") {
            SettingsFacts(rows: rows)
                .padding(.top, 4)
        }
        .disclosureGroupStyle(WholeRowDisclosureStyle())
    }

    private static let resetTitle = "Delete everything NextTyped has learned about your writing?"
    private static let resetMessage = "The encrypted profile, your details and their key are removed. "
        + "NextTyped starts learning again from scratch if the setting stays on."

    private func resetProfile() {
        Task {
            await coordinator.resetLearnedProfile()
            await refreshProfileState()
        }
    }

    private func refreshProfileState() async {
        profileIsEmpty = await coordinator.learnedProfile().isEmpty
    }
}

/// The pre-permission explainer. macOS gives one blunt Screen Recording prompt with no room to
/// explain; this sheet is where the user finds out what is captured and what protects them, *before*
/// that dialog appears — and where "No thanks" costs nothing.
struct ScreenRecordingExplainer: View {
    let onContinue: () -> Void
    let onCancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 10) {
                Image(systemName: "rectangle.on.rectangle.angled")
                    .font(.largeTitle).foregroundStyle(.tint)
                Text("Use on-screen text as context").font(.title3.weight(.semibold))
            }

            VStack(alignment: .leading, spacing: 10) {
                bullet("macOS will ask for Screen Recording permission. NextTyped uses it to read "
                       + "text that's already visible on your screen.")
                bullet("Text is recognised on your Mac, used for the current completion, and discarded. "
                       + "It is never saved to disk, never learned from, and never sent anywhere.")
                bullet("Password managers and banking apps are never captured. Capture stops while a "
                       + "password field is focused, and while the screen is locked or asleep.")
                bullet("Card numbers, IBANs, one-time codes, password and token values after a label like "
                       + "\"password:\", private keys, API keys from well-known services, login tokens "
                       + "(JWTs) and passwords inside links are stripped from recognised text.")
                bullet("You can turn this off at any time, and exclude individual apps in the Apps pane.")
            }

            HStack {
                Spacer()
                Button("Not now", action: onCancel)
                Button("Continue", action: onContinue).keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 460)
    }

    private func bullet(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text("•").foregroundStyle(.secondary)
            Text(text).font(.subheadline).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Shown before the Screen Recording prompt for appearance matching, so the user knows what the
/// permission is for while declining still costs nothing.
struct AppearanceProbeExplainer: View {
    let onContinue: () -> Void
    let onCancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 10) {
                Image(systemName: "paintpalette").font(.largeTitle).foregroundStyle(.tint)
                Text("Match the ghost to the app").font(.title3.weight(.semibold))
            }
            VStack(alignment: .leading, spacing: 10) {
                line("macOS will ask for Screen Recording permission. NextTyped uses it to look at a small "
                     + "strip of pixels next to your cursor.")
                line("It reads the background colour, the text colour and the text height, then drops the "
                     + "picture. Nothing is saved, used as context or sent anywhere.")
                line("It does not run in password fields, and NextTyped's own windows are left out.")
                line("You can turn this off at any time.")
            }
            HStack {
                Spacer()
                Button("Not now", action: onCancel)
                Button("Continue", action: onContinue).keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 460)
    }

    private func line(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text("•").foregroundStyle(.secondary)
            Text(text).font(.subheadline).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// The one place the RAM-only stall is worded, shown by both the Privacy pane and the transparency view.
///
/// It exists as one type because the sentence is a promise ("we are not saving this"), and two
/// hand-written copies of a promise drift apart. It states a consequence, never a cause: from inside the
/// app the cause is unknowable (a keychain still locked at login, a restored backup, a re-signed binary)
/// and the repair is the same either way.
struct ProfileNotSavingNotice<Action: View>: View {
    /// The lead line, which differs by surface: a settings row states the condition, the transparency
    /// view has to say it about the list right underneath it.
    let title: String
    @ViewBuilder let action: Action

    var body: some View {
        SettingsNotice(
            kind: .attention, title: title,
            message: "The profile stored on this Mac can't be read, so NextTyped is keeping what it "
                + "learns in memory only. It will be gone when you quit. Deleting the profile starts a "
                + "fresh one that saves normally.") { action }
    }
}

extension ProfileNotSavingNotice where Action == EmptyView {
    init(title: String) {
        self.init(title: title, action: { EmptyView() })
    }
}

/// "My details" section: the five values offered as a ghost after a cue such as "my email is".
/// Stored and sealed by the coordinator; this view keeps an unsaved draft and nothing else.
struct MyDetailsSection: View {
    @EnvironmentObject private var coordinator: AppCoordinator
    @State private var draft = MyDetails()
    @State private var failure: String?

    var body: some View {
        Section {
            if coordinator.myDetailsUnreadable {
                SettingsNotice(
                    kind: .attention, title: "Your stored details can't be read",
                    message: "The file stays as it is and nothing is saved over it. "
                        + "\"Delete learned profile\" below removes them so you can enter them again.")
            }
            TextField("Name", text: $draft.name, prompt: Text("Your name"))
            TextField("Email", text: $draft.email, prompt: Text(verbatim: "you@example.com"))
            TextField("Phone", text: $draft.phone, prompt: Text("Your phone number"))
            TextField("Postal address", text: $draft.postalAddress, prompt: Text("Street, town"),
                      axis: .vertical)
                .lineLimit(1...3)
            TextField("Sign-off line", text: $draft.signOff, prompt: Text("The name under \"Best regards,\""))
            HStack {
                if let failure {
                    Text(failure).foregroundStyle(.red).font(.subheadline)
                }
                Spacer()
                Button("Revert") { draft = coordinator.myDetails; failure = nil }
                    .disabled(draft == coordinator.myDetails)
                Button("Save", action: save)
                    .disabled(draft == coordinator.myDetails || coordinator.myDetailsUnreadable)
            }
        } header: {
            Text("My details")
        } footer: {
            Text("After a phrase like \"my email is\" or \"Best regards,\" NextTyped suggests the detail "
                 + "you entered here, without the model. The suggestion is on screen like any other, so a "
                 + "screen share or a recording shows it. Stored encrypted on this Mac, never learned and "
                 + "never sent. \"Delete learned profile\" removes them.")
        }
        .onAppear { draft = coordinator.myDetails }
        .onChange(of: coordinator.myDetails) { _, stored in draft = stored }
    }

    private func save() {
        let value = draft
        Task {
            switch await coordinator.saveMyDetails(value) {
            case .saved: failure = nil
            case .unreadable: failure = "Not saved: the stored details can't be read."
            case .notSaved: failure = "Not saved. Try again."
            }
        }
    }
}

/// "Never suggest" section: words and phrases that are cut out of every ghost. Parsing and limits are
/// `BlockedWordList` (Core); this view adds none of its own.
private struct NeverSuggestSection: View {
    @EnvironmentObject private var coordinator: AppCoordinator
    @State private var input = ""
    @State private var error: String?

    var body: some View {
        Section {
            ForEach(coordinator.blockedWords, id: \.self) { entry in
                HStack {
                    Text(entry)
                    Spacer()
                    Button {
                        coordinator.removeBlockedWord(entry)
                    } label: {
                        Image(systemName: "minus.circle")
                    }
                    .buttonStyle(.borderless)
                    .help("Remove \(entry)")
                    .accessibilityLabel("Remove \(entry)")
                }
            }
            if coordinator.blockedWords.isEmpty {
                Text("No words or phrases.").foregroundStyle(.secondary)
            }
            HStack {
                TextField("Add word or phrase", text: $input, prompt: Text("A word or a short phrase"))
                    .labelsHidden()
                    .onSubmit(add)
                    .onChange(of: input) { _, _ in error = nil }
                Button("Add", action: add)
                    .disabled(input.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            if let error {
                Text(error).foregroundStyle(.red).font(.subheadline)
            }
            Button("Remove all", role: .destructive) { coordinator.removeAllBlockedWords() }
                .disabled(coordinator.blockedWords.isEmpty)
        } header: {
            Text("Never suggest")
        } footer: {
            Text("A suggestion is cut before any word or phrase listed here, ignoring case. Whole words only. "
                 + "The list stays on this Mac, is never learned from, and \"Delete learned profile\" leaves it alone. "
                 + "Only \"Remove all\" clears it.")
        }
    }

    private func add() {
        switch coordinator.addBlockedWord(input) {
        case .success: input = ""; error = nil
        case .failure(let failure): error = failure.message
        }
    }
}
