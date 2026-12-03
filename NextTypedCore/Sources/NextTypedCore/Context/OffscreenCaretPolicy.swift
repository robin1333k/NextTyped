/// A rectangle in one shared coordinate space, as plain numbers, so Core needs no CoreGraphics.
public struct GeometryRect: Equatable, Sendable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    var maxX: Double { x + width }
    var maxY: Double { y + height }
}

/// Decides whether the caret rect the host reported can be drawn at all.
///
/// Some hosts report a caret rect far outside every screen, for example Google Docs in Safari with
/// its screen reader support on (y = -9923). A ghost painted there is invisible, so the overlay shows
/// the suggestion in a mirror bubble inside the focused window instead.
///
/// Caret and screens must share one coordinate space (the Accessibility space, top-left origin).
public enum OffscreenCaretPolicy {
    public enum Verdict: Equatable, Sendable {
        case onScreen
        case offscreen
    }

    /// `offscreen` when the caret rect touches no screen. A zero-width or zero-height rect counts as
    /// the line or point it is. With no screen known, `onScreen`, so the existing path stays in charge.
    public static func decide(caret: GeometryRect, screens: [GeometryRect]) -> Verdict {
        guard !screens.isEmpty else { return .onScreen }
        let touches = screens.contains { screen in
            caret.maxX >= screen.x && caret.x < screen.maxX
                && caret.maxY >= screen.y && caret.y < screen.maxY
        }
        return touches ? .onScreen : .offscreen
    }
}
