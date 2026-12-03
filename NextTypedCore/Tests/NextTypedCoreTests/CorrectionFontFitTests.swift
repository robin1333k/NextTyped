import Testing
@testable import NextTypedCore

@Suite("CorrectionFontFit")
struct CorrectionFontFitTests {
    @Test func overlayWiderThanHostShrinksTheFont() {
        // Host draws "Strase" 40 pt wide, the derived system font draws it 48 pt wide.
        let scale = CorrectionFontFit.scale(hostWidth: 40, drawnWidth: 48)
        #expect(abs((scale ?? 0) - 40.0 / 48.0) < 0.0001)
    }

    @Test func overlayNarrowerThanHostGrowsTheFont() {
        let scale = CorrectionFontFit.scale(hostWidth: 54, drawnWidth: 48)
        #expect(abs((scale ?? 0) - 1.125) < 0.0001)
    }

    @Test func withinTwoPercentKeepsTheFont() {
        #expect(CorrectionFontFit.scale(hostWidth: 48.5, drawnWidth: 48) == nil)
    }

    @Test func aRatioFarOutsideTheBandIsNotTrusted() {
        // A host rect twice the drawn width is a wrapped or stubbed rect, not a font difference.
        #expect(CorrectionFontFit.scale(hostWidth: 96, drawnWidth: 48) == nil)
        #expect(CorrectionFontFit.scale(hostWidth: 20, drawnWidth: 48) == nil)
    }

    @Test func nonPositiveWidthsGiveNoScale() {
        #expect(CorrectionFontFit.scale(hostWidth: 0, drawnWidth: 48) == nil)
        #expect(CorrectionFontFit.scale(hostWidth: 40, drawnWidth: 0) == nil)
    }
}
