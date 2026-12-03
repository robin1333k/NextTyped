/// The ghost the user dismissed with Esc, kept for a short while so a shortcut or menu item can bring it
/// back. Session-local, never stored.
///
/// The Esc records the ghost with the text around the caret (`fingerprint`) and the time the App passed
/// in. Core has no clock, so every moment arrives as a number of seconds from the App. Typing, a caret
/// move, a click or a focus change ends the memory.
struct DismissedGhostMemory: Sendable {
    /// How long after the Esc a redraw still works.
    static let windowSeconds: Double = 10

    /// The text the ghost stood in: everything before and after the caret.
    struct Fingerprint: Equatable, Sendable {
        let textBeforeCaret: String
        let textAfterCaret: String
    }

    struct Kept: Sendable {
        let acceptance: AcceptanceStateMachine
        let fingerprint: Fingerprint
        /// `nil` when the Esc arrived without a time, which never expires.
        let dismissedAt: Double?
    }

    enum State: Sendable {
        case empty
        case kept(Kept)
        /// A typed letter, a caret move or a click happened after the Esc.
        case textChanged
    }

    private(set) var state: State = .empty

    mutating func keep(_ kept: Kept) { state = .kept(kept) }

    /// Typing, a caret move or a click: the kept ghost no longer fits. Nothing to forget while empty.
    mutating func noteTextChanged() {
        if case .kept = state { state = .textChanged }
    }

    mutating func clear() { state = .empty }

    /// What a redraw at `now` would find in the text `current`.
    enum Verdict: Sendable {
        case redraw(Kept)
        case none(reason: String)
    }

    func verdict(current: Fingerprint?, now: Double) -> Verdict {
        switch state {
        case .empty:
            return .none(reason: "nothing-dismissed")
        case .textChanged:
            return .none(reason: "text-changed")
        case .kept(let kept):
            if let at = kept.dismissedAt, now - at > Self.windowSeconds { return .none(reason: "expired") }
            guard current == kept.fingerprint else { return .none(reason: "text-changed") }
            return .redraw(kept)
        }
    }

    /// Whether a redraw can work now, judged without the text: the menu item's enabled state.
    func isAvailable(now: Double) -> Bool {
        guard case .kept(let kept) = state else { return false }
        if let at = kept.dismissedAt, now - at > Self.windowSeconds { return false }
        return true
    }

    /// Whether an Esc left anything behind, expired or text-changed included. The force-activate press
    /// sends the redraw event then, so the reducer can log why nothing came back.
    var hasMemory: Bool {
        if case .empty = state { return false }
        return true
    }
}
