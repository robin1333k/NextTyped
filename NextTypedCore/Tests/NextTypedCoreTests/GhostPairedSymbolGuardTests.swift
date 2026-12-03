import Testing
@testable import NextTypedCore

@Suite struct GhostPairedSymbolGuardTests {
    private func run(_ ghost: String, after prefix: String) -> GhostPairedSymbolGuard.Verdict {
        GhostPairedSymbolGuard.apply(to: ghost, textBeforeCaret: prefix)
    }

    @Test func cutsBeforeAnUnclosedBracket() {
        let v = run(" und dann (siehe Anhang", after: "Wir melden uns")
        #expect(v.text == " und dann")
        #expect(v.cut == 14)
    }

    @Test func cutsBeforeAnUnclosedStraightQuote() {
        let v = run(" er sagte \"komm", after: "Dann")
        #expect(v.text == " er sagte")
    }

    @Test func cutsBeforeAnUnclosedGermanQuote() {
        let v = run(" das Wort „Heimat", after: "Es gibt")
        #expect(v.text == " das Wort")
    }

    @Test func keepsABalancedBracket() {
        let v = run(" und (siehe Anhang) dann", after: "Wir melden uns")
        #expect(v.text == " und (siehe Anhang) dann")
        #expect(v.cut == nil)
    }

    @Test func keepsABalancedGermanQuote() {
        let v = run(" das Wort „Heimat“ ist", after: "Es gibt")
        #expect(v.text == " das Wort „Heimat“ ist")
        #expect(v.cut == nil)
    }

    @Test func keepsAGhostThatClosesABracketThePrefixOpened() {
        let v = run(" Anhang) und mehr", after: "Wir melden uns (siehe")
        #expect(v.text == " Anhang) und mehr")
        #expect(v.cut == nil)
    }

    @Test func keepsAGhostThatClosesAQuoteThePrefixOpened() {
        let v = run(" komm\" sagte er", after: "Er sagte \"Ja")
        #expect(v.text == " komm\" sagte er")
        #expect(v.cut == nil)
    }

    @Test func keepsAMidWordOneLetterCompletion() {
        let v = run("d", after: "Die Welt wir")
        #expect(v.text == "d")
        #expect(v.cut == nil)
    }

    @Test func dropsAGhostMadeOnlyOfAnOpener() {
        let v = run(" (", after: "Wir melden uns")
        #expect(v.text == "")
        #expect(v.cut == 2)
    }

    @Test func dropsAGhostWhoseOnlyWordsAreInsideTheOpener() {
        let v = run(" [Anhang", after: "Wir melden uns")
        #expect(v.text == "")
    }

    @Test func cutsAtTheFirstOfSeveralUnclosedOpeners() {
        let v = run(" a (b [c", after: "Text")
        #expect(v.text == " a")
    }

    @Test func ignoresAStrayCloserAndApostrophes() {
        let v = run(" it's fine) und", after: "Text")
        #expect(v.text == " it's fine) und")
        #expect(v.cut == nil)
    }

    @Test func aClosedPrefixQuoteDoesNotLetTheGhostOpenOneFreely() {
        let v = run(" \"neu", after: "Er sagte \"Ja\" und")
        #expect(v.text == "")
    }

    @Test func anInchMarkInThePrefixDoesNotFlipQuoteParity() {
        let v = run(" \"sehr gut\" bewertet.", after: "Der Monitor hat 27\" und wurde als")
        #expect(v.text == " \"sehr gut\" bewertet.")
        #expect(v.cut == nil)
    }

    @Test func aBalancedGhostIsKeptAfterAStrayOddPrefixQuote() {
        // The 4000-character window can start inside a quoted span, leaving one quote unpaired.
        let v = run(" \"sehr gut\" bewertet.", after: "gut\" und wurde als")
        #expect(v.text == " \"sehr gut\" bewertet.")
        #expect(v.cut == nil)
    }

    @Test func aStraightQuoteAfterADigitInTheGhostIsAnInchMark() {
        let v = run(" 27\" breit und", after: "Der Monitor ist")
        #expect(v.text == " 27\" breit und")
        #expect(v.cut == nil)
    }

    @Test func aGhostThatOpensAQuoteAfterAnInchMarkPrefixIsStillCut() {
        let v = run(" er nennt es \"sehr gut", after: "Der Monitor hat 27\" und wurde als")
        #expect(v.text == " er nennt es")
    }

    @Test func aGhostThatClosesThePrefixQuoteAndOpensANewOneIsCut() {
        let v = run(" und\" dann \"x", after: "Er sagte \"Ja")
        #expect(v.text == " und\" dann")
    }

    @Test func aGhostThatClosesThePrefixQuoteAndLeavesANewOneUnclosedIsCut() {
        let v = run(" Hallo\" und \"neu", after: "Er sagte \"Ja")
        #expect(v.text == " Hallo\" und")
    }

    @Test func aQuotedNumberInsideTheGhostIsKept() {
        let v = run(" \"42\" Punkte", after: "Er schrieb")
        #expect(v.text == " \"42\" Punkte")
        #expect(v.cut == nil)
    }

    @Test func aQuotedNumberSplitAcrossPrefixAndGhostIsKept() {
        let v = run("\" Punkte", after: "Er schrieb \"42")
        #expect(v.text == "\" Punkte")
        #expect(v.cut == nil)
    }
}
