import Testing
@testable import NextTypedCore

@Suite("Paint hold")
struct PaintHoldTests {
    @Test("only the four picker steps are read, anything else is Off")
    func steps() {
        #expect(PaintDelay.milliseconds(stored: nil) == 0)
        #expect(PaintDelay.milliseconds(stored: 300) == 300)
        #expect(PaintDelay.milliseconds(stored: 600) == 600)
        #expect(PaintDelay.milliseconds(stored: 1000) == 1000)
        #expect(PaintDelay.milliseconds(stored: 450) == 0)
        #expect(PaintDelay.milliseconds(stored: -300) == 0)
    }

    @Test("Off paints at once")
    func off() {
        #expect(PaintHold.verdict(delayMs: 0, msSinceLastKey: 10, presentation: .continuation("ab")) == .paintNow)
    }

    @Test("a fresh typing ghost waits for the rest of the delay")
    func waits() {
        #expect(PaintHold.verdict(delayMs: 600, msSinceLastKey: 100, presentation: .continuation("ab"))
                == .wait(milliseconds: 500))
    }

    @Test("a ghost paints once the user has been quiet for the delay")
    func quiet() {
        #expect(PaintHold.verdict(delayMs: 600, msSinceLastKey: 600, presentation: .continuation("ab")) == .paintNow)
        #expect(PaintHold.verdict(delayMs: 600, msSinceLastKey: nil, presentation: .continuation("ab")) == .paintNow)
    }

    @Test("a correction is not held")
    func correction() {
        let fix = Correction(original: "teh", replacement: "the", charactersBackFromCaret: 3)
        #expect(PaintHold.verdict(delayMs: 600, msSinceLastKey: 0, presentation: .correction(fix))
                == .paintNow)
    }

    @Test("a hold whose ghost was hidden drops with reason hidden")
    func hidden() {
        #expect(PaintHold.verdict(delayMs: 600, msSinceLastKey: 0, presentation: Presentation.none)
                == .dropHidden)
    }

    @Test("drop reasons read as the log tokens")
    func tokens() {
        #expect(PaintDropReason.stale.rawValue == "stale")
        #expect(PaintDropReason.hidden.rawValue == "hidden")
    }
}
