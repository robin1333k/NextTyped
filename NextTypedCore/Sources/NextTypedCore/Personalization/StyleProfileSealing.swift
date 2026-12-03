import CryptoKit
import Foundation

/// The at-rest format of the style profile: JSON sealed with AES-GCM. Pure; the App owns the Keychain
/// key and the file. Lives in Core so the "word is not in the file in plain text" claim is a test, not
/// a promise.
public enum StyleProfileSealing {
    public static func seal(_ profile: StyleProfile, key: SymmetricKey) throws -> Data {
        let plaintext = try JSONEncoder().encode(profile)
        guard let combined = try AES.GCM.seal(plaintext, using: key).combined else {
            throw CocoaError(.coderInvalidValue)
        }
        return combined
    }

    public static func open(_ data: Data, key: SymmetricKey) throws -> StyleProfile {
        let plaintext = try AES.GCM.open(try AES.GCM.SealedBox(combined: data), using: key)
        return try JSONDecoder().decode(StyleProfile.self, from: plaintext)
    }
}
