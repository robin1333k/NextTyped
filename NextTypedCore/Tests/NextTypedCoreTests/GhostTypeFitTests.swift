import Testing
@testable import NextTypedCore

/// Values come from the TextEdit font matrix measured in the VM (eval/overlay-font/REPORT.md):
/// the host's rendered width for "Hund" and the line box it reported.
@Suite struct GhostTypeFitTests {
    @Test func noZoomWhenRenderedWidthMatchesTheLogicalFont() {
        // Helvetica 14 pt at 100 %: 30.96 pt rendered, 30.9 pt drawn by the logical font.
        #expect(GhostTypeFit.zoom(renderedWidth: 30.96, logicalWidth: 30.9) == 1)
    }

    @Test func zoomOfOneAndAHalfFromWidth() {
        #expect(GhostTypeFit.zoom(renderedWidth: 46.4, logicalWidth: 30.9) == 46.4 / 30.9)
    }

    @Test func zoomOfThreeQuarters() {
        #expect(GhostTypeFit.zoom(renderedWidth: 23.2, logicalWidth: 30.9) == 23.2 / 30.9)
    }

    @Test func lineSpacingDoesNotChangeTheZoom() {
        // The width does not depend on the line height, so a 1.5 line spacing reads as zoom 1.
        #expect(GhostTypeFit.zoom(renderedWidth: 30.9, logicalWidth: 30.9) == 1)
    }

    @Test func untrustedWidthsGiveNoZoom() {
        #expect(GhostTypeFit.zoom(renderedWidth: 0, logicalWidth: 30) == nil)
        #expect(GhostTypeFit.zoom(renderedWidth: 30, logicalWidth: 0) == nil)
        // A rect that spans a wrapped line is far wider than the text it measures.
        #expect(GhostTypeFit.zoom(renderedWidth: 400, logicalWidth: 30) == nil)
    }

    @Test func pointSizeFollowsTheZoom() {
        #expect(GhostTypeFit.pointSize(logicalSize: 14, zoom: 1.5) == 21)
        #expect(GhostTypeFit.pointSize(logicalSize: 14, zoom: nil) == 14)
    }

    @Test func baselineDropAtLineSpacingOneAndAHalf() {
        // Helvetica 14 pt: ascender 12.99, descender -3.03, no leading; the host line box was 25.5.
        // The host baseline is 22.5 from the line top, so the ghost panel drops 9.5 and its baseline
        // lands at 9.5 + 12.99 = 22.49.
        let drop = GhostTypeFit.baselineDrop(hostLineHeight: 25.5, fontAscender: 12.99, fontDescender: -3.03, fontLeading: 0)
        #expect(abs(drop - 9.48) < 0.01)
    }

    @Test func baselineDropAtSingleSpacingIsTheRoundingGap() {
        // Line box 17, font height 16.02: about one point, and the host baseline is 14 from the top.
        let drop = GhostTypeFit.baselineDrop(hostLineHeight: 17, fontAscender: 12.99, fontDescender: -3.03, fontLeading: 0)
        #expect(abs(drop - 0.98) < 0.01)
    }

    @Test func baselineDropMatchesTheGuestMeasurementsAtEverySpacingAndSize() {
        // VM guest, TextEdit, fake engine (scenarios ghost-font-line-spacing*). Per case: the
        // host line box, the host font's ascender and descender as logged by `[overlay]: ghost-font`, and
        // the drop the measured host baseline needs (baseline below the line top minus the ascender).
        // The measured baselines are 11, 14, 18.5 and 22.5 below the line top.
        let cases: [(box: Double, asc: Double, desc: Double, needed: Double)] = [
            (14, 9.24, -2.76, 1.76),     // 12 pt, single spacing
            (17, 10.78, -3.22, 3.22),    // 14 pt, single spacing
            (22, 13.86, -4.14, 4.64),    // 18 pt, single spacing
            (25.5, 10.78, -3.22, 11.72), // 14 pt, line spacing 1.5
        ]
        for c in cases {
            let drop = GhostTypeFit.baselineDrop(hostLineHeight: c.box, fontAscender: c.asc, fontDescender: c.desc, fontLeading: 0)
            #expect(abs(drop - c.needed) < 1.0, "box \(c.box): drop \(drop), needed \(c.needed)")
        }
    }

    @Test func baselineDropIsNeverNegative() {
        #expect(GhostTypeFit.baselineDrop(hostLineHeight: 10, fontAscender: 12.99, fontDescender: -3.03, fontLeading: 0) == 0)
        #expect(GhostTypeFit.baselineDrop(hostLineHeight: 0, fontAscender: 12.99, fontDescender: -3.03, fontLeading: 0) == 0)
    }

    @Test func lineBoxDerivationOvershootsAtLineSpacingOneAndAHalfButTheHostFontDoesNot() {
        // The measured row: Helvetica 14 pt, line spacing 1.5, line box 25.5. Deriving the size from the
        // line box gave 20.91 (6.91 pt too large); the host's logical size with the measured zoom gives 14.
        #expect(abs(GhostFontMetrics.pointSize(forLineHeight: 25.5) - 20.91) < 0.01)
        let zoom = GhostTypeFit.zoom(renderedWidth: 30.96, logicalWidth: 30.9)
        #expect(GhostTypeFit.pointSize(logicalSize: 14, zoom: zoom) == 14)
    }
}
