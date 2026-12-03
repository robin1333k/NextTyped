import Foundation

/// How readable the ghost text is. `higher` moves the ghost colour until it clears WCAG AA.
public enum GhostContrast: String, Equatable, Sendable, CaseIterable {
    case standard, higher

    /// A stored value that is missing or unknown means `standard`.
    public init(stored: String?) {
        self = stored.flatMap(GhostContrast.init(rawValue:)) ?? .standard
    }
}

/// Size step for the text in the suggestion bubble. The inline ghost keeps the host font size.
public enum BubbleTextScale: String, Equatable, Sendable, CaseIterable {
    case standard, larger, largest

    public var factor: Double {
        switch self {
        case .standard: return 1.0
        case .larger: return 1.15
        case .largest: return 1.3
        }
    }

    public init(stored: String?) {
        self = stored.flatMap(BubbleTextScale.init(rawValue:)) ?? .standard
    }
}

/// The opt-in readability layer on top of the ghost's colour. Pure: the App reads the macOS
/// setting and the picker, and draws the result.
public enum GhostReadability {
    public typealias RGB = HostAppearanceSample.RGB

    /// WCAG AA for normal text.
    public static let aaContrast: Double = 4.5

    public enum Source: String, Equatable, Sendable { case system, setting }

    public struct Resolved: Equatable, Sendable {
        public var level: GhostContrast
        public var source: Source
    }

    /// The macOS Increase Contrast setting makes the level `higher` whatever the picker says.
    public static func resolve(setting: GhostContrast, systemIncreaseContrast: Bool) -> Resolved {
        systemIncreaseContrast ? Resolved(level: .higher, source: .system)
                               : Resolved(level: setting, source: .setting)
    }

    /// Window background when no host sample exists: white in light mode, `#1E1E1E` in dark mode.
    public static func fallbackBackground(isDark: Bool) -> RGB {
        isDark ? RGB(r: 0.118, g: 0.118, b: 0.118) : RGB(r: 1, g: 1, b: 1)
    }

    /// `colour` for the level. `higher` moves it toward black on a light background and toward
    /// white on a dark one, in small steps, until it reaches 4.5:1 against `background`.
    public static func colour(_ colour: RGB, over background: RGB, level: GhostContrast) -> RGB {
        guard level == .higher else { return colour }
        guard GhostAppearance.contrast(colour, background) < aaContrast else { return colour }
        let darken = luminance(background) > 0.18
        let target: RGB = darken ? RGB(r: 0, g: 0, b: 0) : RGB(r: 1, g: 1, b: 1)
        var amount = 0.0
        var out = colour
        while amount < 1, GhostAppearance.contrast(out, background) < aaContrast {
            amount = min(1, amount + 0.02)
            out = RGB(r: colour.r + (target.r - colour.r) * amount,
                      g: colour.g + (target.g - colour.g) * amount,
                      b: colour.b + (target.b - colour.b) * amount)
        }
        return out
    }

    private static func luminance(_ c: RGB) -> Double {
        func lin(_ v: Double) -> Double { v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        return 0.2126 * lin(c.r) + 0.7152 * lin(c.g) + 0.0722 * lin(c.b)
    }
}
