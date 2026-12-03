/// Sizes and places the continuation ghost from the host's own font, for hosts that name it.
///
/// TextEdit reports its font as an `AXFont` dictionary (name and logical size), not as an `NSFont`,
/// and `AXBoundsForRange` returns the rendered geometry. Two things differ between the two:
///
/// - **View zoom** scales the glyphs, so the logical size is not the rendered size. The width of a few
///   rendered characters, against the width the logical font draws for them, gives the zoom. The line
///   box cannot, because line spacing grows it too (a 1.5 line spacing and a 150 % zoom both make the
///   line box about 1.5 times taller).
/// - **Line spacing** grows the line box above the text: the baseline stays the same distance from the
///   line bottom, so the ghost sits lower in its line than the font's own height says.
///
/// Pure Core: numbers in, numbers out.
public enum GhostTypeFit {
    /// Zooms outside this band come from a wrapped or stubbed rect, not from a view zoom.
    static let trustedZoom: ClosedRange<Double> = 0.25...5
    /// Zooms this close to 1 are measurement noise (kerning, rounding); the zoom stays 1.
    static let noise = 0.04

    /// The view zoom, from the width the host rendered for some characters and the width the host's
    /// logical font draws for the same characters. `nil` when either width is unusable or the ratio
    /// is outside the trusted band, so the caller keeps the logical size.
    public static func zoom(renderedWidth: Double, logicalWidth: Double) -> Double? {
        guard renderedWidth > 0, logicalWidth > 0 else { return nil }
        let ratio = renderedWidth / logicalWidth
        guard trustedZoom.contains(ratio) else { return nil }
        return abs(ratio - 1) <= noise ? 1 : ratio
    }

    /// The ghost's point size: the host's logical size times the zoom (1 when the zoom is unknown).
    public static func pointSize(logicalSize: Double, zoom: Double?) -> Double {
        max(logicalSize, 0) * (zoom ?? 1)
    }

    /// How far below the top of the host's line box the ghost panel starts, so the ghost's baseline
    /// lands on the host's. The host puts spare line height above the text, so the baseline is the
    /// font's own descent plus leading above the line bottom. `fontLeading` is not negative;
    /// `fontDescender` is negative, as `NSFont.descender`. Never negative: a ghost font taller
    /// than the host line keeps top alignment.
    public static func baselineDrop(hostLineHeight: Double, fontAscender: Double,
                                    fontDescender: Double, fontLeading: Double) -> Double {
        let fontHeight = fontAscender - fontDescender + max(fontLeading, 0)
        guard hostLineHeight > 0, fontHeight > 0 else { return 0 }
        return max(hostLineHeight - fontHeight, 0)
    }
}
