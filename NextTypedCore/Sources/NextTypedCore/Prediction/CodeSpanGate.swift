/// Where the caret sits relative to Markdown code: inside an inline span, inside a fenced block, or in
/// ordinary prose.
public enum CodeSpanVerdict: Sendable, Equatable {
    public enum Kind: String, Sendable, Equatable {
        case inline
        case fence
    }

    case inCode(Kind)
    case notInCode
}

/// Decides from the text before the caret whether the caret is inside Markdown code, where a prose
/// continuation reads as noise (a cold-start gate beside `RunningThoughtGate`). Pure text, one pass, no
/// syntax tree.
///
/// Rules, matching what the user sees in a rendered note or chat:
///
/// - **Fence.** A line of at least three backticks or tildes, indented by at most three spaces, opens a
///   fence. A later line of the same character, at least as long and followed only by whitespace, closes
///   it. A fence that never closes stays open to the end of the text. The fence line the caret is on
///   counts as open (its info string is the caret's business) or closed, by the same rule.
/// - **Inline span.** A run of N backticks opens a span that the next run of exactly N backticks closes,
///   so double backticks can hold a single one. Spans may cross lines inside a paragraph.
/// - **Paragraph.** A blank line ends a paragraph, so an unmatched backtick silences the rest of its own
///   paragraph and nothing after it. An opening fence also ends the paragraph before it.
/// - **Escapes.** A backslash before a backtick outside a span makes that backtick literal. Inside a
///   span a backslash is literal, as in Markdown.
///
/// Limits: indented code blocks, HTML blocks and spans, and backticks inside a link destination are not
/// recognised, and a backtick run in a fence info string is not rejected as CommonMark does.
public enum CodeSpanGate {
    public static func verdict(textBeforeCaret text: String) -> CodeSpanVerdict {
        var fence: (char: Character, length: Int)?
        var openSpanLength: Int?

        for line in text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            if let open = fence {
                if isClosingFence(line, matching: open) { fence = nil }
                continue
            }
            if let opened = openingFence(line) {
                fence = opened
                openSpanLength = nil
                continue
            }
            if line.allSatisfy(\.isWhitespace) {
                openSpanLength = nil
                continue
            }
            scanInline(line, openSpanLength: &openSpanLength)
        }

        if fence != nil { return .inCode(.fence) }
        if openSpanLength != nil { return .inCode(.inline) }
        return .notInCode
    }

    private static func fenceRun(in line: Substring) -> (char: Character, length: Int, rest: Substring)? {
        var body = line
        var indent = 0
        while body.first == " ", indent < 3 {
            body = body.dropFirst()
            indent += 1
        }
        guard let first = body.first, first == "`" || first == "~" else { return nil }
        let run = body.prefix(while: { $0 == first })
        guard run.count >= 3 else { return nil }
        return (first, run.count, body.dropFirst(run.count))
    }

    private static func openingFence(_ line: Substring) -> (char: Character, length: Int)? {
        guard let run = fenceRun(in: line) else { return nil }
        return (run.char, run.length)
    }

    private static func isClosingFence(_ line: Substring, matching open: (char: Character, length: Int)) -> Bool {
        guard let run = fenceRun(in: line), run.char == open.char, run.length >= open.length else { return false }
        return run.rest.allSatisfy(\.isWhitespace)
    }

    private static func scanInline(_ line: Substring, openSpanLength: inout Int?) {
        var index = line.startIndex
        while index < line.endIndex {
            let ch = line[index]
            if ch == "\\", openSpanLength == nil {
                // An escaped backtick is literal; skip the character after the backslash.
                index = line.index(after: index)
                if index < line.endIndex { index = line.index(after: index) }
                continue
            }
            guard ch == "`" else {
                index = line.index(after: index)
                continue
            }
            var end = index
            while end < line.endIndex, line[end] == "`" { end = line.index(after: end) }
            let length = line.distance(from: index, to: end)
            if let open = openSpanLength {
                if open == length { openSpanLength = nil }
            } else {
                openSpanLength = length
            }
            index = end
        }
    }
}
