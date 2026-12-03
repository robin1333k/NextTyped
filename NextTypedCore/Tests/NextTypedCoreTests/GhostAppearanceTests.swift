import Foundation
import Testing
@testable import NextTypedCore

/// `GhostAppearance.style(for:)` turns a measurement of the host's pixels into the ghost's look.
/// Expected values come from the rule (blend halfway toward the background, 2.5:1 floor, SF cap
/// height 0.705 em), and the contrast check below is a separate WCAG formula, not the code's helper.
@Suite struct GhostAppearanceTests {
    typealias RGB = HostAppearanceSample.RGB

    /// WCAG 2.x contrast ratio, written out here on purpose.
    private func contrast(_ a: (Double, Double, Double), _ b: (Double, Double, Double)) -> Double {
        func lin(_ c: Double) -> Double { c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        func lum(_ c: (Double, Double, Double)) -> Double { 0.2126 * lin(c.0) + 0.7152 * lin(c.1) + 0.0722 * lin(c.2) }
        let (hi, lo) = (max(lum(a), lum(b)), min(lum(a), lum(b)))
        return (hi + 0.05) / (lo + 0.05)
    }

    private func sample(bg: RGB, text: RGB, glyph: Double? = nil,
                        metric: HostAppearanceSample.GlyphMetric? = nil, line: Double? = 22) -> HostAppearanceSample {
        HostAppearanceSample(background: bg, text: text, glyphHeight: glyph, glyphMetric: metric, lineBoxHeight: line)
    }

    @Test func whiteTextOnNearBlackGivesALightGhostAboveTheFloor() throws {
        let bg = RGB(r: 0.05, g: 0.05, b: 0.05)
        let style = GhostAppearance.style(for: sample(bg: bg, text: RGB(r: 1, g: 1, b: 1)))
        let ghost = try #require(style.ghost)
        #expect(abs(ghost.r - 0.525) < 0.001)   // halfway between 1.0 and 0.05
        #expect(contrast((ghost.r, ghost.g, ghost.b), (0.05, 0.05, 0.05)) >= 2.5)
        #expect(style.colourFallback == nil)
    }

    @Test func blackTextOnWhiteGivesADarkGhostLighterThanTheText() throws {
        let style = GhostAppearance.style(for: sample(bg: RGB(r: 1, g: 1, b: 1), text: RGB(r: 0, g: 0, b: 0)))
        let ghost = try #require(style.ghost)
        #expect(abs(ghost.r - 0.5) < 0.001)     // halfway between 0 and 1
        #expect(ghost.r > 0)
        #expect(contrast((ghost.r, ghost.g, ghost.b), (1, 1, 1)) >= 2.5)
        #expect(ghost.a == 1)
    }

    @Test func whiteWebPageUnderADarkSystemGivesADarkGhost() throws {
        // A dark system draws near-white text by default, but the page is white with dark text.
        let style = GhostAppearance.style(for: sample(bg: RGB(r: 1, g: 1, b: 1), text: RGB(r: 0.13, g: 0.13, b: 0.13)))
        let ghost = try #require(style.ghost)
        #expect(ghost.r < 0.6)
        #expect(contrast((ghost.r, ghost.g, ghost.b), (1, 1, 1)) >= 2.5)
    }

    @Test func aLowContrastBlendMovesTowardTheText() throws {
        // Mid-grey text on white: the halfway blend (0.8) sits at about 1.5:1, below the floor.
        let style = GhostAppearance.style(for: sample(bg: RGB(r: 1, g: 1, b: 1), text: RGB(r: 0.6, g: 0.6, b: 0.6)))
        let ghost = try #require(style.ghost)
        #expect(ghost.r < 0.8)
        #expect(contrast((ghost.r, ghost.g, ghost.b), (1, 1, 1)) >= 2.5)
    }

    @Test func bubbleKeepsTheGhostReadable() throws {
        let style = GhostAppearance.style(for: sample(bg: RGB(r: 1, g: 1, b: 1), text: RGB(r: 0, g: 0, b: 0)))
        let ghost = try #require(style.ghost)
        let bubble = try #require(style.bubble)
        #expect(bubble.a == 0.92)
        #expect(contrast((ghost.r, ghost.g, ghost.b), (bubble.r, bubble.g, bubble.b)) >= 2.5)
    }

    @Test func capHeightOf11Point5On22PointLineGives16Point31() throws {
        // 11.5 / 0.705 = 16.3120...
        let style = GhostAppearance.style(for: sample(bg: RGB(r: 1, g: 1, b: 1), text: RGB(r: 0, g: 0, b: 0),
                                                      glyph: 11.5, metric: .capHeight, line: 22))
        let size = try #require(style.pointSize)
        #expect(abs(size - 16.312) < 0.01)
    }

    @Test func xHeightOf8PointGives15Point15() throws {
        // 8 / 0.528 = 15.1515...
        let style = GhostAppearance.style(for: sample(bg: RGB(r: 1, g: 1, b: 1), text: RGB(r: 0, g: 0, b: 0),
                                                      glyph: 8, metric: .xHeight, line: 22))
        let size = try #require(style.pointSize)
        #expect(abs(size - 15.152) < 0.01)
    }

    @Test func tinyMeasuredSizeIsClampedToTheMinimum() throws {
        // 5 pt cap height on a 14 pt line box is plausible (0.36) and gives 7.09 pt, clamped to 11.
        let style = GhostAppearance.style(for: sample(bg: RGB(r: 1, g: 1, b: 1), text: RGB(r: 0, g: 0, b: 0),
                                                      glyph: 5, metric: .capHeight, line: 14))
        #expect(style.pointSize == 11)
    }

    @Test func glyphHeightOf2PointOn22PointLineIsImplausible() {
        let style = GhostAppearance.style(for: sample(bg: RGB(r: 1, g: 1, b: 1), text: RGB(r: 0, g: 0, b: 0),
                                                      glyph: 2, metric: .capHeight, line: 22))
        #expect(style.pointSize == nil)
        #expect(style.sizeFallback == .implausible)
        #expect(style.ghost != nil)             // the colour part still works
    }

    @Test func glyphTallerThanTheLineBoxIsImplausible() {
        let style = GhostAppearance.style(for: sample(bg: RGB(r: 1, g: 1, b: 1), text: RGB(r: 0, g: 0, b: 0),
                                                      glyph: 23, metric: .xHeight, line: 22))
        #expect(style.sizeFallback == .implausible)
    }

    @Test func textAndBackgroundTooCloseToTellApartFallBack() {
        let style = GhostAppearance.style(for: sample(bg: RGB(r: 0.5, g: 0.5, b: 0.5), text: RGB(r: 0.52, g: 0.52, b: 0.52)))
        #expect(style.ghost == nil)
        #expect(style.bubble == nil)
        #expect(style.colourFallback == .implausible)
    }

    @Test func missingFieldsFallBackWithReasonMissing() {
        let empty = HostAppearanceSample(background: nil, text: nil, glyphHeight: nil, glyphMetric: nil, lineBoxHeight: nil)
        let style = GhostAppearance.style(for: empty)
        #expect(style.ghost == nil)
        #expect(style.pointSize == nil)
        #expect(style.colourFallback == .missing)
        #expect(style.sizeFallback == .missing)
    }

    @Test func outOfRangeColourComponentsAreImplausible() {
        let style = GhostAppearance.style(for: sample(bg: RGB(r: 1.4, g: 1, b: 1), text: RGB(r: 0, g: 0, b: 0)))
        #expect(style.colourFallback == .implausible)
    }
}
