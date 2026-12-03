/// Where the caret stood when a ghost appeared: inside a word the user is still writing, or at a word
/// boundary (after a space, punctuation, a line break or at the start of the field).
public enum CaretWordPosition: String, Codable, Equatable, Sendable {
    case midWord
    case boundary

    /// A letter or digit directly before the caret means the user is mid-word.
    public static func classify(textBeforeCaret: String) -> CaretWordPosition {
        guard let last = textBeforeCaret.last else { return .boundary }
        return last.isLetter || last.isNumber ? .midWord : .boundary
    }
}

/// A 64-bit FNV-1a digest of a string's UTF-16 units. It lets the retention check ask "is the same text
/// still at this place" without keeping the text. Held in RAM until the check, never stored.
public enum RangeDigest {
    public static func of(_ text: String) -> UInt64 {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for unit in text.utf16 {
            hash = (hash ^ UInt64(unit & 0xFF)) &* 0x0000_0100_0000_01B3
            hash = (hash ^ UInt64(unit >> 8)) &* 0x0000_0100_0000_01B3
        }
        return hash
    }
}

/// What a later look at the field says about one accepted insertion.
public enum RetentionOutcome: Equatable, Sendable {
    /// This many of the inserted characters still stand. The accepted range is all-or-nothing: it is
    /// either still there unchanged (the inserted count) or counts as lost (0).
    case kept(Int)
    /// The field could not be read, or is not the field of the accept. Never counted.
    case unknown
}

/// One accept waiting for its retention check. Counts and an opaque field token only, never text.
public struct PendingRetention: Equatable, Sendable {
    /// Chosen by the App; it maps the token to the focused field it remembers.
    public let fieldToken: Int
    public let insertedCharacters: Int
    /// The field's character count right after the insertion landed, or `nil` when it was unreadable.
    public let fieldLengthAfterInsert: Int?
    public let acceptedAtSeconds: Double
    public let position: CaretWordPosition
    /// Where the accepted text starts in the field, in UTF-16 units, and how long it is in those units.
    /// `nil` when the range could not be pinned down at the accept.
    public let startUTF16: Int?
    public let lengthUTF16: Int
    /// Digest of the accepted text, for comparing the range at the check.
    public let digest: UInt64?

    public init(fieldToken: Int, insertedCharacters: Int, fieldLengthAfterInsert: Int?,
                acceptedAtSeconds: Double, position: CaretWordPosition,
                startUTF16: Int? = nil, lengthUTF16: Int = 0, digest: UInt64? = nil) {
        self.startUTF16 = startUTF16
        self.lengthUTF16 = lengthUTF16
        self.digest = digest
        self.fieldToken = fieldToken
        self.insertedCharacters = insertedCharacters
        self.fieldLengthAfterInsert = fieldLengthAfterInsert
        self.acceptedAtSeconds = acceptedAtSeconds
        self.position = position
    }
}

/// Bookkeeping for "how much of what an accept inserted is still there 30 s later". Time-free: the App
/// passes a monotonic second count, as `UsageStatistics` takes a day ordinal.
///
/// The check looks at the accepted range itself. At the accept the App records where the text starts and a
/// digest of it. At the check the App digests the text at that place again. Text typed or deleted before
/// the range moves it by the change in field length, so that shifted place is tried too. A match counts the
/// whole insertion as kept, anything else counts it as lost. A partly edited insertion therefore counts as
/// lost, and typing or deleting on both sides of the range at once can hide a kept insertion, so the share
/// errs low, never high.
public struct AcceptedRetentionLedger: Equatable, Sendable {
    /// Seconds between an accept and its check, when no focus change comes first.
    public static let defaultCheckDelaySeconds: Double = 30

    public let checkDelaySeconds: Double
    public private(set) var pending: [PendingRetention] = []

    public init(checkDelaySeconds: Double = defaultCheckDelaySeconds) {
        self.checkDelaySeconds = checkDelaySeconds
    }

    public mutating func register(_ entry: PendingRetention) {
        guard entry.insertedCharacters > 0 else { return }
        pending.append(entry)
    }

    /// Entries whose delay has passed, removed from the ledger.
    public mutating func takeDue(atSeconds now: Double) -> [PendingRetention] {
        let delay = checkDelaySeconds
        return take { now - $0.acceptedAtSeconds >= delay }
    }

    /// Every entry, removed: the focus moved on, so the check happens now.
    public mutating func takeAll() -> [PendingRetention] {
        take { _ in true }
    }

    /// Forget everything (Delete statistics).
    public mutating func clear() {
        pending.removeAll()
    }

    /// The outcome for `entry`. `currentFieldLength` is the character count of the same field now (`nil`
    /// when the App could not read it or the focus is on another field). `digestOfRange(start, length)`
    /// digests the field's UTF-16 range, or returns `nil` when it cannot be read.
    public static func outcome(of entry: PendingRetention, currentFieldLength: Int?,
                               digestOfRange: (Int, Int) -> UInt64?) -> RetentionOutcome {
        guard let before = entry.fieldLengthAfterInsert, let now = currentFieldLength,
              let start = entry.startUTF16, let digest = entry.digest, entry.lengthUTF16 > 0 else { return .unknown }
        var candidates = [start]
        let shifted = start + (now - before)
        if shifted != start, shifted >= 0 { candidates.append(shifted) }
        var readable = false
        for candidate in candidates {
            guard candidate + entry.lengthUTF16 <= now, let found = digestOfRange(candidate, entry.lengthUTF16) else { continue }
            readable = true
            if found == digest { return .kept(entry.insertedCharacters) }
        }
        return readable ? .kept(0) : .unknown
    }

    private mutating func take(where predicate: (PendingRetention) -> Bool) -> [PendingRetention] {
        let taken = pending.filter(predicate)
        pending.removeAll(where: predicate)
        return taken
    }
}
