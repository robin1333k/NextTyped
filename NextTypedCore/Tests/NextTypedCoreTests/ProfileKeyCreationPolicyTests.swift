import Testing
@testable import NextTypedCore

/// The style profile and the details file share one Keychain key. A fresh key may only be written
/// when nothing sealed with the old one is left to lose.
@Suite struct ProfileKeyCreationPolicyTests {
    private let nothingStored = ProfileKeyCreationPolicy.SealedFiles(
        profileFileExists: false, detailsFileExists: false,
        profileUnreadable: false, detailsUnreadable: false)

    @Test func aFirstKeyIsAllowedWhenNoSealedFileExists() {
        #expect(ProfileKeyCreationPolicy.verdict(nothingStored) == .allowed)
    }

    @Test func aDetailsSaveIsRefusedWhileAProfileSealedWithTheKeyExists() {
        // The Keychain read failed (a denied prompt, a locked keychain) but the profile is on disk:
        // a fresh key would make the profile unreadable for good.
        var files = nothingStored
        files.profileFileExists = true
        #expect(ProfileKeyCreationPolicy.verdict(files) == .refused(reason: "profile-file"))
    }

    @Test func aProfilePersistIsRefusedWhileADetailsFileExists() {
        var files = nothingStored
        files.detailsFileExists = true
        #expect(ProfileKeyCreationPolicy.verdict(files) == .refused(reason: "details-file"))
    }

    @Test func aLatchedUnreadableSideRefusesEvenWithoutAFileOnDisk() {
        var profile = nothingStored
        profile.profileUnreadable = true
        #expect(ProfileKeyCreationPolicy.verdict(profile) == .refused(reason: "profile-unreadable"))
        var details = nothingStored
        details.detailsUnreadable = true
        #expect(ProfileKeyCreationPolicy.verdict(details) == .refused(reason: "details-unreadable"))
    }
}
