/// Fits the correction overlay's font to the host's own rendering of the misspelled word.
///
/// Hosts such as TextEdit expose no font, so the overlay derives a system font from the line box.
/// The host's real font has other advances, so the red strike ends before or after the host's word
/// and the green replacement looks a different size. The host reports the word's rect, so the
/// ratio of that width to the width the overlay font draws for the same word corrects the size.
/// Pure Core: widths arrive as numbers.
public enum CorrectionFontFit {
    /// Ratios outside this band come from a wrapped or stubbed rect, not from a font difference.
    static let trustedRatio: ClosedRange<Double> = 0.7...1.4
    /// Ratios this close to 1 are measurement noise; the font stays as it is.
    static let noise = 0.02

    /// The factor to apply to the overlay font's point size, or `nil` to keep the font.
    public static func scale(hostWidth: Double, drawnWidth: Double) -> Double? {
        guard hostWidth > 0, drawnWidth > 0 else { return nil }
        let ratio = hostWidth / drawnWidth
        guard trustedRatio.contains(ratio), abs(ratio - 1) > noise else { return nil }
        return ratio
    }
}
