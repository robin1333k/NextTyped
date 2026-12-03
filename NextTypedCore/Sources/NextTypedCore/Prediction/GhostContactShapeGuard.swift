import Foundation

/// Output filter against invented contact details. A base model completing "Bitte schreib an" will
/// happily write an address, IBAN, phone number, URL or key-like string that nothing in the document
/// supports. Accepting one inserts a fabricated identifier the user may not notice.
///
/// A ghost is dropped when it holds one of these shapes and the support text does not contain the
/// same string. The support text is the prefix, the text after the caret and the front's context
/// segments, the same set `UnsupportedNumberGuard` uses. A shape that straddles the caret (prefix
/// ends in `anna@exa`, ghost starts `mple.com`) is judged as a whole.
///
/// Shapes: `url` (a `scheme://` run; trailing `.,;:!?` is sentence punctuation and is not part of it), `email`, `iban`, `phone` (a `+` or `00` or a leading-zero area
/// code, at least 8 digits; dates do not match), `token` (a run of 20 or more letters and digits that holds a digit).
public enum GhostContactShapeGuard {
    public enum Kind: String, Equatable, Sendable {
        case url, email, iban, phone, token
    }

    public struct Verdict: Equatable, Sendable {
        /// The continuation to use: unchanged, or `""` when a shape was found.
        public var text: String
        /// `nil` when nothing was changed. Logged as `[gate]: ghost-contact-shape kind=<kind>`.
        public var kind: Kind?
        /// Length of the dropped ghost, for the log. Never the text.
        public var length: Int

        public init(text: String, kind: Kind? = nil, length: Int = 0) {
            self.text = text
            self.kind = kind
            self.length = length
        }
    }

    private static let patterns: [(Kind, NSRegularExpression)] = {
        let sources: [(Kind, String)] = [
            (.url, #"[A-Za-z][A-Za-z0-9+.\-]*://[^\s"<>)]+"#),
            (.email, #"[\p{L}\p{N}._%+\-]+@[\p{L}\p{N}\-]+(?:\.[\p{L}\p{N}\-]+)*\.[A-Za-z]{2,}"#),
            (.iban, #"\b[A-Z]{2}\d{2}(?:\s?[A-Z0-9]{4}){2,7}(?:\s?[A-Z0-9]{1,3})?\b"#),
            (.phone, #"(?<![\d.\-/])(?:(?:\+|00)\d|\(?0\d{2,5}\)?)[\d\s()./\-]{6,}\d"#),
            (.token, #"[A-Za-z0-9]{20,}"#),
        ]
        return sources.compactMap { kind, source in
            (try? NSRegularExpression(pattern: source)).map { (kind, $0) }
        }
    }()

    public static func apply(to continuation: String, textBeforeCaret: String,
                             textAfterCaret: String = "", supportingText: [String] = []) -> Verdict {
        guard !continuation.isEmpty else { return Verdict(text: continuation) }

        // The unbroken fragment already typed, so a shape that straddles the caret is judged whole.
        let tail = String(textBeforeCaret.reversed().prefix { !$0.isWhitespace }.reversed())
        let whole = tail + continuation
        let wholeNS = whole as NSString
        let tailLength = (tail as NSString).length
        let support = ([textBeforeCaret, textAfterCaret] + supportingText).joined(separator: "\n")
        let squashedSupport = squash(support)

        for (kind, regex) in patterns {
            for match in regex.matches(in: whole, range: NSRange(location: 0, length: wholeNS.length)) {
                guard match.range.location + match.range.length > tailLength else { continue }
                var found = wholeNS.substring(with: match.range)
                // Sentence punctuation after a URL is not part of it.
                if kind == .url { found = trimmingTrailingPunctuation(found) }
                if kind == .phone, !isPhone(found) { continue }
                // A run of letters only is a long compound word, not a key.
                if kind == .token, !found.contains(where: \.isNumber) { continue }
                let present = kind == .iban || kind == .phone
                    ? squashedSupport.contains(squash(found))
                    : support.range(of: found, options: .caseInsensitive) != nil
                if !present {
                    return Verdict(text: "", kind: kind, length: continuation.count)
                }
            }
        }
        return Verdict(text: continuation)
    }

    private static func trimmingTrailingPunctuation(_ url: String) -> String {
        var trimmed = Substring(url)
        while let last = trimmed.last, ".,;:!?".contains(last) { trimmed = trimmed.dropLast() }
        return String(trimmed)
    }

    private static func squash(_ text: String) -> String {
        text.lowercased().filter { $0.isLetter || $0.isNumber }
    }

    /// At least 8 digits and not a date.
    private static func isPhone(_ text: String) -> Bool {
        text.filter(\.isNumber).count >= 8
    }
}
