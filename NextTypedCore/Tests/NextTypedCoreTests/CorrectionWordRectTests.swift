import Testing
@testable import NextTypedCore

@Suite("CorrectionWordRect")
struct CorrectionWordRectTests {
    @Test func zeroHeightStubbedRectIsRejected() {
        let box = GlyphBox(minX: 0, midY: 1117, width: 0, height: 0)
        #expect(CorrectionWordRect.isUsable(box, usesMarkerGeometry: false) == false)
    }

    @Test func zeroWidthRectIsRejected() {
        let box = GlyphBox(minX: 40, midY: 300, width: 0, height: 16)
        #expect(CorrectionWordRect.isUsable(box, usesMarkerGeometry: false) == false)
    }

    @Test func markerGeometryRejectsEvenAWellFormedRect() {
        let box = GlyphBox(minX: 40, midY: 300, width: 52, height: 16)
        #expect(CorrectionWordRect.isUsable(box, usesMarkerGeometry: true) == false)
    }

    @Test func wellFormedRectOnACFRangeHostIsKept() {
        let box = GlyphBox(minX: 40, midY: 300, width: 52, height: 16)
        #expect(CorrectionWordRect.isUsable(box, usesMarkerGeometry: false) == true)
    }
}
