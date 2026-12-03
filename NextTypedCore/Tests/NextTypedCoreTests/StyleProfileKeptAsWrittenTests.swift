import CryptoKit
import Foundation
import Testing
@testable import NextTypedCore

@Suite struct StyleProfileKeptAsWrittenTests {
    @Test func aProfileWrittenBeforeTheFieldExistedStillDecodes() throws {
        let old = #"{"exemplars":[],"terms":{},"clock":4}"#
        let profile = try JSONDecoder().decode(StyleProfile.self, from: Data(old.utf8))
        #expect(profile.clock == 4)
        #expect(profile.keptAsWritten.isEmpty)
    }

    @Test func keptWordsSurviveASealedRoundTripButNotInPlainText() throws {
        var profile = StyleProfile()
        profile.keepAsWritten("Qwenzibar")
        let key = SymmetricKey(size: .bits256)
        let bytes = try StyleProfileSealing.seal(profile, key: key)
        #expect(bytes.range(of: Data("qwenzibar".utf8)) == nil)
        #expect(bytes.range(of: Data("Qwenzibar".utf8)) == nil)
        #expect(try StyleProfileSealing.open(bytes, key: key).keptAsWritten == ["qwenzibar"])
    }

    @Test func aWrongKeyOrGarbageThrowsInsteadOfCrashing() throws {
        let bytes = try StyleProfileSealing.seal(StyleProfile(), key: SymmetricKey(size: .bits256))
        #expect(throws: (any Error).self) { try StyleProfileSealing.open(bytes, key: SymmetricKey(size: .bits256)) }
        #expect(throws: (any Error).self) {
            try StyleProfileSealing.open(Data("garbage".utf8), key: SymmetricKey(size: .bits256))
        }
    }

    @Test func resetEmptiesTheField() {
        var profile = StyleProfile()
        profile.keepAsWritten("becuase")
        #expect(!profile.isEmpty)
        profile.reset()
        #expect(profile.keptAsWritten.isEmpty)
        #expect(profile.isEmpty)
    }
}
