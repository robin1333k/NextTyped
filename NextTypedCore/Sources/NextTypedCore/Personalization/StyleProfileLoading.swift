import CryptoKit
import Foundation

/// Looks a profile key up without ever creating one. A read path (opening Privacy, preloading at launch)
/// must not write a key to the Keychain, so the port has no create method.
public protocol StyleProfileKeyLookup {
    func existingKey() -> SymmetricKey?
}

/// What reading the profile file produced.
public enum StyleProfileLoadOutcome: Equatable {
    /// No file on disk: nothing to read, nothing to protect.
    case absent
    case loaded(StyleProfile)
    /// A file exists but cannot be opened: the key is missing or wrong, or the bytes are damaged.
    case unreadable
}

public enum StyleProfileLoading {
    /// Open the file's bytes (`nil` when there is no file) with the key the lookup finds. A missing key
    /// is `.unreadable`, and the lookup never creates one.
    public static func load(fileData: Data?, keys: StyleProfileKeyLookup) -> StyleProfileLoadOutcome {
        guard let fileData else { return .absent }
        guard let key = keys.existingKey() else { return .unreadable }
        guard let profile = try? StyleProfileSealing.open(fileData, key: key) else { return .unreadable }
        return .loaded(profile)
    }
}

/// Whether the Privacy pane's "Delete learned profile" row is enabled. A profile file on disk counts as
/// present whatever the learning switch says and whether or not it can be decrypted, because deleting
/// it is the repair for an unreadable one.
public enum ProfileDeleteRowPolicy {
    public static func isEnabled(profileIsEmpty: Bool, unreadableLatched: Bool, fileExists: Bool) -> Bool {
        !profileIsEmpty || unreadableLatched || fileExists
    }
}
