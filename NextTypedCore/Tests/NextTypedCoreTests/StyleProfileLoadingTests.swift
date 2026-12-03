import CryptoKit
import Foundation
import Testing
@testable import NextTypedCore

private final class FakeKeys: StyleProfileKeyLookup {
    var key: SymmetricKey?
    private(set) var lookups = 0
    init(key: SymmetricKey?) { self.key = key }
    func existingKey() -> SymmetricKey? { lookups += 1; return key }
}

@Suite("StyleProfileLoading: reading the profile never writes a key")
struct StyleProfileLoadingTests {
    private func sealedFile(key: SymmetricKey) throws -> Data {
        var profile = StyleProfile()
        profile.ingest(ownText: "Thanks for the update, I will send the report on Friday afternoon.", language: "en")
        return try StyleProfileSealing.seal(profile, key: key)
    }

    @Test("A file with no key is unreadable (the port cannot create a key)")
    func fileWithoutKey() throws {
        let file = try sealedFile(key: SymmetricKey(size: .bits256))
        let keys = FakeKeys(key: nil)
        #expect(StyleProfileLoading.load(fileData: file, keys: keys) == .unreadable)
    }

    @Test("A file sealed with another key is unreadable")
    func wrongKey() throws {
        let file = try sealedFile(key: SymmetricKey(size: .bits256))
        let keys = FakeKeys(key: SymmetricKey(size: .bits256))
        #expect(StyleProfileLoading.load(fileData: file, keys: keys) == .unreadable)
    }

    @Test("Damaged bytes are unreadable")
    func damaged() {
        let keys = FakeKeys(key: SymmetricKey(size: .bits256))
        #expect(StyleProfileLoading.load(fileData: Data([1, 2, 3]), keys: keys) == .unreadable)
    }

    @Test("No file is absent and the key is not even looked up")
    func noFile() {
        let keys = FakeKeys(key: nil)
        #expect(StyleProfileLoading.load(fileData: nil, keys: keys) == .absent)
        #expect(keys.lookups == 0)
    }

    @Test("A readable file loads with its content")
    func readable() throws {
        let key = SymmetricKey(size: .bits256)
        let file = try sealedFile(key: key)
        guard case .loaded(let profile) = StyleProfileLoading.load(fileData: file, keys: FakeKeys(key: key)) else {
            Issue.record("expected loaded"); return
        }
        #expect(profile.exemplars.count == 1)
    }

    @Test("The delete row is enabled for an unreadable file while learning is off")
    func deleteRow() {
        #expect(ProfileDeleteRowPolicy.isEnabled(profileIsEmpty: true, unreadableLatched: false, fileExists: true))
        #expect(!ProfileDeleteRowPolicy.isEnabled(profileIsEmpty: true, unreadableLatched: false, fileExists: false))
        #expect(ProfileDeleteRowPolicy.isEnabled(profileIsEmpty: false, unreadableLatched: false, fileExists: false))
        #expect(ProfileDeleteRowPolicy.isEnabled(profileIsEmpty: true, unreadableLatched: true, fileExists: false))
    }
}
