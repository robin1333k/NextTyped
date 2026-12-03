import Testing
@testable import NextTypedCore

@Suite("OffscreenCaretPolicy")
struct OffscreenCaretPolicyTests {
    private let main = GeometryRect(x: 0, y: 0, width: 1440, height: 900)
    private let second = GeometryRect(x: 1440, y: 0, width: 1920, height: 1080)

    @Test func caretInsideTheScreenIsOnScreen() {
        let caret = GeometryRect(x: 300, y: 200, width: 0, height: 18)
        #expect(OffscreenCaretPolicy.decide(caret: caret, screens: [main]) == .onScreen)
    }

    @Test func caretAboveEveryScreenIsOffscreen() {
        // The Google Docs reading from Safari: y = -9923 in screen coordinates.
        let caret = GeometryRect(x: 300, y: -9923, width: 1, height: 18)
        #expect(OffscreenCaretPolicy.decide(caret: caret, screens: [main, second]) == .offscreen)
    }

    @Test func caretOnTheSecondScreenIsOnScreen() {
        let caret = GeometryRect(x: 2000, y: 500, width: 1, height: 18)
        #expect(OffscreenCaretPolicy.decide(caret: caret, screens: [main, second]) == .onScreen)
    }

    @Test func zeroSizeCaretInsideAScreenIsOnScreen() {
        let caret = GeometryRect(x: 300, y: 200, width: 0, height: 0)
        #expect(OffscreenCaretPolicy.decide(caret: caret, screens: [main]) == .onScreen)
    }

    @Test func zeroSizeCaretOutsideEveryScreenIsOffscreen() {
        let caret = GeometryRect(x: 300, y: -9923, width: 0, height: 0)
        #expect(OffscreenCaretPolicy.decide(caret: caret, screens: [main]) == .offscreen)
    }

    @Test func caretOnTheRightEdgeOfAScreenIsOnScreen() {
        // A zero-width caret rect on the last pixel column still touches the screen.
        let caret = GeometryRect(x: 1439, y: 100, width: 0, height: 18)
        #expect(OffscreenCaretPolicy.decide(caret: caret, screens: [main]) == .onScreen)
    }

    @Test func noScreensMeansOnScreenSoTheExistingPathRuns() {
        let caret = GeometryRect(x: 5, y: 5, width: 0, height: 18)
        #expect(OffscreenCaretPolicy.decide(caret: caret, screens: []) == .onScreen)
    }
}
