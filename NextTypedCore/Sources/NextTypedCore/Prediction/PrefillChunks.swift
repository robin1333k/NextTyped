/// Splits a prefill into consecutive pieces of at most `size` tokens.
///
/// A forward pass cannot be interrupted once it runs, so a long prefill fed as one call makes anyone who
/// cancels it wait for the whole of it. Fed piece by piece, with a cancellation check between pieces, the
/// wait is one piece at most. The pieces cover `0 ..< tokenCount` in order; only the last can be shorter.
public enum PrefillChunks {
    /// The piece size the continuation scorer uses: 128 tokens of the 4B prefill take about a quarter of
    /// a 512-token prefill.
    public static let scoreSize = 128

    public static func ranges(tokenCount: Int, size: Int) -> [Range<Int>] {
        precondition(size > 0, "a prefill piece holds at least one token")
        return stride(from: 0, to: tokenCount, by: size).map { $0 ..< min($0 + size, tokenCount) }
    }
}
