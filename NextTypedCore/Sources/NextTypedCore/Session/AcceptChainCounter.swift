/// Counts the accepts in a row with nothing typed between them, for the opt-in accept-chain brake.
/// A word, accept-all or clause accept each count once; the refill that follows is not an accept.
/// The counter keeps no count while the brake is off.
public struct AcceptChainCounter: Equatable, Sendable {
    /// Accepts in a row after which the next typing or refill ghost is held.
    public static let limit = 8

    public private(set) var count = 0
    public private(set) var enabled = false

    public init() {}

    /// True once `limit` accepts followed each other with no typed character, caret move or focus
    /// change between them.
    public var isAtLimit: Bool { enabled && count >= Self.limit }

    public mutating func setEnabled(_ on: Bool) {
        enabled = on
        count = 0
    }

    public mutating func recordAccept() {
        guard enabled else { return }
        count += 1
    }

    public mutating func reset() {
        count = 0
    }
}
