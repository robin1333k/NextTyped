/// The Keychain service, account and file name the style profile is stored under. The shipping names
/// are fixed. A development build may redirect the service (and with it the file name) to a throwaway
/// name, so a test can delete the key without touching a real profile. A redirect never takes a
/// service name a real install uses, and never a value that could act as a path.
public struct StyleProfileStorageNames: Equatable, Sendable {
    public let keychainService: String
    public let keychainAccount: String
    public let fileName: String
    /// The user's details, sealed with the same key, in a file beside the profile.
    public var myDetailsFileName: String {
        "my-details" + fileName.dropFirst("style-profile".count)
    }
    /// True when the names come from an accepted override.
    public let isRedirected: Bool

    /// The Keychain service of a real install's key: the bundle identifier plus `.styleProfile`.
    static let shippingService = "com.robinklotz.NextTyped.styleProfile"

    public static func resolve(override: String?, harnessTemp: Bool) -> StyleProfileStorageNames {
        if let override, isUsable(override) {
            return StyleProfileStorageNames(
                keychainService: override, keychainAccount: "profile-encryption-key",
                fileName: "style-profile.\(override).enc", isRedirected: true)
        }
        return StyleProfileStorageNames(
            keychainService: shippingService,
            keychainAccount: harnessTemp ? "profile-encryption-key.harness" : "profile-encryption-key",
            fileName: harnessTemp ? "style-profile.harness.enc" : "style-profile.enc",
            isRedirected: false)
    }

    private static func isUsable(_ service: String) -> Bool {
        guard !service.isEmpty, service.count <= 80, service != shippingService else { return false }
        return service.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "." || $0 == "-" || $0 == "_") }
            && !service.contains("..")
    }
}
