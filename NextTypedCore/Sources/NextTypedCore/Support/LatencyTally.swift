import Foundation

/// What a latency sample measures. All three start when the engine starts a predict.
public enum LatencyKind: String, CaseIterable, Sendable {
    /// Until the first ghost text reaches the reducer: the early first words when the engine streams
    /// them, otherwise the end of the full decode. Painting is not included.
    case firstGhost = "first-ghost"
    /// Until the engine hands out the first words of a running decode. Absent when it never does.
    case firstPaint = "first-paint"
    /// Until the full decode returns.
    case fullDecode = "full-decode"
}

/// One latency series: a kind at one completion length, named `<kind>.<length>` (`first-ghost.medium`).
public struct LatencySeries: Hashable, Sendable {
    public let kind: LatencyKind
    public let length: CompletionLength

    public init(kind: LatencyKind, length: CompletionLength) {
        self.kind = kind
        self.length = length
    }

    public var name: String { "\(kind.rawValue).\(length.rawValue)" }

    /// Every series the tally can hold, in the order the log and the report print them.
    public static let all: [LatencySeries] = LatencyKind.allCases.flatMap { kind in
        CompletionLength.allCases.map { LatencySeries(kind: kind, length: $0) }
    }
}

/// P50 and P90 of one series over the samples it holds.
public struct LatencySummary: Equatable, Sendable {
    public let series: LatencySeries
    public let p50: Int
    public let p90: Int
    /// Samples held, at most ``LatencyTally/capacity``.
    public let count: Int

    /// The `[latency]:` line the app logs and `actest` reads.
    public var logLine: String {
        "[latency]: p50=\(p50) p90=\(p90) series=\(series.name) n=\(count)"
    }
}

/// A bounded in-memory reservoir of the last ``capacity`` latency samples per series. Nothing is written
/// to disk and the tally starts empty at every launch. It holds numbers only, never text.
///
/// Percentiles use the nearest-rank rule: the value at rank `ceil(p * n)` of the sorted samples, so P50
/// of 10, 20, 30, 40 is 20 and P90 of 1 through 10 is 9.
public struct LatencyTally: Sendable, Equatable {
    public static let capacity = 500
    /// ``notePredict()`` reports true on every this-many-th predict.
    public static let logEveryPredicts = 100

    private var samples: [LatencySeries: [Double]] = [:]
    private var predicts = 0

    public init() {}

    public mutating func record(_ kind: LatencyKind, length: CompletionLength, ms: Double) {
        let series = LatencySeries(kind: kind, length: length)
        var held = samples[series] ?? []
        held.append(ms)
        if held.count > Self.capacity { held.removeFirst(held.count - Self.capacity) }
        samples[series] = held
    }

    /// Counts one finished predict. True on the 100th, 200th and so on, when the app logs every series.
    public mutating func notePredict() -> Bool {
        predicts += 1
        return predicts % Self.logEveryPredicts == 0
    }

    /// The summary of one series, or nil while it holds no sample.
    public func summary(of series: LatencySeries) -> LatencySummary? {
        guard let held = samples[series], !held.isEmpty else { return nil }
        let sorted = held.sorted()
        return LatencySummary(series: series,
                              p50: Self.percentile(0.5, of: sorted),
                              p90: Self.percentile(0.9, of: sorted),
                              count: sorted.count)
    }

    /// Every series that holds a sample, in ``LatencySeries/all`` order.
    public var summaries: [LatencySummary] {
        LatencySeries.all.compactMap { summary(of: $0) }
    }

    private static func percentile(_ p: Double, of sorted: [Double]) -> Int {
        let rank = max(1, Int((p * Double(sorted.count)).rounded(.up)))
        return Int(sorted[min(rank, sorted.count) - 1].rounded())
    }
}
