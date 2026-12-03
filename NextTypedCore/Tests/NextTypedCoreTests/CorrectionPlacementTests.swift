import Testing
@testable import NextTypedCore

@Suite("CorrectionPlacement")
struct CorrectionPlacementTests {
    @Test func theMeasuredRangeStopsAtTheWordAndLeavesTheTypedBoundary() {
        // "becuase" is 7 characters; after a typed space the correction reaches 8 back from the caret.
        // The host's rect for a trailing space is wider than the space itself, so only the word is measured.
        let range = CorrectionPlacement.measuredRange(charactersBack: 8, originalLength: 7)
        #expect(range.charactersBack == 8)
        #expect(range.length == 7)
    }

    @Test func withoutABoundaryTheMeasuredRangeIsTheWholeSpan() {
        let range = CorrectionPlacement.measuredRange(charactersBack: 7, originalLength: 7)
        #expect(range.charactersBack == 7)
        #expect(range.length == 7)
    }

    @Test func aFontTheSameHeightAsTheHostLineSitsOnTheHostBottom() {
        // Host line 17 pt tall, font 13 above and 4 below the baseline: baseline 4 pt above the line bottom.
        let y = CorrectionPlacement.baselineOriginY(hostBottom: 100, hostHeight: 17, ascender: 13, descender: -4, lineHeight: 17)
        #expect(y != nil && abs(y! - 100) < 0.001)
    }

    @Test func aFittedLargerFontKeepsTheHostBaseline() {
        // Font scaled up to 19 pt line height (14.5 above, 4.5 below). Top alignment would put its
        // baseline 98 + 4.5 = 102.5, 1.5 pt under the host baseline at 100 + 17 * 4.5 / 19 = 104.03.
        let y = CorrectionPlacement.baselineOriginY(hostBottom: 100, hostHeight: 17, ascender: 14.5, descender: -4.5, lineHeight: 19)
        let baseline = (y ?? 0) + 4.5
        #expect(abs(baseline - (100 + 17.0 * 4.5 / 19.0)) < 0.001)
    }

    @Test func aHostLineTallerThanTheFontStillPutsTheBaselineOnTheHostBaseline() {
        // Host 17 pt, font 13.6 pt (10.6 above, 3 below). The panel is 17 pt tall and the text hangs
        // from its top, so the panel bottom must be baseline + ascender - lineHeight.
        let y = CorrectionPlacement.baselineOriginY(hostBottom: 100, hostHeight: 17, ascender: 10.6, descender: -3, lineHeight: 17)!
        let hostBaseline = 100 + 17.0 * 3 / 13.6
        let drawnBaseline = y + 17 - 10.6   // panel top minus ascender
        #expect(abs(drawnBaseline - hostBaseline) < 0.001)
    }

    @Test func aDegenerateHostRectOrFontGivesNoBaseline() {
        #expect(CorrectionPlacement.baselineOriginY(hostBottom: 100, hostHeight: 0, ascender: 13, descender: -4, lineHeight: 17) == nil)
        #expect(CorrectionPlacement.baselineOriginY(hostBottom: 100, hostHeight: 17, ascender: 0, descender: 0, lineHeight: 17) == nil)
    }

    @Test func theGapBeforeTheReplacementIsAFractionOfThePointSize() {
        #expect(abs(CorrectionPlacement.inlineGap(pointSize: 20) - 3.0) < 0.001)
        #expect(CorrectionPlacement.inlineGap(pointSize: 0) == 0)
    }
}

@Suite("CorrectionPlacement line check")
struct CorrectionPlacementLineTests {
    @Test func aWordInsideTheCaretLineIsOnIt() {
        // Caret line spans y 200...217 (top-left origin); the word centre is at 208.
        #expect(CorrectionPlacement.isOnCaretLine(wordMidY: 208, caretTop: 200, caretHeight: 17))
    }

    @Test func aWordOneLineAboveIsOffTheLine() {
        // The previous line is centred 17 pt higher.
        #expect(!CorrectionPlacement.isOnCaretLine(wordMidY: 191, caretTop: 200, caretHeight: 17))
    }

    @Test func aDegenerateCaretHeightIsOffTheLine() {
        #expect(!CorrectionPlacement.isOnCaretLine(wordMidY: 200, caretTop: 200, caretHeight: 0))
    }
}
