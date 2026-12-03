import Testing
@testable import NextTypedCore

@Suite struct SpellRefusalLedgerTests {
    @Test func thirdRefusalIgnoresTheWord() {
        var l = SpellRefusalLedger()
        #expect(l.recordRefusal(of: "becuase") == false)
        #expect(l.recordRefusal(of: "becuase") == false)
        #expect(l.isIgnored("becuase") == false)
        #expect(l.recordRefusal(of: "becuase") == true)
        #expect(l.isIgnored("becuase") == true)
    }

    @Test func armingFiresOnlyAtTheTransition() {
        var l = SpellRefusalLedger()
        for _ in 0..<3 { l.recordRefusal(of: "becuase") }
        #expect(l.recordRefusal(of: "becuase") == false)
    }

    @Test func keyIsCaseFolded() {
        var l = SpellRefusalLedger()
        l.recordRefusal(of: "Qwen"); l.recordRefusal(of: "QWEN"); l.recordRefusal(of: "Qwen")
        #expect(l.isIgnored("qwen") == true)
    }

    @Test func forgetKeepsOtherWordsAndCounts() {
        var l = SpellRefusalLedger()
        for _ in 0..<3 { l.recordRefusal(of: "qwen") }
        l.recordRefusal(of: "becuase"); l.recordRefusal(of: "becuase")
        l.seed(ignored: ["colour"])
        l.forget("Colour")
        #expect(l.isIgnored("colour") == false)
        #expect(l.isIgnored("qwen") == true)
        #expect(l.recordRefusal(of: "becuase") == true)
    }

    @Test func otherWordsAreUnaffected() {
        var l = SpellRefusalLedger()
        for _ in 0..<3 { l.recordRefusal(of: "becuase") }
        #expect(l.isIgnored("recieve") == false)
    }

    @Test func seededWordsAreIgnoredCaseFolded() {
        var l = SpellRefusalLedger()
        l.seed(ignored: ["Qwen"])
        #expect(l.isIgnored("qwen"))
        #expect(l.ignoredWords == ["qwen"])
    }

    @Test func clearForgetsIgnoredWordsAndCounts() {
        var l = SpellRefusalLedger()
        l.recordRefusal(of: "a"); l.recordRefusal(of: "a"); l.recordRefusal(of: "a")
        l.recordRefusal(of: "b")
        l.clear()
        #expect(!l.isIgnored("a"))
        // The count for "b" restarted: two more refusals do not arm it.
        l.recordRefusal(of: "b"); #expect(l.recordRefusal(of: "b") == false)
    }
}
