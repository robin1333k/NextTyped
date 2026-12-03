import AppKit
import CoreGraphics
import NextTypedCore
import ScreenCaptureKit

/// Captures one small rectangle of the host's pixels beside the caret and reduces it to a
/// `HostAppearanceSample`. The image lives only inside `sample`: it is reduced in memory and dropped,
/// never written anywhere, and nothing about it is logged.
///
/// The capture is a system boundary and stays thin; every decision about the pixels is
/// `HostAppearanceReduction`, which the Core tests cover with synthetic strips.
enum HostAppearanceProbe {
    /// Windows of these apps never appear in the capture: our own (the ghost must not measure
    /// itself), and password managers and similar apps.
    private static func excludedBundleIDs() -> Set<String> {
        var ids = ScreenOCRSettings.credentialBundleIDs
        if let own = Bundle.main.bundleIdentifier { ids.insert(own) }
        return ids
    }

    /// The caret line box widened to the left of the caret by a few character widths, in AX
    /// (top-left origin, global) coordinates. Text just typed sits there, so it holds glyphs.
    static func captureRect(forCaret axRect: CGRect) -> CGRect {
        let width = max(axRect.height * 2.5, 24)
        return CGRect(x: axRect.minX - width, y: axRect.minY, width: width, height: axRect.height)
    }

    /// Captures the strip left of the caret and reduces it. `nil` when the capture or the reduction fails.
    static func sample(forCaret axRect: CGRect) async -> HostAppearanceSample? {
        guard axRect.height > 0 else { return nil }
        let rect = captureRect(forCaret: axRect)
        guard let content = try? await SCShareableContent.excludingDesktopWindows(
            false, onScreenWindowsOnly: true) else { return nil }
        guard let display = content.displays.first(where: {
            CGDisplayBounds($0.displayID).contains(CGPoint(x: rect.midX, y: rect.midY))
        }) else { return nil }

        let bounds = CGDisplayBounds(display.displayID)
        let local = rect.intersection(bounds).offsetBy(dx: -bounds.minX, dy: -bounds.minY)
        guard !local.isNull, local.width >= 4, local.height >= 4 else { return nil }

        let excluded = excludedBundleIDs()
        let apps = content.applications.filter { excluded.contains($0.bundleIdentifier) }
        let filter = SCContentFilter(display: display, excludingApplications: apps, exceptingWindows: [])
        let scale = NSScreen.screens.first {
            ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?
                .uint32Value == display.displayID
        }?.backingScaleFactor ?? 2
        let config = SCStreamConfiguration()
        config.sourceRect = local
        config.width = max(1, Int((local.width * scale).rounded()))
        config.height = max(1, Int((local.height * scale).rounded()))
        config.showsCursor = false

        guard let image = try? await SCScreenshotManager.captureImage(
            contentFilter: filter, configuration: config) else { return nil }
        return reduce(image, pixelsPerPoint: Double(scale), lineBoxHeight: Double(axRect.height))
    }

    /// Redraws the image as 8-bit sRGB RGBA in memory and reduces it. The buffer goes out of scope on return.
    private static func reduce(_ image: CGImage, pixelsPerPoint: Double, lineBoxHeight: Double) -> HostAppearanceSample? {
        let (w, h) = (image.width, image.height)
        guard w > 0, h > 0, let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        let drawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let ctx = CGContext(data: buffer.baseAddress, width: w, height: h, bitsPerComponent: 8,
                                      bytesPerRow: w * 4, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard drawn else { return nil }
        return HostAppearanceReduction.sample(rgba: bytes, width: w, height: h,
                                              pixelsPerPoint: pixelsPerPoint, lineBoxHeight: lineBoxHeight)
    }
}
