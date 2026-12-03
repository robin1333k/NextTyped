import AppKit
import NextTypedCore

/// Decides when the appearance probe runs and hands the overlay the ghost's style.
///
/// `style(forCaret:)` is called only from a paint, which happens only after the context assembler
/// returned a context for the surface. A secure field, window chrome or a disabled app never reaches
/// a paint, so it is never captured and never logs an `[appearance]:` line. The probe runs once per
/// focused field and again after a zoom or viewport change, never per keystroke, and the capture runs
/// off the main thread. The paint that starts a probe uses the fallback; the next paint uses the sample.
@MainActor
final class HostAppearanceController {
    private let isEnabled: () -> Bool
    private var generation = 0
    private var loggedFallbackGeneration = -1
    private var style: GhostStyle?
    private var probeInFlight = false

    init(isEnabled: @escaping () -> Bool) {
        self.isEnabled = isEnabled
    }

    /// A new focused field, or a zoom or viewport change: forget the sample so the next paint measures again.
    func invalidate() {
        generation += 1
        style = nil
    }

    /// The style for this paint, or `nil` for today's rendering.
    func style(forCaret caret: CaretInfo?) -> GhostStyle? {
        guard isEnabled() else { return fallback("off") }
        guard Permissions.hasScreenRecording else { return fallback("no-permission") }
        if let style { return style }
        if let caret, !probeInFlight { startProbe(axRect: caret.axRect) }
        return nil
    }

    private func fallback(_ reason: String) -> GhostStyle? {
        if loggedFallbackGeneration != generation {
            loggedFallbackGeneration = generation
            acLog("[appearance]: fallback reason=%@", reason)
        }
        style = nil
        return nil
    }

    private func startProbe(axRect: CGRect) {
        probeInFlight = true
        let startedIn = generation
        Task.detached(priority: .utility) { [weak self] in
            let sample = await HostAppearanceProbe.sample(forCaret: axRect)
            await self?.finish(sample, startedIn: startedIn)
        }
    }

    private func finish(_ sample: HostAppearanceSample?, startedIn: Int) {
        probeInFlight = false
        guard startedIn == generation else { return }
        guard let sample else {
            acLog("[appearance]: fallback reason=implausible")
            // Remember the failure for this field so a failed capture is not retried per paint.
            style = GhostStyle()
            return
        }
        let derived = GhostAppearance.style(for: sample)
        guard derived.ghost != nil || derived.pointSize != nil else {
            acLog("[appearance]: fallback reason=implausible")
            // Remember the failure for this field so a bad strip is not captured again per paint.
            style = GhostStyle()
            return
        }
        style = derived
        let size = derived.pointSize.map { String(format: "%.1f", $0) } ?? "-"
        let glyph = sample.glyphHeight.map { String(format: "%.1f", $0) } ?? "-"
        acLog("[appearance]: sampled bg=%@ fg=%@ glyph=%@ size=%@",
              Self.hex(sample.background), Self.hex(sample.text), glyph, size)
    }

    private static func hex(_ c: HostAppearanceSample.RGB?) -> String {
        guard let c else { return "-" }
        func b(_ v: Double) -> Int { Int((v * 255).rounded()) }
        return String(format: "#%02X%02X%02X", b(c.r), b(c.g), b(c.b))
    }
}
