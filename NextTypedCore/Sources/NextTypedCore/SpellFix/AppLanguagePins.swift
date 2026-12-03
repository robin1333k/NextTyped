import Foundation

/// An optional language per app, stored as bundle id to base tag. A pinned app reads as that language
/// whatever the recognizer says and whatever the writing-languages list holds, so a user who writes
/// only German in one app gets the German spell checker and language verdict there without detection.
/// A missing app, or a damaged stored entry, falls back to detection. The map holds codes only.
public struct AppLanguagePins: Equatable, Sendable {
    private var tags: [String: String]

    public init() { tags = [:] }

    /// Decodes the stored `[bundle id: language tag]` dictionary. Anything that is not such a
    /// dictionary yields no pins, and an entry with a non-string or empty tag is dropped.
    public init(decoding stored: Any?) {
        var tags: [String: String] = [:]
        if let dict = stored as? [String: Any] {
            for (id, value) in dict where !id.isEmpty {
                guard let raw = value as? String else { continue }
                let base = LanguagePolicy.baseSubtag(raw.trimmingCharacters(in: .whitespaces))
                if !base.isEmpty { tags[id] = base }
            }
        }
        self.tags = tags
    }

    /// The value to persist: bundle id to base tag.
    public var encoded: [String: String] { tags }

    public func pin(for app: String?) -> String? {
        guard let app, !app.isEmpty else { return nil }
        return tags[app]
    }

    /// The tags the Apps pane picker lists: the General writing languages, plus the app's pin when it
    /// has left that list (or the list is empty), so a stored pin is always visible and removable.
    public func pickerChoices(for app: String, writingLanguages: [String]) -> [String] {
        var choices = writingLanguages
        if let pin = pin(for: app), !choices.contains(pin) { choices.append(pin) }
        return choices
    }

    /// `nil` removes the pin ("Detect" in the Apps pane).
    public mutating func set(_ tag: String?, for app: String) {
        if let tag {
            let base = LanguagePolicy.baseSubtag(tag.trimmingCharacters(in: .whitespaces))
            tags[app] = base.isEmpty ? nil : base
        } else {
            tags[app] = nil
        }
    }

    /// What ``effectiveLanguage(app:detected:languages:)`` returns.
    public struct Effective: Equatable, Sendable {
        public let reading: LanguageReading?
        /// The pinned base tag, when the app has a pin.
        public let pinned: String?
        /// The `[gate]: language-pinned` or `[gate]: language-constrained` line, nil when detection
        /// stood unchanged. Codes only.
        public let logLine: String?
    }

    /// The language reading a decision should use for `app`. A pin wins over `detected` and over
    /// `languages`; it reads as sure and as long enough to decide, because the user stated it. Without
    /// a pin the writing-languages list narrows `detected`, as before. The language off switch still
    /// judges the result, so a pin to a switched-off language keeps the ghost off.
    public func effectiveLanguage(app: String?, detected: LanguageReading?,
                                  languages: WritingLanguages) -> Effective {
        if let tag = pin(for: app) {
            let reading = LanguageReading(
                tag: tag, probability: 1, runnerUpProbability: 0,
                letterCount: max(detected?.letterCount ?? 0, LanguagePolicy.minimumLetters))
            return Effective(reading: reading, pinned: tag,
                             logLine: "[gate]: language-pinned app=\(app ?? "") lang=\(tag)")
        }
        let constrained = languages.constrain(detected)
        return Effective(reading: constrained.reading, pinned: nil, logLine: constrained.logLine)
    }
}
