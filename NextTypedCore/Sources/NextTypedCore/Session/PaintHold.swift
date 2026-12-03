/// The `paintDelayMs` setting and the decision it drives: whether a freshly decided ghost paints now,
/// waits for the user to pause, or never paints. Time-free: the App passes in how long ago the last key
/// was, and owns the clock and the task.
public enum PaintDelay {
    /// The picker's steps in milliseconds. Zero is Off, the default: the ghost paints as soon as it is decided.
    public static let steps = [0, 300, 600, 1000]

    /// `stored` is the raw `defaults` value, `nil` when the key is absent. Anything that is not a step reads as Off.
    public static func milliseconds(stored: Int?) -> Int {
        guard let stored, steps.contains(stored) else { return 0 }
        return stored
    }
}

/// Why a held paint never happened. The raw value is the `[gate]: paint-dropped reason=` token.
public enum PaintDropReason: String, Equatable, Sendable {
    /// A newer ghost took the place of the held one.
    case stale
    /// The ghost was hidden meanwhile: a caret move, Esc, or a type-along that ran past the buffer.
    case hidden
}

public enum PaintHoldVerdict: Equatable, Sendable {
    case paintNow
    /// Hold the paint and ask again after this many milliseconds.
    case wait(milliseconds: Int)
    /// The ghost was hidden meanwhile; the paint never happens.
    case dropHidden
}

public enum PaintHold {
    /// - Parameters:
    ///   - delayMs: the stored delay, 0 when Off.
    ///   - msSinceLastKey: milliseconds since the user last typed; `nil` when no key was seen.
    ///   - presentation: what the reducer currently wants on screen.
    public static func verdict(delayMs: Int, msSinceLastKey: Int?,
                               presentation: Presentation) -> PaintHoldVerdict {
        guard delayMs > 0 else { return .paintNow }
        switch presentation {
        case .none: return .dropHidden
        // The spelling correction is never held.
        case .correction: return .paintNow
        case .continuation:
            guard let since = msSinceLastKey, since < delayMs else { return .paintNow }
            return .wait(milliseconds: delayMs - since)
        }
    }
}
