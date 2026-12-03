/// Whether the writer of this field starts sentences in lowercase.
///
/// A person who writes chat in lowercase sees a capitalized ghost at a sentence start as another
/// voice and edits it after every accept. `SentenceStartCase` capitalizes unconditionally, so it asks
/// this type first.
///
/// The verdict is `.lowercase` only when the typed text holds at least two sentence starts that begin
/// with a letter and every one of them is lowercase. Any capital, too few starts or an empty text
/// is `.standard`. The decision reads text, never the app, so a capitalizing writer in the same app
/// keeps the standard path.
///
/// A sentence start is the first word of the text and the first word after a sentence mark that is
/// followed by whitespace (a decimal point opens nothing) or after a newline. A start whose first word
/// character has no case (a digit, a symbol) is not counted either way. Only the text before the
/// caret is read: text from other fields would make the verdict a guess.
public enum CaseHabit: Equatable, Sendable {
    case standard
    case lowercase(starts: Int)

    /// Fewest typed starts that make a habit.
    static let minimumStarts = 2

    public static func detect(textBeforeCaret: String) -> CaseHabit {
        let chars = Array(textBeforeCaret)
        var lowercaseStarts = 0
        var awaitingStart = true
        for k in chars.indices {
            let c = chars[k]
            if c.isNewline {
                awaitingStart = true
                continue
            }
            if c == "." || c == "!" || c == "?" {
                if k + 1 >= chars.count || chars[k + 1].isWhitespace { awaitingStart = true }
                continue
            }
            guard awaitingStart, c.isWordCharacter else { continue }
            awaitingStart = false
            if c.isUppercase { return .standard }
            if c.isLowercase, c.uppercased() != String(c) { lowercaseStarts += 1 }
        }
        return lowercaseStarts >= minimumStarts ? .lowercase(starts: lowercaseStarts) : .standard
    }
}
