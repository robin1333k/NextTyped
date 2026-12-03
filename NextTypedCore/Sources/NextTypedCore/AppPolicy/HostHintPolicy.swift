/// One verified host that works only after the user turns on a setting in that host (a setup hint).
/// Rows enter the table only when a hand check on the real host measured the setting.
public struct HostHint: Equatable, Sendable {
    /// The id the `[hint]: shown host=<id>` log line carries. Never a URL.
    public let id: String
    public let bundleID: String
    /// The page host the web app runs on, or `nil` for a native app.
    public let siteHost: String?
    public let title: String
    /// The menu path and the switches, as the host shows them.
    public let setting: String

    /// Google Docs in Safari: with the screen reader support off the field shares no text; with it on,
    /// but Braille support off, the focused element is still window chrome.
    public static let googleDocsInSafari = HostHint(
        id: "google-docs", bundleID: "com.apple.Safari", siteHost: "docs.google.com",
        title: "Google Docs in Safari",
        setting: "Tools, Accessibility, turn on screen reader support and Braille support")

    public static let all: [HostHint] = [googleDocsInSafari]

    func matches(_ surface: SurfaceIdentity) -> Bool {
        bundleID == surface.bundleID && siteHost == surface.host
    }
}

/// What one predict attempt saw on a surface.
public enum CoverageObservation: Sendable, Equatable {
    /// The host shared no usable text (no value, or a window-chrome element).
    case noText
    /// The host gave a context.
    case working
}

/// Why a read counted as `noText`; the closed token set of `[hint]: no-text-observed reason=`.
public enum NoTextReason: String, Sendable, Equatable {
    /// The host shared no value, or the focused element was window chrome.
    case empty
    /// A text area exists, but too short or with a caret on no screen, so a caret cannot use it.
    case hiddenArea = "hidden-area"
}

/// The observation of one read plus, for `noText`, why.
public struct CoverageRead: Sendable, Equatable {
    public let observation: CoverageObservation
    public let reason: NoTextReason?

    public init(observation: CoverageObservation, reason: NoTextReason?) {
        self.observation = observation
        self.reason = reason
    }
}

/// What the menu must do after an observation.
public enum HostHintChange: Sendable, Equatable {
    case show(HostHint)
    case clear
}

/// Decides when a verified host gets its setup hint: after `attemptsBeforeHint` consecutive `noText`
/// observations on the same surface, once per streak, never for a dismissed app.
public struct HostHintPolicy: Sendable {
    public static let attemptsBeforeHint = 3

    public private(set) var dismissedBundleIDs: Set<String>
    private var surface: SurfaceIdentity?
    private var streak = 0
    private var shown = false

    public init(dismissedBundleIDs: Set<String> = []) {
        self.dismissedBundleIDs = dismissedBundleIDs
    }

    /// Whether a surface of this app can ever get a hint, so the caller reads a page host only for these.
    public static func tracks(bundleID: String) -> Bool {
        HostHint.all.contains { $0.bundleID == bundleID }
    }

    /// A value shorter than this cannot be a document on a hint host. Google Docs with screen reader
    /// support off exposes a hidden text area whose value is two characters long.
    public static let minimumUsableValueLength = 8

    /// The surface a hint row sees. A debug run names one test host (a local fixture page) that stands in
    /// for the row's page host, so the row can be reached without the real site. With no override, or for
    /// any other host or app, the surface is returned unchanged.
    public static func aliased(_ surface: SurfaceIdentity, overrideHost: String?) -> SurfaceIdentity {
        guard let overrideHost, surface.host == overrideHost,
              let row = HostHint.all.first(where: { $0.bundleID == surface.bundleID && $0.siteHost != nil })
        else { return surface }
        return SurfaceIdentity(bundleID: surface.bundleID, host: row.siteHost)
    }

    /// The hint row a surface belongs to, if any.
    public static func hint(for surface: SurfaceIdentity) -> HostHint? {
        HostHint.all.first { $0.matches(surface) }
    }

    /// Whether a read that returned a value counts as text at a caret. Only a surface with a hint row
    /// is judged; every other surface is `working`. A value under `minimumUsableValueLength`, or a
    /// caret rect that touches no screen, is a hidden text area and counts as `noText`.
    public static func classify(valueLength: Int, caret: GeometryRect?, screens: [GeometryRect],
                                on surface: SurfaceIdentity) -> CoverageRead {
        guard hint(for: surface) != nil else { return CoverageRead(observation: .working, reason: nil) }
        let hidden = valueLength < minimumUsableValueLength
            || caret.map { OffscreenCaretPolicy.decide(caret: $0, screens: screens) == .offscreen } == true
        return hidden ? CoverageRead(observation: .noText, reason: .hiddenArea)
                      : CoverageRead(observation: .working, reason: nil)
    }

    public mutating func dismiss(_ hint: HostHint) {
        dismissedBundleIDs.insert(hint.bundleID)
    }

    public mutating func observe(_ observation: CoverageObservation, on surface: SurfaceIdentity) -> HostHintChange? {
        var cleared = false
        if self.surface != surface || observation == .working {
            cleared = shown
            shown = false
            streak = 0
        }
        self.surface = surface
        if observation == .working { return cleared ? .clear : nil }
        streak += 1
        guard streak >= Self.attemptsBeforeHint, !shown,
              let hint = HostHint.all.first(where: { $0.matches(surface) }),
              !dismissedBundleIDs.contains(hint.bundleID) else {
            return cleared ? .clear : nil
        }
        shown = true
        return .show(hint)
    }
}
