import Testing
@testable import NextTypedCore

/// Synthetic RGBA strips, no screen capture. A strip is `width` x `height` pixels at 2 pixels per point.
@Suite struct HostAppearanceReductionTests {
    typealias RGB = HostAppearanceSample.RGB

    private func strip(width: Int, height: Int, background: (UInt8, UInt8, UInt8),
                       ink: (UInt8, UInt8, UInt8), inkRows: Range<Int>, inkColumns: [Int]) -> [UInt8] {
        var bytes = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let isInk = inkRows.contains(y) && inkColumns.contains(x)
                let c = isInk ? ink : background
                let i = (y * width + x) * 4
                bytes[i] = c.0; bytes[i + 1] = c.1; bytes[i + 2] = c.2; bytes[i + 3] = 255
            }
        }
        return bytes
    }

    @Test func whitePageWithBlackGlyphsGivesLightBackgroundAndDarkText() throws {
        // 100 x 40 px, 2 px per point: the caret line is 20 pt. Glyph body rows 14..<28 (14 px = 7 pt),
        // plus a one-pixel-wide ascender stem that reaches up to row 6.
        var bytes = strip(width: 100, height: 40, background: (255, 255, 255), ink: (0, 0, 0),
                          inkRows: 14..<28, inkColumns: Array(stride(from: 4, to: 96, by: 3)))
        for y in 6..<14 { let i = (y * 100 + 4) * 4; bytes[i] = 0; bytes[i + 1] = 0; bytes[i + 2] = 0 }
        let sample = try #require(HostAppearanceReduction.sample(rgba: bytes, width: 100, height: 40,
                                                                  pixelsPerPoint: 2, lineBoxHeight: 20))
        #expect(sample.background == RGB(r: 1, g: 1, b: 1).rounded())
        #expect(sample.text == RGB(r: 0, g: 0, b: 0).rounded())
        #expect(sample.glyphMetric == .xHeight)
        #expect(sample.glyphHeight == 7)
        #expect(sample.lineBoxHeight == 20)
    }

    @Test func antiAliasedEdgesDoNotLightenTheTextColour() throws {
        // Thin black text on white: each glyph is one black core column flanked by two grey edge columns,
        // so grey pixels outnumber black ones two to one.
        let width = 100, height = 40
        var bytes = strip(width: width, height: height, background: (255, 255, 255), ink: (0, 0, 0),
                          inkRows: 14..<28, inkColumns: Array(stride(from: 4, to: 96, by: 6)))
        for y in 14..<28 {
            for x in stride(from: 4, to: 96, by: 6) {
                for edge in [x - 1, x + 1] {
                    let i = (y * width + edge) * 4
                    bytes[i] = 0xA6; bytes[i + 1] = 0xA6; bytes[i + 2] = 0xA6
                }
            }
        }
        let sample = try #require(HostAppearanceReduction.sample(rgba: bytes, width: width, height: height,
                                                                  pixelsPerPoint: 2, lineBoxHeight: 20))
        let text = try #require(sample.text)
        #expect(text.r < 0.1 && text.g < 0.1 && text.b < 0.1)
    }

    /// Glyphs of one core column with graded edge columns on both sides; edge pixels outnumber core pixels.
    private func antiAliased(background: UInt8, core: UInt8, edges: [UInt8]) -> [UInt8] {
        let width = 120, height = 40
        var bytes = strip(width: width, height: height, background: (background, background, background),
                          ink: (core, core, core), inkRows: 14..<28,
                          inkColumns: Array(stride(from: 8, to: 112, by: 12)))
        for y in 14..<28 {
            for x in stride(from: 8, to: 112, by: 12) {
                for (k, g) in edges.enumerated() {
                    for edge in [x - 1 - k, x + 1 + k] {
                        let i = (y * width + edge) * 4
                        bytes[i] = g; bytes[i + 1] = g; bytes[i + 2] = g
                    }
                }
            }
        }
        return bytes
    }

    @Test func gradedGreyEdgesOutnumberingTheCoreStillGiveNearBlackText() throws {
        let bytes = antiAliased(background: 255, core: 0, edges: [0x40, 0x80, 0xA6])
        let sample = try #require(HostAppearanceReduction.sample(rgba: bytes, width: 120, height: 40,
                                                                  pixelsPerPoint: 2, lineBoxHeight: 20))
        let text = try #require(sample.text)
        #expect(text.r < 0.1 && text.g < 0.1 && text.b < 0.1)
    }

    @Test func gradedEdgesOnDarkBackgroundStillGiveNearWhiteText() throws {
        let bytes = antiAliased(background: 0, core: 255, edges: [0xBF, 0x7F, 0x59])
        let sample = try #require(HostAppearanceReduction.sample(rgba: bytes, width: 120, height: 40,
                                                                  pixelsPerPoint: 2, lineBoxHeight: 20))
        let text = try #require(sample.text)
        #expect(text.r > 0.9 && text.g > 0.9 && text.b > 0.9)
    }

    @Test func darkEditorWithLightGlyphsGivesDarkBackgroundAndLightText() throws {
        let bytes = strip(width: 80, height: 30, background: (30, 30, 30), ink: (212, 212, 212),
                          inkRows: 10..<22, inkColumns: Array(stride(from: 2, to: 78, by: 3)))
        let sample = try #require(HostAppearanceReduction.sample(rgba: bytes, width: 80, height: 30,
                                                                  pixelsPerPoint: 1, lineBoxHeight: 15))
        let bg = try #require(sample.background)
        let text = try #require(sample.text)
        #expect(bg.r < 0.2 && text.r > 0.75)
        #expect(sample.glyphHeight == 12)
    }

    @Test func aStripWithOneColourHasNoTextColourAndNoGlyphHeight() throws {
        let bytes = strip(width: 40, height: 20, background: (250, 250, 250), ink: (0, 0, 0),
                          inkRows: 0..<0, inkColumns: [])
        let sample = try #require(HostAppearanceReduction.sample(rgba: bytes, width: 40, height: 20,
                                                                  pixelsPerPoint: 1, lineBoxHeight: 10))
        #expect(sample.background != nil)
        #expect(sample.text == nil)
        #expect(sample.glyphHeight == nil)
        #expect(GhostAppearance.style(for: sample).colourFallback == .missing)
    }

    @Test func aBufferOfTheWrongSizeYieldsNoSample() {
        #expect(HostAppearanceReduction.sample(rgba: [0, 0, 0, 255], width: 4, height: 4,
                                               pixelsPerPoint: 1, lineBoxHeight: 10) == nil)
        #expect(HostAppearanceReduction.sample(rgba: [], width: 0, height: 0,
                                               pixelsPerPoint: 1, lineBoxHeight: 10) == nil)
    }

    @Test func theSampleFeedsGhostAppearanceEndToEnd() throws {
        let bytes = strip(width: 100, height: 40, background: (255, 255, 255), ink: (0, 0, 0),
                          inkRows: 14..<28, inkColumns: Array(stride(from: 4, to: 96, by: 3)))
        let sample = try #require(HostAppearanceReduction.sample(rgba: bytes, width: 100, height: 40,
                                                                  pixelsPerPoint: 2, lineBoxHeight: 20))
        let style = GhostAppearance.style(for: sample)
        #expect(style.colourFallback == nil)
        let ghost = try #require(style.ghost)
        #expect(ghost.r < 0.7 && ghost.r > 0.3)
    }
}

private extension HostAppearanceSample.RGB {
    /// Components rounded to the 1/255 grid the reduction works on.
    func rounded() -> Self { .init(r: (r * 255).rounded() / 255, g: (g * 255).rounded() / 255, b: (b * 255).rounded() / 255) }
}
