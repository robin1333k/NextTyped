import Foundation

/// Splits a field value at a caret that Accessibility reports as a UTF-16 offset.
///
/// Counting Swift `Character`s instead of UTF-16 units cuts too far right whenever an emoji or other
/// non-BMP scalar sits before the caret, because one `Character` can be two UTF-16 units. The cut
/// here is the same one a UTF-16 slice makes, so every reader of the caret agrees on the text.
public enum UTF16Split {
    public struct Parts: Equatable, Sendable {
        public let before: String
        public let after: String
        /// The UTF-16 offset the cut really used, after clamping into the value and moving off the
        /// middle of a surrogate pair.
        public let offset: Int
    }

    /// `offset` is clamped to `0...value.utf16.count`. An offset inside a surrogate pair moves back
    /// to the start of that scalar, so neither half holds a lone surrogate. A cut between the
    /// scalars of one grapheme (a base letter and its combining mark) is kept, because the host
    /// put its caret there.
    public static func split(_ value: String, atUTF16Offset offset: Int) -> Parts {
        let units = value.utf16
        var clamped = max(0, min(offset, units.count))
        var index = units.index(units.startIndex, offsetBy: clamped)
        if index.samePosition(in: value.unicodeScalars) == nil {
            clamped -= 1
            index = units.index(units.startIndex, offsetBy: clamped)
        }
        return Parts(before: String(value[..<index]), after: String(value[index...]), offset: clamped)
    }
}
