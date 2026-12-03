import Testing
@testable import NextTypedCore

@Suite struct AcceptChainCounterTests {
    private func enabled() -> AcceptChainCounter {
        var c = AcceptChainCounter()
        c.setEnabled(true)
        return c
    }

    @Test func sevenAcceptsDoNotReachTheLimitAndTheEighthDoes() {
        var c = enabled()
        for _ in 0..<7 { c.recordAccept() }
        #expect(!c.isAtLimit)
        c.recordAccept()
        #expect(c.isAtLimit)
        #expect(c.count == 8)
    }

    @Test func resetClearsTheChain() {
        var c = enabled()
        for _ in 0..<8 { c.recordAccept() }
        c.reset()
        #expect(!c.isAtLimit)
        #expect(c.count == 0)
    }

    @Test func aDisabledCounterKeepsNoCount() {
        var c = AcceptChainCounter()
        for _ in 0..<20 { c.recordAccept() }
        #expect(c.count == 0)
        #expect(!c.isAtLimit)
    }

    @Test func switchingOffDropsTheCount() {
        var c = enabled()
        for _ in 0..<8 { c.recordAccept() }
        c.setEnabled(false)
        #expect(c.count == 0)
        #expect(!c.isAtLimit)
    }
}
