import Foundation
import Testing
@testable import NextTypedCore

/// The readable-ghost layer: a contrast level that darkens or lightens the ghost until it clears
/// WCAG AA (4.5:1), a bubble text scale, and the rule that the macOS Increase Contrast setting wins.
/// The ratio check is written out here, not taken from the code under test.
@Suite struct GhostReadabilityTests {
    typealias RGB = HostAppearanceSample.RGB

    private func ratio(_ a: RGB, _ b: RGB) -> Double {
        func lin(_ c: Double) -> Double { c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        func lum(_ c: RGB) -> Double { 0.2126 * lin(c.r) + 0.7152 * lin(c.g) + 0.0722 * lin(c.b) }
        let (hi, lo) = (max(lum(a), lum(b)), min(lum(a), lum(b)))
        return (hi + 0.05) / (lo + 0.05)
    }

    @Test func higherReachesAAOverAColourGridOnLightAndDarkBackgrounds() {
        let steps = stride(from: 0.0, through: 1.0, by: 0.25).map { $0 }
        let backgrounds = [RGB(r: 1, g: 1, b: 1), RGB(r: 0.118, g: 0.118, b: 0.118),
                           RGB(r: 0.96, g: 0.94, b: 0.85), RGB(r: 0.05, g: 0.1, b: 0.2)]
        for bg in backgrounds {
            for r in steps { for g in steps { for b in steps {
                let out = GhostReadability.colour(RGB(r: r, g: g, b: b), over: bg, level: .higher)
                #expect(ratio(out, bg) >= 4.5, "ghost \(r),\(g),\(b) over \(bg)")
            } } }
        }
    }

    @Test func standardLeavesTheColourUntouched() {
        let c = RGB(r: 0.6, g: 0.6, b: 0.6)
        #expect(GhostReadability.colour(c, over: RGB(r: 1, g: 1, b: 1), level: .standard) == c)
    }

    @Test func higherKeepsAColourThatAlreadyPasses() {
        let c = RGB(r: 0, g: 0, b: 0)
        #expect(GhostReadability.colour(c, over: RGB(r: 1, g: 1, b: 1), level: .higher) == c)
    }

    @Test func higherDarkensOnLightAndLightensOnDark() {
        let grey = RGB(r: 0.6, g: 0.6, b: 0.6)
        let onLight = GhostReadability.colour(grey, over: RGB(r: 1, g: 1, b: 1), level: .higher)
        let dim = RGB(r: 0.4, g: 0.4, b: 0.4)
        let onDark = GhostReadability.colour(dim, over: RGB(r: 0.118, g: 0.118, b: 0.118), level: .higher)
        #expect(onLight.r < 0.6)
        #expect(onDark.r > 0.4)
    }

    @Test func windowBackgroundFallbackIsWhiteInLightAndNearBlackInDark() {
        #expect(GhostReadability.fallbackBackground(isDark: false) == RGB(r: 1, g: 1, b: 1))
        #expect(GhostReadability.fallbackBackground(isDark: true) == RGB(r: 0.118, g: 0.118, b: 0.118))
    }

    @Test func systemSettingWinsOverTheStandardPicker() {
        let r = GhostReadability.resolve(setting: .standard, systemIncreaseContrast: true)
        #expect(r.level == .higher)
        #expect(r.source == .system)
    }

    @Test func pickerAloneGivesHigherFromSettingAndStandardIsDefault() {
        let a = GhostReadability.resolve(setting: .higher, systemIncreaseContrast: false)
        #expect(a.level == .higher)
        #expect(a.source == .setting)
        let b = GhostReadability.resolve(setting: .standard, systemIncreaseContrast: false)
        #expect(b.level == .standard)
        #expect(b.source == .setting)
    }

    @Test func bubbleScalesAreOneOnePointOneFiveAndOnePointThree() {
        #expect(BubbleTextScale.standard.factor == 1.0)
        #expect(BubbleTextScale.larger.factor == 1.15)
        #expect(BubbleTextScale.largest.factor == 1.3)
    }

    @Test func unknownStoredValuesFallBackToStandard() {
        #expect(GhostContrast(stored: nil) == .standard)
        #expect(GhostContrast(stored: "loud") == .standard)
        #expect(GhostContrast(stored: "higher") == .higher)
        #expect(BubbleTextScale(stored: nil) == .standard)
        #expect(BubbleTextScale(stored: "huge") == .standard)
        #expect(BubbleTextScale(stored: "largest") == .largest)
    }
}
