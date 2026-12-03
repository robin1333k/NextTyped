import CryptoKit
import Foundation
import Testing
@testable import NextTypedCore

/// The file system and the Keychain, the two system boundaries of the details store, held in memory.
private final class InMemoryMyDetailsPersistence: MyDetailsPersistence {
    var file: Data?
    var key: SymmetricKey?
    var writeFails = false
    var writes = 0

    func readFile() -> Data? { file }
    func writeFile(_ data: Data) -> Bool {
        guard !writeFails else { return false }
        writes += 1
        file = data
        return true
    }
    func existingKey() -> SymmetricKey? { key }
    func createKey() -> SymmetricKey? {
        let fresh = SymmetricKey(size: .bits256)
        key = fresh
        return fresh
    }
}

@Suite struct MyDetailsVaultTests {
    private let typed = MyDetails(name: "Mara Lindqvist", email: "mara.lindqvist@example.org",
                                  phone: "+49 170 5550123", postalAddress: "Hafenstrasse 12, 20459 Hamburg",
                                  signOff: "Mara")

    @Test func savedDetailsReloadInANewVault() {
        let disk = InMemoryMyDetailsPersistence()
        var vault = MyDetailsVault()
        #expect(vault.load(from: disk) == MyDetails())
        #expect(vault.save(typed, to: disk) == .saved)

        var relaunched = MyDetailsVault()
        #expect(relaunched.load(from: disk) == typed)
        #expect(relaunched.details.email == "mara.lindqvist@example.org")
    }

    @Test func theFileNeverHoldsATypedValueInPlainText() throws {
        let disk = InMemoryMyDetailsPersistence()
        var vault = MyDetailsVault()
        _ = vault.load(from: disk)
        _ = vault.save(typed, to: disk)
        let bytes = try #require(disk.file)
        for value in ["Mara Lindqvist", "mara.lindqvist@example.org", "+49 170 5550123",
                      "Hafenstrasse", "20459", "email"] {
            #expect(bytes.range(of: Data(value.utf8)) == nil, "\(value) is in the file")
        }
    }

    @Test func aFileWhoseKeyIsGoneIsUnreadableAndNotOverwritten() throws {
        let disk = InMemoryMyDetailsPersistence()
        var first = MyDetailsVault()
        _ = first.load(from: disk)
        _ = first.save(typed, to: disk)
        let sealed = try #require(disk.file)
        disk.key = nil

        var vault = MyDetailsVault()
        #expect(vault.load(from: disk) == MyDetails())
        #expect(vault.isUnreadable)
        #expect(vault.save(MyDetails(email: "new@example.org"), to: disk) == .unreadable)
        #expect(disk.file == sealed)
        #expect(vault.details == MyDetails())
    }

    @Test func aSaveRetriesTheReadOnceTheKeyIsBack() throws {
        let disk = InMemoryMyDetailsPersistence()
        var first = MyDetailsVault()
        _ = first.load(from: disk)
        _ = first.save(typed, to: disk)
        let key = disk.key
        disk.key = nil

        var vault = MyDetailsVault()
        _ = vault.load(from: disk)
        #expect(vault.isUnreadable)
        disk.key = key
        #expect(vault.save(MyDetails(email: "new@example.org"), to: disk) == .saved)
        #expect(!vault.isUnreadable)

        var relaunched = MyDetailsVault()
        #expect(relaunched.load(from: disk) == MyDetails(email: "new@example.org"))
    }

    @Test func readingNeverCreatesAKey() {
        let disk = InMemoryMyDetailsPersistence()
        disk.file = Data([1, 2, 3])
        var vault = MyDetailsVault()
        _ = vault.load(from: disk)
        #expect(disk.key == nil)
        #expect(vault.isUnreadable)
    }

    @Test func aFailedWriteKeepsTheOldDetails() {
        let disk = InMemoryMyDetailsPersistence()
        var vault = MyDetailsVault()
        _ = vault.load(from: disk)
        _ = vault.save(typed, to: disk)
        disk.writeFails = true
        #expect(vault.save(MyDetails(), to: disk) == .notSaved)
        #expect(vault.details == typed)
    }

    @Test func savingTheSameDetailsWritesNothing() {
        let disk = InMemoryMyDetailsPersistence()
        var vault = MyDetailsVault()
        _ = vault.load(from: disk)
        _ = vault.save(typed, to: disk)
        #expect(vault.save(typed, to: disk) == .saved)
        #expect(disk.writes == 1)
    }

    @Test func clearDropsTheResidentCopyAndTheLatch() {
        let disk = InMemoryMyDetailsPersistence()
        disk.file = Data([9, 9])
        var vault = MyDetailsVault()
        _ = vault.load(from: disk)
        #expect(vault.isUnreadable)
        vault.clear()
        #expect(!vault.isUnreadable)
        #expect(vault.details == MyDetails())
    }
}

@Suite struct MyDetailsCueLanguageTests {
    private func reading(_ tag: String) -> LanguageReading {
        LanguageReading(tag: tag, probability: 0.6, runnerUpProbability: 0.3, letterCount: 9)
    }

    @Test func anEnglishCueNamesEnglishWhateverTheRecognizerSays() {
        #expect(MyDetailsCue.language(textBeforeCaret: "my email is ", reading: nil) == .en)
        #expect(MyDetailsCue.language(textBeforeCaret: "my email is ", reading: reading("nl")) == .en)
    }

    @Test func aGermanCueNamesGerman() {
        #expect(MyDetailsCue.language(textBeforeCaret: "Viele Grüße,\n", reading: reading("en")) == .de)
        #expect(MyDetailsCue.language(textBeforeCaret: "Meine E-Mail ist ", reading: nil) == .de)
    }

    @Test func noCueNamesNoLanguage() {
        #expect(MyDetailsCue.language(textBeforeCaret: "See you at the ", reading: reading("en")) == nil)
        #expect(MyDetailsCue.language(textBeforeCaret: "", reading: nil) == nil)
    }
}
