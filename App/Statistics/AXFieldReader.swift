import ApplicationServices
import Foundation
import NextTypedCore

/// The AX reads the retention check needs: which field has focus, how many characters it holds, where the
/// caret is, and a digest of one range. No read stores text in a property. A range read digests the string
/// and drops it. When a field reports no character count, the whole value string is held in a local
/// variable for the length of that one call and then released.
@MainActor
enum AXFieldReader {
    struct Snapshot {
        let element: AXUIElement
        let length: Int
    }

    /// The focused element alone, without reading its content.
    static func focusedElement() -> AXUIElement? {
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(AXUIElementCreateSystemWide(), kAXFocusedUIElementAttribute as CFString, &ref) == .success,
              let ref, CFGetTypeID(ref) == AXUIElementGetTypeID() else { return nil }
        return (ref as! AXUIElement)
    }

    /// The caret offset (UTF-16 units) of `element`, or `nil` when there is a selection or no readable range.
    static func caretOffset(of element: AXUIElement) -> Int? {
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, &ref) == .success,
              let ref, CFGetTypeID(ref) == AXValueGetTypeID() else { return nil }
        var range = CFRange()
        guard AXValueGetValue(ref as! AXValue, .cfRange, &range), range.length == 0 else { return nil }
        return range.location
    }

    /// A digest of the text in the UTF-16 range, or `nil` when the range cannot be read. The string is
    /// dropped before the function returns.
    static func digest(of element: AXUIElement, start: Int, length: Int) -> UInt64? {
        guard start >= 0, length > 0 else { return nil }
        var range = CFRange(location: start, length: length)
        guard let param = AXValueCreate(.cfRange, &range) else { return nil }
        var ref: CFTypeRef?
        if AXUIElementCopyParameterizedAttributeValue(element, kAXStringForRangeParameterizedAttribute as CFString, param, &ref) == .success,
           let text = ref as? String { return RangeDigest.of(text) }
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXValueAttribute as CFString, &value) == .success,
              let whole = value as? String else { return nil }
        let units = Array(whole.utf16)
        guard start + length <= units.count else { return nil }
        return RangeDigest.of(String(decoding: units[start..<start + length], as: UTF16.self))
    }

    /// The focused field and its character count, or `nil` on any AX error or for a secure field.
    static func focused() -> Snapshot? {
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(AXUIElementCreateSystemWide(), kAXFocusedUIElementAttribute as CFString, &ref) == .success,
              let ref, CFGetTypeID(ref) == AXUIElementGetTypeID() else { return nil }
        let element = ref as! AXUIElement
        guard let length = length(of: element) else { return nil }
        return Snapshot(element: element, length: length)
    }

    /// The character count of `element`, or `nil` when it cannot be read or is a secure field.
    static func length(of element: AXUIElement) -> Int? {
        var subrole: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, kAXSubroleAttribute as CFString, &subrole) == .success,
           (subrole as? String) == (kAXSecureTextFieldSubrole as String) { return nil }
        var count: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, kAXNumberOfCharactersAttribute as CFString, &count) == .success,
           let number = count as? NSNumber { return number.intValue }
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXValueAttribute as CFString, &value) == .success,
              let text = value as? String else { return nil }
        return text.count
    }
}
