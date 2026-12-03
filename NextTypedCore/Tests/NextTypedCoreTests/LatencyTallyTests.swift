import Testing
@testable import NextTypedCore

@Suite("LatencyTally")
struct LatencyTallyTests {
    @Test func emptySeriesHasNoSummary() {
        let tally = LatencyTally()
        #expect(tally.summary(of: LatencySeries(kind: .fullDecode, length: .medium)) == nil)
        #expect(tally.summaries.isEmpty)
    }

    @Test func singleSampleIsBothPercentiles() {
        var tally = LatencyTally()
        tally.record(.fullDecode, length: .short, ms: 250)
        let s = tally.summary(of: LatencySeries(kind: .fullDecode, length: .short))
        #expect(s == LatencySummary(series: LatencySeries(kind: .fullDecode, length: .short),
                                    p50: 250, p90: 250, count: 1))
    }

    @Test func smallReservoirUsesNearestRank() {
        var tally = LatencyTally()
        for ms in [40.0, 10, 30, 20] { tally.record(.firstGhost, length: .long, ms: ms) }
        let s = tally.summary(of: LatencySeries(kind: .firstGhost, length: .long))
        #expect(s?.p50 == 20)
        #expect(s?.p90 == 40)
        #expect(s?.count == 4)
    }

    @Test func tenSamplesGiveNinthAsP90() {
        var tally = LatencyTally()
        for ms in 1...10 { tally.record(.firstPaint, length: .medium, ms: Double(ms)) }
        let s = tally.summary(of: LatencySeries(kind: .firstPaint, length: .medium))
        #expect(s?.p50 == 5)
        #expect(s?.p90 == 9)
    }

    @Test func fullReservoirKeepsOnlyTheLast500() {
        var tally = LatencyTally()
        // 700 samples of 1 000 ms, then 500 samples of 100 ms: the old ones must be gone.
        for _ in 0..<700 { tally.record(.fullDecode, length: .medium, ms: 1000) }
        for _ in 0..<500 { tally.record(.fullDecode, length: .medium, ms: 100) }
        let s = tally.summary(of: LatencySeries(kind: .fullDecode, length: .medium))
        #expect(s?.count == 500)
        #expect(s?.p90 == 100)
    }

    @Test func seriesAreSplitByLength() {
        var tally = LatencyTally()
        tally.record(.fullDecode, length: .word, ms: 100)
        tally.record(.fullDecode, length: .long, ms: 900)
        #expect(tally.summary(of: LatencySeries(kind: .fullDecode, length: .word))?.p50 == 100)
        #expect(tally.summary(of: LatencySeries(kind: .fullDecode, length: .long))?.p50 == 900)
        #expect(tally.summaries.count == 2)
    }

    @Test func logLineHasTheDocumentedShape() {
        var tally = LatencyTally()
        tally.record(.firstGhost, length: .medium, ms: 123.4)
        tally.record(.firstGhost, length: .medium, ms: 200.6)
        #expect(tally.summaries.first?.logLine == "[latency]: p50=123 p90=201 series=first-ghost.medium n=2")
    }

    @Test func notePredictFiresOnEveryHundredth() {
        var tally = LatencyTally()
        var fired: [Int] = []
        for i in 1...250 where tally.notePredict() { fired.append(i) }
        #expect(fired == [100, 200])
    }
}
