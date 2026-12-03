import Testing
@testable import NextTypedCore

@Suite("UTF16Split")
struct UTF16SplitTests {
    @Test func emojiBeforeCaretKeepsTheCutAfterTheWord() {
        // "Hi " is 3 units, the emoji 2, " there" 6: the caret after "there" is unit 11.
        let parts = UTF16Split.split("Hi 😀 there friend", atUTF16Offset: 11)
        #expect(parts.before == "Hi 😀 there")
        #expect(parts.after == " friend")
        #expect(parts.offset == 11)
    }

    @Test func caretNearTheEndIsNotTreatedAsEndOfField() {
        // Three emoji before a caret one character from the end: a Character count clamps to the end.
        let parts = UTF16Split.split("😀😀😀ab", atUTF16Offset: 7)
        #expect(parts.before == "😀😀😀a")
        #expect(parts.after == "b")
    }

    @Test func flagCountsAsFourUnits() {
        let parts = UTF16Split.split("🇩🇪 Hallo", atUTF16Offset: 4)
        #expect(parts.before == "🇩🇪")
        #expect(parts.after == " Hallo")
    }

    @Test func caretBetweenBaseAndCombiningMarkIsKept() {
        let parts = UTF16Split.split("e\u{301}x", atUTF16Offset: 1)
        #expect(parts.before == "e")
        #expect(parts.after == "\u{301}x")
    }

    @Test func caretInsideSurrogatePairMovesBackToTheScalarStart() {
        let parts = UTF16Split.split("a😀b", atUTF16Offset: 2)
        #expect(parts.before == "a")
        #expect(parts.after == "😀b")
        #expect(parts.offset == 1)
    }

    @Test func caretAtEndAndPastEndClamp() {
        #expect(UTF16Split.split("a😀", atUTF16Offset: 3) == UTF16Split.Parts(before: "a😀", after: "", offset: 3))
        #expect(UTF16Split.split("a😀", atUTF16Offset: 99) == UTF16Split.Parts(before: "a😀", after: "", offset: 3))
    }

    @Test func negativeOffsetClampsToStart() {
        #expect(UTF16Split.split("ab", atUTF16Offset: -4) == UTF16Split.Parts(before: "", after: "ab", offset: 0))
    }
}
