#if DEBUG
import ApplicationServices
import NextTypedCore
import Foundation

/// It reads a fixed set of candidate AX signals that might reveal a popup the host opened (a
/// completion list, an @-mention list, an AutoFill panel) and logs one line per context read. It
/// changes no behaviour and is compiled out of release builds.
///
/// Privacy: roles, booleans and counts only, never a title or a value.
enum PopupSignalProbe {
    /// The line format is the seam the gate ticket reads. `nil` fields print as `nil`.
    struct Reading: Equatable {
        var expanded: Bool?
        var hasPopup: String?
        var activeDescendant: Bool
        var appMenus: Int
        var appWindows: Int
        var extraWindowRoles: [String]

        func line(elapsedMs: Double) -> String {
            let extra = extraWindowRoles.isEmpty ? "-" : extraWindowRoles.joined(separator: ",")
            return "[popup]: expanded=\(expanded.map { String($0) } ?? "nil") hasPopup=\(hasPopup ?? "nil") "
                + "activeDesc=\(activeDescendant) appMenus=\(appMenus) appWindows=\(appWindows) "
                + "extraWindowRoles=\(extra) ms=\(String(format: "%.2f", elapsedMs))"
        }
    }

    /// Reads the signals from the focused element and its application, logs the line.
    static func logReading(focused: AXUIElement) {
        let start = DispatchTime.now().uptimeNanoseconds
        let reading = read(focused: focused)
        let ms = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
        acLog("%@", reading.line(elapsedMs: ms))
    }

    static func read(focused: AXUIElement) -> Reading {
        var pid: pid_t = 0
        AXUIElementGetPid(focused, &pid)
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.1)

        let expanded = boolean(focused, "AXExpanded")
        // AXPopupValue can hold a control's current value, so only its existence is logged.
        var popupValueRef: CFTypeRef?
        let hasPopupValue = AXUIElementCopyAttributeValue(focused, "AXPopupValue" as CFString, &popupValueRef) == .success
            && popupValueRef != nil
        let hasPopup: String? = string(focused, "AXHasPopup").map { PopupKind.classify($0).rawValue }
            ?? (hasPopupValue ? "value-present" : nil)
        var descRef: CFTypeRef?
        let activeDescendant = AXUIElementCopyAttributeValue(focused, "AXActiveDescendant" as CFString, &descRef) == .success
            && descRef != nil

        let appMenus = elements(app, kAXChildrenAttribute).filter { string($0, kAXRoleAttribute) == "AXMenu" }.count

        let windows = elements(app, kAXWindowsAttribute)
        var focusedWindowRef: CFTypeRef?
        let hasFocusedWindow = AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute as CFString, &focusedWindowRef) == .success
        var extra: [String] = []
        for window in windows {
            if hasFocusedWindow, let focusedWindowRef, CFEqual(window, focusedWindowRef) { continue }
            let role = string(window, kAXRoleAttribute) ?? "?"
            let subrole = string(window, kAXSubroleAttribute) ?? "-"
            extra.append("\(role)/\(subrole)")
        }
        return Reading(expanded: expanded, hasPopup: hasPopup, activeDescendant: activeDescendant,
                       appMenus: appMenus, appWindows: windows.count, extraWindowRoles: extra)
    }

    private static func boolean(_ element: AXUIElement, _ attribute: String) -> Bool? {
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &ref) == .success,
              let ref, CFGetTypeID(ref) == CFBooleanGetTypeID()
        else { return nil }
        return CFBooleanGetValue((ref as! CFBoolean))
    }

    /// A string attribute; a boolean or number attribute reads as its text form so `AXHasPopup` works in
    /// either shape. The caller maps the result to a closed set before logging.
    private static func string(_ element: AXUIElement, _ attribute: String) -> String? {
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &ref) == .success, let ref else { return nil }
        if let s = ref as? String { return s }
        if CFGetTypeID(ref) == CFBooleanGetTypeID() { return CFBooleanGetValue((ref as! CFBoolean)) ? "true" : "false" }
        if let n = ref as? NSNumber { return n.stringValue }
        return nil
    }

    private static func elements(_ element: AXUIElement, _ attribute: String) -> [AXUIElement] {
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &ref) == .success,
              let array = ref as? [CFTypeRef]
        else { return [] }
        return array.compactMap { CFGetTypeID($0) == AXUIElementGetTypeID() ? ($0 as! AXUIElement) : nil }
    }
}
#endif
