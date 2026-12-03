import Foundation

/// Why an accept could not be checked.
public enum AcceptLandingUnverifiableReason: String, Sendable, Equatable {
    /// The host exposes no readable text through AX, so there is nothing to compare.
    case noAXText = "no-ax-text"
    /// No host echo arrived before the accept was superseded or the field lost focus.
    case echoTimeout = "echo-timeout"
    /// The accept had no recorded text before the caret, so the expected result is unknown.
    case noPrefix = "no-prefix"
    /// The host text before the caret matches neither the expected result nor a known failure shape,
    /// for example because the user typed or moved the caret in between.
    case diverged = "diverged"
}

/// What the host holds after an accept inserted text.
public enum AcceptLandingOutcome: Sendable, Equatable {
    /// The host text before the caret ends with the text before the accept plus the inserted text.
    case landed
    /// Part or all of the inserted text is missing.
    case missing
    /// One extra space sits between the old text and the inserted text, or after the inserted text.
    case extraSpace
    /// The inserted text appears twice.
    case double
    case unverifiable(AcceptLandingUnverifiableReason)

    /// The payload of the `[accept]:` log line. Counts and kinds only, never the text.
    public var logToken: String {
        switch self {
        case .landed: return "landed"
        case .missing: return "mismatch kind=missing"
        case .extraSpace: return "mismatch kind=extra-space"
        case .double: return "mismatch kind=double"
        case .unverifiable(let reason): return "unverifiable reason=\(reason.rawValue)"
        }
    }
}

/// Compares the host's text before the caret, read after the host echo, with the text an accept meant
/// to put there. It only classifies; nothing repairs a mismatch.
public enum AcceptLandingCheck {
    /// - Parameters:
    ///   - before: the text before the caret as it should have been just before the insert.
    ///   - inserted: the text the accept inserted.
    ///   - hostTextBeforeCaret: the host's text before the caret after the echo, or `nil` when the
    ///     surface exposes no AX text. It may start earlier than `before`, so only the end is compared.
    public static func classify(
        before: String,
        inserted: String,
        hostTextBeforeCaret host: String?
    ) -> AcceptLandingOutcome {
        guard let host else { return .unverifiable(.noAXText) }
        let expected = before + inserted
        if !inserted.isEmpty, host.hasSuffix(expected + inserted) { return .double }
        if host.hasSuffix(expected) { return .landed }
        if host.hasSuffix(expected + " ") || host.hasSuffix(before + " " + inserted) { return .extraSpace }
        if !before.isEmpty, host.hasSuffix(before) { return .missing }
        var kept = inserted.count - 1
        while kept > 0 {
            if host.hasSuffix(before + inserted.prefix(kept)) { return .missing }
            kept -= 1
        }
        return .unverifiable(.diverged)
    }
}
