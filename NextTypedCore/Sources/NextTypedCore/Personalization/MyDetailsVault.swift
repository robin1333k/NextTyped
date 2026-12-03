import CryptoKit
import Foundation

/// The file and the Keychain key the user's details are kept in. The App adapter writes the file
/// beside the style profile and uses the style profile's key; tests hold both in memory.
public protocol MyDetailsPersistence {
    /// The sealed bytes, or `nil` when there is no file.
    func readFile() -> Data?
    /// Write the sealed bytes. `false` when nothing was written.
    func writeFile(_ data: Data) -> Bool
    /// The key, if one exists. Never creates one.
    func existingKey() -> SymmetricKey?
    /// A new key, stored so later reads find it. `nil` when it could not be stored.
    func createKey() -> SymmetricKey?
}

/// The at-rest format of the details: JSON sealed with AES-GCM, as the style profile.
public enum MyDetailsSealing {
    public static func seal(_ details: MyDetails, key: SymmetricKey) throws -> Data {
        let plaintext = try JSONEncoder().encode(details)
        guard let combined = try AES.GCM.seal(plaintext, using: key).combined else {
            throw CocoaError(.coderInvalidValue)
        }
        return combined
    }

    public static func open(_ data: Data, key: SymmetricKey) throws -> MyDetails {
        let plaintext = try AES.GCM.open(try AES.GCM.SealedBox(combined: data), using: key)
        return try JSONDecoder().decode(MyDetails.self, from: plaintext)
    }
}

/// What a save did.
public enum MyDetailsSaveResult: Equatable, Sendable {
    case saved
    /// The stored file cannot be read, so it is not overwritten. Deleting it is the repair.
    case unreadable
    /// The key or the write failed; the stored details are unchanged.
    case notSaved
}

/// The resident copy of the user's details and the fail-closed rule for writing them.
///
/// A file that exists but cannot be opened (a key that is missing or still locked, damaged bytes) is
/// never overwritten: the user would lose every field they did not retype. Each save tries the read
/// once more, so a keychain that unlocks later heals with no user action. Reading never creates a key.
public struct MyDetailsVault: Sendable {
    public private(set) var details = MyDetails()
    /// True while a stored file exists that could not be opened.
    public private(set) var isUnreadable = false
    private var hasLoaded = false

    public init() {}

    /// The stored details, read once and then served from memory. Empty when there is no file or the
    /// file cannot be opened.
    public mutating func load(from io: MyDetailsPersistence) -> MyDetails {
        if !hasLoaded { read(from: io) }
        return details
    }

    public mutating func save(_ new: MyDetails, to io: MyDetailsPersistence) -> MyDetailsSaveResult {
        if !hasLoaded || isUnreadable { read(from: io) }
        guard !isUnreadable else { return .unreadable }
        if new == details, io.readFile() != nil || new.isEmpty { return .saved }
        guard let key = io.existingKey() ?? io.createKey(),
              let sealed = try? MyDetailsSealing.seal(new, key: key),
              io.writeFile(sealed) else { return .notSaved }
        details = new
        return .saved
    }

    /// Forget the resident copy and the latch, after the file and the key were deleted.
    public mutating func clear() {
        details = MyDetails()
        isUnreadable = false
        hasLoaded = true
    }

    private mutating func read(from io: MyDetailsPersistence) {
        hasLoaded = true
        guard let data = io.readFile() else {
            isUnreadable = false
            details = MyDetails()
            return
        }
        guard let key = io.existingKey(), let opened = try? MyDetailsSealing.open(data, key: key) else {
            isUnreadable = true
            details = MyDetails()
            return
        }
        isUnreadable = false
        details = opened
    }
}
