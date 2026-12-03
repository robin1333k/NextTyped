/// Whether a fresh Keychain key may be written for the style profile and the details file, which are
/// sealed with the same key.
///
/// A fresh key is only needed when the stored one cannot be read. That read also fails for transient
/// reasons (a denied access prompt, a keychain still locked), and replacing the key then would make
/// every file sealed with the old one unreadable for good. So a fresh key is refused while either file
/// exists or either side is latched unreadable; deleting both files and the key is the repair.
public enum ProfileKeyCreationPolicy {
    public struct SealedFiles: Equatable, Sendable {
        public var profileFileExists: Bool
        public var detailsFileExists: Bool
        public var profileUnreadable: Bool
        public var detailsUnreadable: Bool

        public init(profileFileExists: Bool, detailsFileExists: Bool,
                    profileUnreadable: Bool, detailsUnreadable: Bool) {
            self.profileFileExists = profileFileExists
            self.detailsFileExists = detailsFileExists
            self.profileUnreadable = profileUnreadable
            self.detailsUnreadable = detailsUnreadable
        }
    }

    public enum Verdict: Equatable, Sendable {
        case allowed
        /// `reason` is the `reason=` token of the `[gate]: key-create-refused` log line.
        case refused(reason: String)
    }

    public static func verdict(_ files: SealedFiles) -> Verdict {
        if files.profileFileExists { return .refused(reason: "profile-file") }
        if files.detailsFileExists { return .refused(reason: "details-file") }
        if files.profileUnreadable { return .refused(reason: "profile-unreadable") }
        if files.detailsUnreadable { return .refused(reason: "details-unreadable") }
        return .allowed
    }
}
