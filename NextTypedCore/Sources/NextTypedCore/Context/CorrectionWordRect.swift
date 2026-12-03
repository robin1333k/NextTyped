/// Decides whether the host's rect for a misspelled word can anchor the inline strike.
///
/// Electron hosts stub the bounds-for-range attribute and answer every range with one constant rect,
/// often with zero size. Such a rect would paint the strike at the screen edge, so it is rejected and
/// the correction falls back to the bubble. Pure Core: geometry arrives as a `GlyphBox`.
public enum CorrectionWordRect {
    /// True when `box` has a positive width and height and the caret did not come from text markers.
    /// On the marker path the range bounds are stubbed, so even a well-formed rect is not trusted.
    public static func isUsable(_ box: GlyphBox, usesMarkerGeometry: Bool) -> Bool {
        !usesMarkerGeometry && box.width > 0 && box.height > 0
    }
}
