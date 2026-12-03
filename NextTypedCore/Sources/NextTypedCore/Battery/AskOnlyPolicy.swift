/// Ask-only mode: the user's switch "Suggest only when I ask", on any power source. Like on-demand
/// mode on battery, it only engages while a force-activate shortcut is assigned, because without one
/// the user would have no way left to ask for a suggestion. The stored switch stays as the user set it;
/// clearing the shortcut only makes the mode inactive until a shortcut is assigned again.
public enum AskOnlyPolicy {
    /// Whether the mode is active, and the `reason` token the App prints in its `[ask-only]` line
    /// (`pref-off`, `no-shortcut`, `active`).
    public static func mode(enabled: Bool, forceShortcutAssigned: Bool) -> (active: Bool, reason: String) {
        guard enabled else { return (false, "pref-off") }
        guard forceShortcutAssigned else { return (false, "no-shortcut") }
        return (true, "active")
    }
}
