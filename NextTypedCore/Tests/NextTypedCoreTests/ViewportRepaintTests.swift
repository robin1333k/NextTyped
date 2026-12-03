import Testing
@testable import NextTypedCore

@Suite struct ViewportRepaintTests {
    private let correction = Presentation.correction(
        Correction(original: "teh", replacement: "the", charactersBackFromCaret: 3))

    @Test func nothingOnScreenIsIgnored() {
        #expect(ViewportRepaint.verdict(presentation: .none, paintHeld: false) == .ignore(.nothingShown))
    }

    @Test func aVisibleGhostIsRepositioned() {
        #expect(ViewportRepaint.verdict(presentation: correction, paintHeld: false) == .reposition)
    }

    @Test func aGhostThePaintDelayHoldsIsNotOnScreenSoItIsNotRepositioned() {
        #expect(ViewportRepaint.verdict(presentation: correction, paintHeld: true) == .ignore(.paintHeld))
    }

    @Test func gateTokensAreStable() {
        #expect(ViewportRepaint.IgnoreReason.paintHeld.rawValue == "paint-held")
        #expect(ViewportRepaint.IgnoreReason.nothingShown.rawValue == "nothing-shown")
    }
}
