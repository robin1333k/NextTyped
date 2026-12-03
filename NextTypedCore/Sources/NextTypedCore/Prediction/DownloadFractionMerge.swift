import Foundation

/// Merges two views of a model download's progress into one forward-only fraction.
///
/// The Hub client's own progress object moves in steps that a real 3.2 GB download never showed: the
/// callbacks reported 1 % and then 100 %, so the menu label and the log had no partial value to show.
/// The bytes the download writes into the cache while it runs are the second view. The merge takes the
/// larger of the two and never goes back, so a stuck callback cannot pull a label that already moved
/// down again.
public struct DownloadFractionMerge: Sendable {
    private var best: Double = 0

    public init() {}

    /// The fraction a downloader callback reported. Returns the merged fraction when it advanced, else `nil`.
    public mutating func merge(callback fraction: Double) -> Double? {
        advance(to: fraction)
    }

    /// The bytes found in the cache. `baselineBytes` is what was already there when the load began, so a
    /// warm cache never reads as progress. Returns the merged fraction when it advanced, else `nil`.
    /// Below 100 %: only the callback may report completion, because a file can be full on disk before
    /// it is verified and moved into place.
    public mutating func merge(cachedBytes: Int64, baselineBytes: Int64, totalBytes: Int64) -> Double? {
        guard totalBytes > 0, cachedBytes > baselineBytes else { return nil }
        return advance(to: min(Double(cachedBytes) / Double(totalBytes), 0.99))
    }

    private mutating func advance(to fraction: Double) -> Double? {
        guard fraction.isFinite else { return nil }
        let clamped = min(max(fraction, 0), 1)
        guard clamped > best else { return nil }
        best = clamped
        return clamped
    }
}
