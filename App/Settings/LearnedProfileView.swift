import NextTypedCore
import SwiftUI

/// "What NextTyped has learned from you": the user can read what an **encrypted**
/// store holds, through the app.
///
/// The alternative was a plaintext file the user could open in any editor (radical transparency, no
/// encryption). This gives both: the profile stays encrypted at rest, and everything in it is legible
/// here — the sentences verbatim, the characteristic terms ranked. Which also means the honesty of the
/// Privacy-pane claims is checkable rather than promised: if a quoted reply or a pasted paragraph ever
/// showed up in this list, the own-inserted capture invariant would be visibly broken.
struct LearnedProfileView: View {
    @EnvironmentObject private var coordinator: AppCoordinator
    let onClose: () -> Void

    @State private var profile: StyleProfile?
    @State private var removalFailed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "text.book.closed")
                    .font(.largeTitle).foregroundStyle(.tint)
                VStack(alignment: .leading, spacing: 2) {
                    Text("What NextTyped has learned").font(.title3.weight(.semibold))
                    Text(subtitle).font(.subheadline).foregroundStyle(.secondary)
                }
            }

            // This list is the transparency promise. Listing sentences that will not survive the quit
            // without saying so breaks it more quietly than not listing them at all, so the warning
            // sits above the content it qualifies.
            if coordinator.learnedProfileIsUnreadable {
                ProfileNotSavingNotice(title: "None of this is being saved")
            }

            if removalFailed {
                Text("That could not be removed. The item is still saved.")
                    .font(.subheadline).foregroundStyle(.orange)
                    .accessibilityIdentifier("learned-removal-failed")
            }

            if let profile, profile.hasLearnedItems {
                content(profile)
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Nothing yet.").fontWeight(.medium)
                    Text("Sentences you type are learned when you move to another field or window, and "
                         + "only from apps where learning is on.")
                    .font(.subheadline).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 20)
            }

            HStack {
                Spacer()
                Button("Done", action: onClose).keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 520, height: 520)
        .task { profile = await coordinator.learnedProfile() }
    }

    private var subtitle: String {
        guard let profile else { return "Reading the encrypted profile…" }
        return "\(profile.exemplars.count) sentences · \(profile.terms.count) words and phrases · \(profile.keptAsWritten.count) kept as written"
    }

    private func content(_ profile: StyleProfile) -> some View {
        List {
            if !profile.exemplars.isEmpty {
                Section("Your sentences") {
                    // Newest first: that is the voice the retrieval weights highest. The index is the
                    // position in the stored list, which `remove` needs.
                    ForEach(Array(profile.exemplars.enumerated().reversed()), id: \.offset) { index, exemplar in
                        row(label: exemplar.text, kind: "sentence", item: .exemplar(index: index, text: exemplar.text)) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(exemplar.text)
                                    .fixedSize(horizontal: false, vertical: true)
                                if let language = exemplar.language {
                                    Text(language).font(.subheadline).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
            }
            if !profile.terms.isEmpty {
                Section("Words and phrases you use") {
                    ForEach(profile.characteristicTerms.prefix(80), id: \.self) { term in
                        row(label: term, kind: "word", item: .term(term)) {
                            Text(term).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            if !profile.keptAsWritten.isEmpty {
                Section("Words you kept as written") {
                    ForEach(profile.keptAsWritten.sorted(), id: \.self) { word in
                        row(label: word, kind: "kept word", item: .keptWord(word)) {
                            Text(word).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .listStyle(.inset)
    }

    private func row<Content: View>(
        label: String, kind: String, item: LearnedItem, @ViewBuilder content: () -> Content
    ) -> some View {
        HStack(alignment: .top) {
            content()
            Spacer(minLength: 8)
            Button {
                Task { await remove(item) }
            } label: {
                Image(systemName: "minus.circle")
            }
            .buttonStyle(.borderless)
            .help("Remove this \(kind)")
            .accessibilityLabel("Remove \(kind) \(label)")
        }
    }

    private func remove(_ item: LearnedItem) async {
        let removed = await coordinator.removeLearnedItem(item)
        removalFailed = !removed
        // Re-read on a failure too: the store is the truth, and a stale row must not stay clickable.
        profile = await coordinator.learnedProfile()
    }
}
