import Foundation

/// Reduces a strip of the host's pixels to a `HostAppearanceSample`. Pure: it takes the raw RGBA bytes
/// the App captured and returns numbers, so synthetic strips test it without a screen. The App drops
/// the image right after this call.
public enum HostAppearanceReduction {
    /// Colour distance (Euclidean, components in 0...1) from the background above which a pixel counts as ink.
    static let inkDistance: Double = 0.35
    /// A row belongs to the glyph body when it holds at least this share of the busiest row's ink pixels.
    static let bodyRowShare: Double = 0.5
    /// An ink pixel belongs to the glyph core when its distance from the background reaches this share of the
    /// largest ink distance. Anti-aliased edge pixels blend glyph and background, so they sit below it.
    static let coreDistanceShare: Double = 0.85

    /// - Parameters:
    ///   - rgba: 8-bit RGBA, row-major, `width * height * 4` bytes. Alpha is ignored.
    ///   - pixelsPerPoint: the capture's backing scale, to turn pixel rows into points.
    ///   - lineBoxHeight: the caret line's height in points, passed through to the sample.
    /// - Returns: `nil` when the buffer does not match its dimensions.
    public static func sample(rgba: [UInt8], width: Int, height: Int, pixelsPerPoint: Double,
                              lineBoxHeight: Double?) -> HostAppearanceSample? {
        guard width > 0, height > 0, pixelsPerPoint > 0, rgba.count == width * height * 4 else { return nil }

        // Background: the most frequent colour on a 4-bits-per-channel grid, averaged over its members.
        var histogram = [Int: Bucket]()
        for p in 0..<(width * height) {
            let i = p * 4
            let key = Int(rgba[i] >> 4) << 8 | Int(rgba[i + 1] >> 4) << 4 | Int(rgba[i + 2] >> 4)
            histogram[key, default: Bucket()].add(rgba[i], rgba[i + 1], rgba[i + 2])
        }
        guard let background = histogram.values.max(by: { $0.count < $1.count })?.mean else { return nil }

        // Ink: pixels clearly different from the background. Text colour: the mean of the ink pixels farthest
        // from the background (the glyph core). The most frequent ink colour would be an anti-aliased edge
        // grey on thin text, because edge pixels outnumber core pixels.
        var inkPixels = [(r: UInt8, g: UInt8, b: UInt8, d: Double)]()
        var rowInk = [Int](repeating: 0, count: height)
        for y in 0..<height {
            for x in 0..<width {
                let i = (y * width + x) * 4
                let c = HostAppearanceSample.RGB(r: Double(rgba[i]) / 255, g: Double(rgba[i + 1]) / 255,
                                                 b: Double(rgba[i + 2]) / 255)
                let d = distance(c, background)
                guard d > inkDistance else { continue }
                rowInk[y] += 1
                inkPixels.append((rgba[i], rgba[i + 1], rgba[i + 2], d))
            }
        }
        var text: HostAppearanceSample.RGB?
        if let farthest = inkPixels.map(\.d).max() {
            var core = Bucket()
            for px in inkPixels where px.d >= farthest * coreDistanceShare { core.add(px.r, px.g, px.b) }
            text = core.mean
        }

        // Glyph body: the longest run of rows holding at least half the busiest row's ink. Ascenders
        // and descenders are sparse rows, so the run is the x-height.
        var glyphHeight: Double?
        var metric: HostAppearanceSample.GlyphMetric?
        if let busiest = rowInk.max(), busiest > 0 {
            let threshold = Double(busiest) * bodyRowShare
            var best = 0, run = 0
            for count in rowInk {
                run = Double(count) >= threshold ? run + 1 : 0
                best = max(best, run)
            }
            glyphHeight = Double(best) / pixelsPerPoint
            metric = .xHeight
        }
        return HostAppearanceSample(background: background, text: text, glyphHeight: glyphHeight,
                                    glyphMetric: metric, lineBoxHeight: lineBoxHeight)
    }

    private struct Bucket {
        var count = 0
        var r = 0, g = 0, b = 0
        mutating func add(_ cr: UInt8, _ cg: UInt8, _ cb: UInt8) { count += 1; r += Int(cr); g += Int(cg); b += Int(cb) }
        var mean: HostAppearanceSample.RGB {
            let n = Double(max(count, 1)) * 255
            return .init(r: Double(r) / n, g: Double(g) / n, b: Double(b) / n)
        }
    }

    private static func distance(_ a: HostAppearanceSample.RGB, _ b: HostAppearanceSample.RGB) -> Double {
        let (dr, dg, db) = (a.r - b.r, a.g - b.g, a.b - b.b)
        return (dr * dr + dg * dg + db * db).squareRoot()
    }
}
