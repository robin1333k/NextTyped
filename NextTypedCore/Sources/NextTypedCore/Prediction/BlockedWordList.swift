import Foundation

/// Why the "Never suggest" field refused an input.
public enum BlockedWordInputError: Error, Equatable, Sendable {
    case empty
    case tooLong
    case listFull
    case noWord

    /// The inline message under the entry field.
    public var message: String {
        switch self {
        case .empty: return "Enter a word or phrase."
        case .tooLong: return "Use at most \(BlockedWordList.maxEntryLength) characters."
        case .noWord: return "Use at least one letter or digit."
        case .listFull: return "The list holds at most \(BlockedWordList.maxEntries) entries."
        }
    }
}

/// The words and phrases the user never wants in a ghost. Typed by the user, stored as written,
/// never learned from. Entries are kept normalised: trimmed, case-folded, runs of whitespace
/// collapsed to one space.
public struct BlockedWordList: Sendable, Equatable, Codable {
    public static let maxEntryLength = 40
    public static let maxEntries = 200

    public private(set) var entries: [String]

    public init() { entries = [] }

    /// Builds a list from raw strings, silently dropping what `normalise` refuses and duplicates,
    /// and stopping at `maxEntries`.
    public init(entries raw: [String]) {
        var list = BlockedWordList()
        for item in raw {
            if case .success(let next) = list.adding(item) { list = next }
        }
        self = list
    }

    public var isEmpty: Bool { entries.isEmpty }

    /// Trim, case-fold, collapse whitespace. `nil` for an empty or over-long result.
    public static func normalise(_ input: String) -> String? {
        switch normalised(input) {
        case .success(let text): return text
        case .failure: return nil
        }
    }

    private static func normalised(_ input: String) -> Result<String, BlockedWordInputError> {
        let words = input.split(whereSeparator: { $0.isWhitespace }).map { $0.lowercased() }
        let text = words.joined(separator: " ")
        if text.isEmpty { return .failure(.empty) }
        if text.count > maxEntryLength { return .failure(.tooLong) }
        // The guard matches on letter and digit tokens, so an entry without one could never match.
        if BlockedWordGuard.tokenize(Array(text)).isEmpty { return .failure(.noWord) }
        return .success(text)
    }

    /// Adds `input`. An entry already present is not duplicated.
    public func adding(_ input: String) -> Result<BlockedWordList, BlockedWordInputError> {
        switch Self.normalised(input) {
        case .failure(let error):
            return .failure(error)
        case .success(let text):
            if entries.contains(text) { return .success(self) }
            if entries.count >= Self.maxEntries { return .failure(.listFull) }
            var next = self
            next.entries.append(text)
            return .success(next)
        }
    }

    public func removing(_ entry: String) -> BlockedWordList {
        var next = self
        next.entries.removeAll { $0 == entry }
        return next
    }

    public func removingAll() -> BlockedWordList { BlockedWordList() }

    // MARK: Storage

    /// The `blockedWords` preference value: a JSON array of strings.
    public var stored: String {
        guard let data = try? JSONEncoder().encode(entries),
              let text = String(data: data, encoding: .utf8) else { return "[]" }
        return text
    }

    /// Reads the preference value. Anything that is not a JSON array of strings reads as empty.
    public init(stored: Any?) {
        var raw: [String] = []
        if let text = stored as? String, let data = text.data(using: .utf8),
           let decoded = try? JSONDecoder().decode([String].self, from: data) {
            raw = decoded
        } else if let data = stored as? Data,
                  let decoded = try? JSONDecoder().decode([String].self, from: data) {
            raw = decoded
        }
        self.init(entries: raw)
    }

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode([String].self)
        self.init(entries: raw)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(entries)
    }
}
