import Testing
@testable import NextTypedCore

@Suite struct ClauseStepTests {
    private func split(_ text: String, hold: Bool = false) -> [String]? {
        ClauseStep.split(text, holdingBackPunctuation: hold).map { [$0.accepted, $0.remainder] }
    }

    @Test func cutsAfterTheFirstComma() {
        #expect(split(" wir gehen heim, und dann essen") == [" wir gehen heim,", " und dann essen"])
    }

    @Test func cutsAtSemicolonColonAndSentenceEnd() {
        #expect(split(" a; b") == [" a;", " b"])
        #expect(split(" a: b") == [" a:", " b"])
        #expect(split(" a! b") == [" a!", " b"])
        #expect(split(" a? b") == [" a?", " b"])
        #expect(split(" a. b") == [" a.", " b"])
    }

    @Test func noBoundaryYieldsNil() {
        #expect(split(" just some words") == nil)
        #expect(split("") == nil)
    }

    @Test func aBoundaryAtTheEndLeavesAnEmptyRemainder() {
        #expect(split(" ganz am Ende.") == [" ganz am Ende.", ""])
    }

    @Test func digitsAndTimesAreNotBoundaries() {
        #expect(split(" Preis 3,5 Euro, danke") == [" Preis 3,5 Euro,", " danke"])
        #expect(split(" um 12:30 Uhr") == nil)
        #expect(split(" 3.500 Stück") == nil)
    }

    @Test func aLeadingBoundaryRunBelongsToTheClause() {
        #expect(split(", und dann, spaeter") == [", und dann,", " spaeter"])
    }

    @Test func aGapLedFirstWordIsKept() {
        #expect(split("  zwei Spaces, weiter") == ["  zwei Spaces,", " weiter"])
    }

    @Test func aBoundaryInsideAQuoteTheBufferOpenedDoesNotCount() {
        #expect(split(" \"Ja, gern\" sagte er. Dann") == [" \"Ja, gern\" sagte er.", " Dann"])
        #expect(split(" \u{201C}Ja, gern\u{201D} sagte er, dann") == [" \u{201C}Ja, gern\u{201D} sagte er,", " dann"])
    }

    @Test func aClosingQuoteBehindTheBoundaryStaysWithTheHead() {
        #expect(split(" Halt.\" Dann") == [" Halt.\"", " Dann"])
    }

    @Test func holdingBackPunctuationLeavesTheBoundaryInTheRemainder() {
        #expect(split(" wir gehen heim, und", hold: true) == [" wir gehen heim", ", und"])
    }
}
