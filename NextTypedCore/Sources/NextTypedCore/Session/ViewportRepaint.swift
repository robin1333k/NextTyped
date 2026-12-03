/// What a scroll or zoom gesture does to the suggestion on screen. Time-free: the App passes in the
/// current presentation and whether the paint delay is still holding it back.
public enum ViewportRepaint {
    public enum IgnoreReason: String, Equatable, Sendable {
        /// No ghost is visible, so there is nothing to move.
        case nothingShown = "nothing-shown"
        /// The paint delay holds the ghost: it is not on screen, and the gesture must not paint it early.
        case paintHeld = "paint-held"
    }

    public enum Verdict: Equatable, Sendable {
        case ignore(IgnoreReason)
        /// Hide the ghost during the gesture and draw the same presentation again at the new geometry.
        case reposition
    }

    public static func verdict(presentation: Presentation, paintHeld: Bool) -> Verdict {
        if paintHeld { return .ignore(.paintHeld) }
        if presentation == .none { return .ignore(.nothingShown) }
        return .reposition
    }
}
