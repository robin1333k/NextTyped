/// Closed set for the value of an element's `AXHasPopup` attribute, so a debug log line can never carry
/// text the host put there (booleans and counts only).
public enum PopupKind: String, Sendable, Equatable, CaseIterable {
    case `true`, `false`, menu, listbox, tree, grid, dialog, other

    /// Maps the raw attribute text. Anything outside the known names becomes `other`.
    public static func classify(_ raw: String) -> PopupKind {
        switch raw.lowercased() {
        case "true", "1": return .true
        case "false", "0": return .false
        case "menu": return .menu
        case "listbox": return .listbox
        case "tree": return .tree
        case "grid": return .grid
        case "dialog": return .dialog
        default: return .other
        }
    }
}
