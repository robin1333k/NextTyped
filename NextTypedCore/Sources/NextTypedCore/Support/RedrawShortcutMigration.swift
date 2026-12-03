/// What to do with a stored binding of the retired "Show dismissed suggestion" shortcut. The
/// force-activate shortcut took over its job, so the old slot is gone.
///
/// The App passes the raw stored values (the recorder's own encoding, opaque here) and applies the
/// result once at launch.
public enum RedrawShortcutMigration: Equatable, Sendable {
    /// No binding was stored for the retired slot.
    case nothingStored
    /// Force-activate had no binding: it takes over the stored value.
    case moveToForceActivate(String)
    /// Force-activate already has a binding: the old one is deleted.
    case drop

    public static func plan(retired: String?, forceActivate: String?) -> RedrawShortcutMigration {
        guard let retired, !retired.isEmpty else { return .nothingStored }
        if let forceActivate, !forceActivate.isEmpty { return .drop }
        return .moveToForceActivate(retired)
    }

    /// The `[settings]:` token the App logs once after applying the plan; `nil` when nothing changed.
    public var logToken: String? {
        switch self {
        case .nothingStored: return nil
        case .moveToForceActivate: return "redraw-shortcut moved-to-force-activate"
        case .drop: return "redraw-shortcut dropped reason=force-activate-assigned"
        }
    }
}
