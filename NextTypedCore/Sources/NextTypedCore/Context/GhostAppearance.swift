import Foundation
/// One reduction of the host's pixels around the caret: the two colours and the glyph size. The
/// App measures it; this file only decides what the ghost looks like. Plain `Double`s, no AppKit or
/// CoreGraphics types, like `GhostFontMetrics`.
public struct HostAppearanceSample: Equatable, Sendable {
    /// A colour in sRGB, each component in 0...1.
    public struct RGB: Equatable, Sendable {
        public var r: Double
        public var g: Double
        public var b: Double
        public init(r: Double, g: Double, b: Double) { self.r = r; self.g = g; self.b = b }
        var isInRange: Bool { [r, g, b].allSatisfy { $0 >= 0 && $0 <= 1 } }
    }

    /// Which glyph height `glyphHeight` holds.
    public enum GlyphMetric: Equatable, Sendable { case capHeight, xHeight }

    public var background: RGB?
    public var text: RGB?
    /// Measured glyph height in points.
    public var glyphHeight: Double?
    public var glyphMetric: GlyphMetric?
    /// The host's line box height in points (the AX rect of the caret line).
    public var lineBoxHeight: Double?

    public init(background: RGB?, text: RGB?, glyphHeight: Double?, glyphMetric: GlyphMetric?, lineBoxHeight: Double?) {
        self.background = background
        self.text = text
        self.glyphHeight = glyphHeight
        self.glyphMetric = glyphMetric
        self.lineBoxHeight = lineBoxHeight
    }
}

/// The ghost's look derived from a `HostAppearanceSample`. A `nil` part means "keep the current
/// path" (the system secondary colour, the line-box font size), and its fallback names why.
public struct GhostStyle: Equatable, Sendable {
    public struct RGBA: Equatable, Sendable {
        public var r: Double
        public var g: Double
        public var b: Double
        public var a: Double
        public init(r: Double, g: Double, b: Double, a: Double) { self.r = r; self.g = g; self.b = b; self.a = a }
    }

    /// Why a part fell back. The App logs the raw value.
    public enum Fallback: String, Equatable, Sendable { case missing, implausible }

    public var ghost: RGBA?
    public var bubble: RGBA?
    public var pointSize: Double?
    public var colourFallback: Fallback?
    public var sizeFallback: Fallback?

    /// A style that changes nothing: every part `nil`.
    public init() {}
}

public enum GhostAppearance {
    /// Share of the way from the text colour toward the background that makes the ghost read as
    /// secondary text.
    public static let secondaryBlend: Double = 0.5
    /// Lowest WCAG contrast ratio the ghost may have against the background or the bubble. The
    /// system secondary colour reaches only 1.09:1 on `#1E1E1E`; 2.5:1 is readable yet still
    /// clearly fainter than body text.
    public static let contrastFloor: Double = 2.5
    /// Text and background closer than this contrast ratio cannot be told apart, so the probe
    /// probably hit a gradient, an image or the wrong pixels.
    public static let indistinguishableContrast: Double = 1.5
    /// How far the bubble's fill moves from the background toward the text colour.
    public static let bubbleTint: Double = 0.08
    public static let bubbleAlpha: Double = 0.92
    /// Cap height over point size for the system font (SF Pro: 1443 of 2048 units, 0.7046).
    public static let capHeightRatio: Double = 0.705
    /// x-height over point size for the system font (SF Pro: 1082 of 2048 units, 0.5283).
    public static let xHeightRatio: Double = 0.528
    /// A glyph height outside this share of the line box was measured wrongly.
    public static let plausibleGlyphShare: ClosedRange<Double> = 0.3...1.0

    public static func style(for sample: HostAppearanceSample) -> GhostStyle {
        var style = GhostStyle()
        applyColour(sample, to: &style)
        applySize(sample, to: &style)
        return style
    }

    private static func applyColour(_ sample: HostAppearanceSample, to style: inout GhostStyle) {
        guard let bg = sample.background, let text = sample.text else {
            style.colourFallback = .missing
            return
        }
        guard bg.isInRange, text.isInRange, contrast(bg, text) >= indistinguishableContrast else {
            style.colourFallback = .implausible
            return
        }
        let bubbleRGB = mix(bg, text, tint: bubbleTint)
        // Start at the secondary blend and move toward the text until both surfaces clear the floor.
        var blend = secondaryBlend
        var ghost = mix(text, bg, tint: blend)
        while blend > 0, contrast(ghost, bg) < contrastFloor || contrast(ghost, bubbleRGB) < contrastFloor {
            blend = max(0, blend - 0.05)
            ghost = mix(text, bg, tint: blend)
        }
        style.ghost = .init(r: ghost.r, g: ghost.g, b: ghost.b, a: 1)
        style.bubble = .init(r: bubbleRGB.r, g: bubbleRGB.g, b: bubbleRGB.b, a: bubbleAlpha)
    }

    private static func applySize(_ sample: HostAppearanceSample, to style: inout GhostStyle) {
        guard let glyph = sample.glyphHeight, let metric = sample.glyphMetric,
              let line = sample.lineBoxHeight else {
            style.sizeFallback = .missing
            return
        }
        guard line > 0, plausibleGlyphShare.contains(glyph / line) else {
            style.sizeFallback = .implausible
            return
        }
        let ratio = metric == .capHeight ? capHeightRatio : xHeightRatio
        style.pointSize = max(glyph / ratio, GhostFontMetrics.minimumPointSize)
    }

    /// `from` moved `tint` of the way toward `to`.
    private static func mix(_ from: HostAppearanceSample.RGB, _ to: HostAppearanceSample.RGB, tint: Double)
        -> HostAppearanceSample.RGB {
        .init(r: from.r + (to.r - from.r) * tint,
              g: from.g + (to.g - from.g) * tint,
              b: from.b + (to.b - from.b) * tint)
    }

    private static func luminance(_ c: HostAppearanceSample.RGB) -> Double {
        func lin(_ v: Double) -> Double { v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        return 0.2126 * lin(c.r) + 0.7152 * lin(c.g) + 0.0722 * lin(c.b)
    }

    static func contrast(_ a: HostAppearanceSample.RGB, _ b: HostAppearanceSample.RGB) -> Double {
        let (la, lb) = (luminance(a), luminance(b))
        return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
    }
}
