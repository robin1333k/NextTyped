import Foundation

/// One-line rendering of the screen-text context for the debug log. A harness scenario reads it back
/// to check what reached the prompt (the positive-control sentence, German characters, scrubbed
/// numbers) without a second copy of the text anywhere else. Release builds never call it.
public enum OCRSampleLine {
    /// Newlines become " ⏎ " and the result is cut to `limit` characters.
    public static func format(_ text: String?, limit: Int) -> String {
        guard let text, !text.isEmpty else { return "" }
        let oneLine = text.split(separator: "\n", omittingEmptySubsequences: false).joined(separator: " ⏎ ")
        return String(oneLine.prefix(limit))
    }
}
