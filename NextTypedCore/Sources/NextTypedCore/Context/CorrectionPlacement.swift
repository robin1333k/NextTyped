/// Where the inline correction overlay sits relative to the host's own word: which characters to
/// measure, how far above the host line bottom the text starts so both baselines agree, and the gap
/// between the struck remainder and the green replacement. Pure Core: numbers in, numbers out.
public enum CorrectionPlacement {
    /// Gap between the struck remainder and the replacement, as a share of the point size. A full
    /// space is about 0.28 of it and reads as a separate word over the host's own letters.
    static let inlineGapShare = 0.15

    /// The host range to measure: the misspelled word only. A boundary the user typed after it
    /// (a space) comes back from the host with a rect wider than the character, which inflated the
    /// fitted font size by about 7 %.
    public static func measuredRange(charactersBack: Int, originalLength: Int) -> (charactersBack: Int, length: Int) {
        (charactersBack, min(max(originalLength, 0), charactersBack))
    }

    /// Whether a word's rect centre lies inside the caret's line, in one top-left coordinate space. A
    /// confusable word sits up to four words left of the caret, so after a wrap it can be on the line
    /// above, where an inline strike would be drawn over the wrong text.
    public static func isOnCaretLine(wordMidY: Double, caretTop: Double, caretHeight: Double) -> Bool {
        guard caretHeight > 0 else { return false }
        return wordMidY >= caretTop && wordMidY <= caretTop + caretHeight
    }

    /// The gap before the replacement, in points.
    public static func inlineGap(pointSize: Double) -> Double {
        max(pointSize, 0) * inlineGapShare
    }

    /// The bottom of the overlay panel in Cocoa coordinates (y up), chosen so the overlay's baseline
    /// lies where the host's does. The host reports no baseline, so it is placed at the same share of
    /// the host line height as the overlay font's own baseline. The view draws its text from the
    /// panel top, so the baseline sits `ascender` under the top, `lineHeight` above the bottom.
    /// `descender` is negative. `nil` for a degenerate host rect, font or panel height; the caller
    /// keeps its top alignment then.
    public static func baselineOriginY(hostBottom: Double, hostHeight: Double,
                                       ascender: Double, descender: Double,
                                       lineHeight: Double) -> Double? {
        let fontHeight = ascender - descender
        guard hostHeight > 0, fontHeight > 0, lineHeight > 0 else { return nil }
        let hostBaseline = hostBottom + hostHeight * (-descender / fontHeight)
        return hostBaseline + ascender - lineHeight
    }
}
