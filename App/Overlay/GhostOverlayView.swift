import AppKit
import NextTypedCore

/// Draws the overlay content:
///  - `.continuation`: gray ghost text after the caret (inline), or readable text inside
///    a rounded bubble when there's no inline room.
///  - `.correction`: only the WRONG remainder of the word gets a red strikethrough line.
///    Inline, the wrong letters are invisible (just the line over the host's own text);
///    in a bubble (nothing behind it) they're drawn red so the strike is visible.
/// Background is fully transparent except the bubble's chip.
final class GhostOverlayView: NSView {
    enum Presentation: Equatable {
        case none
        case continuation(text: String)
        case correction(original: String, replacement: String)
    }

    var presentation: Presentation = .none {
        didSet { invalidateIntrinsicContentSize(); needsDisplay = true }
    }
    var matchedFont: NSFont = .systemFont(ofSize: 13) {
        didSet { invalidateIntrinsicContentSize(); needsDisplay = true }
    }
    /// When true, paint inside a rounded chip with padding (the below/above-line bubble).
    var isBubble = false {
        didSet { invalidateIntrinsicContentSize(); needsDisplay = true }
    }
    /// Wrap the text within this width (the text content width). nil = single line.
    var maxTextWidth: CGFloat? {
        didSet { invalidateIntrinsicContentSize(); needsDisplay = true }
    }
    /// Indent of the first wrapped line (inline-wrapped continuation starts at the caret;
    /// subsequent lines wrap back to the panel's left = the document's left margin).
    var firstLineIndent: CGFloat = 0 {
        didSet { invalidateIntrinsicContentSize(); needsDisplay = true }
    }
    /// `higher` swaps the faint ghost colour for one that reaches 4.5:1 against its background.
    var contrast: GhostContrast = .standard {
        didSet { needsDisplay = true }
    }
    /// Size step for the bubble's text. The inline ghost keeps the host font.
    var bubbleScale: Double = 1.0 {
        didSet { invalidateIntrinsicContentSize(); needsDisplay = true }
    }
    /// The ghost and bubble colours measured from the host (opt-in appearance matching). `nil` keeps
    /// the system colours, which is what every paint does with the toggle off.
    var hostStyle: GhostStyle? {
        didSet { needsDisplay = true }
    }
    private let bubblePadding = NSSize(width: 8, height: 4)

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }

    /// The font the text is drawn in: the host-matched font, enlarged in the bubble only.
    private var drawFont: NSFont {
        guard isBubble, bubbleScale != 1 else { return matchedFont }
        return NSFont(descriptor: matchedFont.fontDescriptor, size: matchedFont.pointSize * bubbleScale)
            ?? matchedFont
    }

    private var isDarkAppearance: Bool {
        effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    }

    /// The ghost colour for the current contrast level. `standard` is the colour the overlay always
    /// used. `higher` is opaque and reaches 4.5:1 against the bubble chip or the window background.
    var ghostTextColour: NSColor {
        if let ghost = hostStyle?.ghost { return hostGhostColour(ghost) }
        let standard = isBubble
            ? NSColor.secondaryLabelColor
            : NSColor.secondaryLabelColor.withAlphaComponent(0.55)
        guard contrast == .higher else { return standard }
        var base = GhostReadability.RGB(r: 0.5, g: 0.5, b: 0.5)
        var chip = GhostReadability.fallbackBackground(isDark: isDarkAppearance)
        effectiveAppearance.performAsCurrentDrawingAppearance {
            if let c = NSColor.secondaryLabelColor.usingColorSpace(.sRGB) {
                base = .init(r: Double(c.redComponent), g: Double(c.greenComponent), b: Double(c.blueComponent))
            }
            if isBubble, let c = NSColor.controlBackgroundColor.usingColorSpace(.sRGB) {
                chip = .init(r: Double(c.redComponent), g: Double(c.greenComponent), b: Double(c.blueComponent))
            }
        }
        let out = GhostReadability.colour(base, over: chip, level: .higher)
        return NSColor(srgbRed: out.r, green: out.g, blue: out.b, alpha: 1)
    }

    /// The measured ghost colour. The higher contrast level moves it toward black or white until it
    /// reaches 4.5:1 against the measured background (the bubble fill stands in for it).
    private func hostGhostColour(_ ghost: GhostStyle.RGBA) -> NSColor {
        let base = GhostReadability.RGB(r: ghost.r, g: ghost.g, b: ghost.b)
        guard contrast == .higher else {
            return NSColor(srgbRed: ghost.r, green: ghost.g, blue: ghost.b, alpha: ghost.a)
        }
        let backdrop = hostStyle?.bubble.map { GhostReadability.RGB(r: $0.r, g: $0.g, b: $0.b) }
            ?? GhostReadability.fallbackBackground(isDark: isDarkAppearance)
        let out = GhostReadability.colour(base, over: backdrop, level: .higher)
        return NSColor(srgbRed: out.r, green: out.g, blue: out.b, alpha: 1)
    }

    /// The bubble chip fill: the measured one, or the system control background.
    private var bubbleFill: NSColor {
        if let b = hostStyle?.bubble { return NSColor(srgbRed: b.r, green: b.g, blue: b.b, alpha: b.a) }
        return NSColor.controlBackgroundColor.withAlphaComponent(0.98)
    }

    /// `ghostTextColour` as `#RRGGBBAA` in sRGB, for the harness.
    var ghostTextHex: String {
        guard let c = ghostTextColour.usingColorSpace(.sRGB) else { return "" }
        func b(_ v: CGFloat) -> Int { Int((v * 255).rounded()) }
        return String(format: "#%02X%02X%02X%02X", b(c.redComponent), b(c.greenComponent),
                      b(c.blueComponent), b(c.alphaComponent))
    }

    private func baseString() -> NSAttributedString {
        switch presentation {
        case .none:
            return NSAttributedString(string: "")

        case .continuation(let text):
            // In the bubble the text sits on a solid chip → fully opaque, drop the leading
            // space the engine emits; inline stays faint ghost gray.
            let shown = isBubble ? String(text.drop(while: { $0 == " " })) : text
            let color = ghostTextColour
            return NSAttributedString(string: shown, attributes: [
                .font: drawFont,
                .foregroundColor: color,
            ])

        case .correction(let original, let replacement):
            // Keep the common prefix (already correct in the host) and strike ONLY the
            // wrong remainder. Inline: prefix + wrong are invisible spacers so the host's
            // own letters show, with just a red strikethrough line over the wrong ones —
            // no red duplicate letters. Bubble: everything is drawn (nothing behind it).
            let prefix = original.commonPrefix(with: replacement)
            let wrong = String(original.dropFirst(prefix.count))
            let fixed = String(replacement.dropFirst(prefix.count))

            let result = NSMutableAttributedString()
            if !prefix.isEmpty {
                result.append(NSAttributedString(string: prefix, attributes: [
                    .font: drawFont,
                    .foregroundColor: isBubble ? ghostTextColour : NSColor.clear,
                ]))
            }
            if !wrong.isEmpty {
                result.append(NSAttributedString(string: wrong, attributes: [
                    .font: drawFont,
                    .foregroundColor: isBubble ? NSColor.systemRed : NSColor.clear,
                    .strikethroughStyle: NSUnderlineStyle.single.rawValue,
                    .strikethroughColor: NSColor.systemRed,
                ]))
            }
            if !fixed.isEmpty {
                // Bubble: a plain space reads as two words. Inline the host's own letters sit under the
                // strike, so only a thin gap (a zero-width run carrying a kern, which a strike skips) separates them.
                if !wrong.isEmpty && !isBubble {
                    result.append(NSAttributedString(string: "\u{200B}", attributes: [
                        .font: drawFont,
                        .kern: CorrectionPlacement.inlineGap(pointSize: Double(drawFont.pointSize)),
                    ]))
                }
                result.append(NSAttributedString(string: (wrong.isEmpty || !isBubble ? "" : " ") + fixed, attributes: [
                    .font: drawFont,
                    .foregroundColor: NSColor.systemGreen,
                ]))
            }
            return result
        }
    }

    private func attributedString() -> NSAttributedString {
        let base = baseString()
        guard maxTextWidth != nil else { return base }
        let m = NSMutableAttributedString(attributedString: base)
        let para = NSMutableParagraphStyle()
        para.lineBreakMode = .byWordWrapping
        para.firstLineHeadIndent = firstLineIndent
        m.addAttribute(.paragraphStyle, value: para, range: NSRange(location: 0, length: m.length))
        return m
    }

    override var intrinsicContentSize: NSSize {
        let str = attributedString()
        if let maxW = maxTextWidth {
            let rect = str.boundingRect(with: NSSize(width: maxW, height: .greatestFiniteMagnitude),
                                        options: [.usesLineFragmentOrigin, .usesFontLeading])
            let h = ceil(rect.height)
            if isBubble {
                // Bubble sizes to its content (capped at maxW) + padding.
                return NSSize(width: ceil(rect.width) + 2 + bubblePadding.width * 2,
                              height: h + bubblePadding.height * 2)
            }
            // Inline-wrapped: the panel spans the full wrap width.
            return NSSize(width: ceil(maxW), height: h)
        }
        let size = str.size()
        let w = ceil(size.width) + 2
        let h = ceil(size.height)
        if isBubble {
            return NSSize(width: w + bubblePadding.width * 2, height: h + bubblePadding.height * 2)
        }
        return NSSize(width: w, height: h)
    }

    override func draw(_ dirtyRect: NSRect) {
        let str = attributedString()
        guard str.length > 0 else { return }
        if isBubble {
            // Rounded chip: solid-ish background + hairline border so it reads as a
            // deliberate suggestion bubble, not faux-inline text.
            let rect = bounds.insetBy(dx: 0.5, dy: 0.5)
            let radius = min(8, rect.height / 2)
            let path = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
            bubbleFill.setFill()
            path.fill()
            path.lineWidth = 1
            NSColor.separatorColor.setStroke()
            path.stroke()
            let textRect = NSRect(x: bubblePadding.width, y: bubblePadding.height,
                                  width: bounds.width - bubblePadding.width * 2,
                                  height: bounds.height - bubblePadding.height * 2)
            str.draw(with: textRect, options: [.usesLineFragmentOrigin, .usesFontLeading])
            return
        }
        if maxTextWidth != nil {
            // Inline-wrapped: draw into the full panel; firstLineHeadIndent offsets line 1.
            str.draw(with: bounds, options: [.usesLineFragmentOrigin, .usesFontLeading])
            return
        }
        // Single-line inline. Top-aligned: the panel's line-box top is aligned to the
        // caret's line top by the controller, so the matched font lands on the baseline.
        str.draw(at: .zero)
    }
}
