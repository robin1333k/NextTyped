import Foundation

/// The words of a shown ghost that the menu bar offers for the never-suggest list.
public enum BlockedWordCandidates {
    public static let maxCandidates = 8
    public static let minLetters = 3

    /// The first `maxCandidates` distinct words of `ghost`, case-folded, in order of appearance.
    /// Words shorter than `minLetters` are skipped. Words split the way `BlockedWordGuard` splits them,
    /// so a candidate always matches the ghost it came from.
    public static func words(inGhost ghost: String) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for token in BlockedWordGuard.tokenize(Array(ghost)) {
            guard token.text.count >= minLetters, seen.insert(token.text).inserted else { continue }
            result.append(token.text)
            if result.count == maxCandidates { break }
        }
        return result
    }
}
