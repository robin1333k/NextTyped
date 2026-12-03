import CryptoKit
import Foundation
import Testing
@testable import NextTypedCore

@Suite struct StyleProfileRemovalTests {
    private func learned() -> StyleProfile {
        var profile = StyleProfile()
        profile.ingest(ownText: "Qwenzibar bleibt heute offen. Zorbulax ist morgen fertig.")
        profile.keepAsWritten("becuase")
        return profile
    }

    @Test func removingAnExemplarDropsOnlyThatSentence() {
        var profile = learned()
        #expect(profile.exemplars.map(\.text) == ["Qwenzibar bleibt heute offen.", "Zorbulax ist morgen fertig."])
        let removed5868 = profile.removeExemplar(at: 0)
        #expect(removed5868)
        #expect(profile.exemplars.map(\.text) == ["Zorbulax ist morgen fertig."])
    }

    @Test func removingAnExemplarOutOfRangeChangesNothing() {
        var profile = learned()
        let removed5314 = profile.removeExemplar(at: 5)
        #expect(!removed5314)
        let removed3832 = profile.removeExemplar(at: -1)
        #expect(!removed3832)
        #expect(profile.exemplars.count == 2)
    }

    @Test func removingATermDropsItAndReportsIt() {
        var profile = learned()
        #expect(profile.terms["qwenzibar"] != nil)
        let removed1465 = profile.removeTerm("Qwenzibar")
        #expect(removed1465)
        #expect(profile.terms["qwenzibar"] == nil)
        #expect(profile.terms["zorbulax"] != nil)
        let removed8003 = profile.removeTerm("qwenzibar")
        #expect(!removed8003)
    }

    @Test func aForgottenTermIsNotLearnedAgainFromTheNextCapture() {
        var profile = learned()
        profile.removeTerm("qwenzibar")
        profile.ingest(ownText: "Qwenzibar wartet auf die Freigabe von Zorbulax.")
        #expect(profile.terms["qwenzibar"] == nil)
        #expect(profile.terms["zorbulax"] != nil)
    }

    @Test func aForgottenPhraseIsNotCountedAgainButItsWordsAre() {
        var profile = StyleProfile()
        profile.ingest(ownText: "Qwenzibar Zorbulax laufen heute sauber.")
        #expect(profile.terms["qwenzibar zorbulax"] != nil)
        profile.removeTerm("qwenzibar zorbulax")
        profile.ingest(ownText: "Qwenzibar Zorbulax laufen morgen wieder.")
        #expect(profile.terms["qwenzibar zorbulax"] == nil)
        #expect(profile.terms["qwenzibar"] != nil)
    }

    @Test func removingAKeptWordDropsIt() {
        var profile = learned()
        let removed2663 = profile.removeKeptWord("Becuase")
        #expect(removed2663)
        #expect(profile.keptAsWritten.isEmpty)
        let removed9811 = profile.removeKeptWord("becuase")
        #expect(!removed9811)
    }

    @Test func aProfileWithOnlyForgottenTermsIsNotEmptyAndShowsNothing() {
        var profile = StyleProfile()
        profile.ingest(ownText: "Qwenzibar bleibt heute offen.")
        profile.removeExemplar(at: 0)
        profile.removeTerm("qwenzibar")
        profile.removeTerm("offen")
        #expect(!profile.isEmpty)
        #expect(!profile.hasLearnedItems)
    }

    @Test func resetClearsTheForgottenSet() {
        var profile = learned()
        profile.removeTerm("qwenzibar")
        profile.reset()
        #expect(profile.isEmpty)
        profile.ingest(ownText: "Qwenzibar bleibt heute offen.")
        #expect(profile.terms["qwenzibar"] != nil)
    }

    @Test func forgottenTermsSurviveASealedRoundTripButNotInPlainText() throws {
        var profile = learned()
        profile.removeTerm("qwenzibar")
        let key = SymmetricKey(size: .bits256)
        let bytes = try StyleProfileSealing.seal(profile, key: key)
        #expect(bytes.range(of: Data("qwenzibar".utf8)) == nil)
        #expect(try StyleProfileSealing.open(bytes, key: key).forgotten == ["qwenzibar"])
    }

    @Test func aFileWrittenBeforeTheForgottenSetExistedStillOpens() throws {
        let old = #"{"exemplars":[],"terms":{},"clock":4,"keptAsWritten":["becuase"]}"#
        let key = SymmetricKey(size: .bits256)
        let sealed = try AES.GCM.seal(Data(old.utf8), using: key).combined!
        let profile = try StyleProfileSealing.open(sealed, key: key)
        #expect(profile.forgotten.isEmpty)
        #expect(profile.keptAsWritten == ["becuase"])
    }
}
