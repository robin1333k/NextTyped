import NextTypedCore
import Foundation

/// Thread-safe holder of the process-wide ``LatencyTally``. The coordinator feeds it after every real
/// predict; the diagnostics exporter and the harness `latency` query read it. Numbers only, in memory,
/// reset at launch.
final class LatencyTallyHub: @unchecked Sendable {
    static let shared = LatencyTallyHub()
    private let lock = NSLock()
    private var tally = LatencyTally()

    /// Records one predict's timings under its completion length. Logs every series on each 100th predict.
    func record(_ activity: PredictActivity, length: CompletionLength) {
        let dueForLog: Bool = {
            lock.lock(); defer { lock.unlock() }
            tally.record(.fullDecode, length: length, ms: activity.elapsedMs)
            if let ms = activity.firstPaintMs { tally.record(.firstPaint, length: length, ms: ms) }
            if let ms = activity.firstGhostMs { tally.record(.firstGhost, length: length, ms: ms) }
            return tally.notePredict()
        }()
        if dueForLog { logAll() }
    }

    #if DEBUG
    /// Harness `reset`: a scenario counts its own predicts from zero.
    func reset() {
        lock.lock(); defer { lock.unlock() }
        tally = LatencyTally()
    }
    #endif

    var summaries: [LatencySummary] {
        lock.lock(); defer { lock.unlock() }
        return tally.summaries
    }

    /// Logs one `[latency]:` line per series that holds a sample, and returns the lines.
    @discardableResult
    func logAll() -> [String] {
        let lines = summaries.map(\.logLine)
        for line in lines { acLog("%@", line) }
        return lines
    }
}
