/// Counts how often the user typed past a spelling correction, per word, and holds the words that
/// reached the threshold (the ignore list). This ledger is the single source of truth in memory. The
/// App may seed it from the style profile and copy new entries into that profile while personalization
/// is on; nothing reaches the macOS system dictionary.
public struct SpellRefusalLedger: Equatable, Sendable {
    /// Refusals of one word after which its correction is no longer offered.
    public static let threshold = 3

    private var counts: [String: Int] = [:]
    private var ignored: Set<String> = []

    public init() {}

    /// Case-folded key, so "Qwen" and "qwen" are one word.
    private static func key(_ word: String) -> String { word.lowercased() }

    public func isIgnored(_ word: String) -> Bool { ignored.contains(Self.key(word)) }

    /// Records one refusal. Returns `true` only on the call that puts the word into the ignore list.
    @discardableResult
    public mutating func recordRefusal(of word: String) -> Bool {
        let k = Self.key(word)
        guard !ignored.contains(k) else { return false }
        let n = (counts[k] ?? 0) + 1
        counts[k] = n
        guard n >= Self.threshold else { return false }
        ignored.insert(k)
        counts[k] = nil
        return true
    }

    /// The ignore list, case-folded.
    public var ignoredWords: Set<String> { ignored }

    /// Adds words loaded from the style profile. Nothing already ignored is lost.
    public mutating func seed(ignored words: Set<String>) {
        for word in words { ignored.insert(Self.key(word)); counts[Self.key(word)] = nil }
    }

    /// Removes one word from the ignore list and drops its running count. Other words, and their counts,
    /// stay. Used when the user deletes a single kept word from the learned list.
    public mutating func forget(_ word: String) {
        let k = Self.key(word)
        ignored.remove(k)
        counts[k] = nil
    }

    /// Empties the ignore list and the running counts (the profile reset).
    public mutating func clear() {
        counts = [:]
        ignored = []
    }
}
