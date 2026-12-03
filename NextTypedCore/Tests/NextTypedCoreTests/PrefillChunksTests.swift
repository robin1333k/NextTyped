import Testing
@testable import NextTypedCore

/// A continuation score prefills its left context in pieces, so a typing predict that cancels it waits
/// for one piece at most instead of the whole left context.
@Suite struct PrefillChunksTests {
    @Test func aLeftOfTheFullWindowRunsAsFourPiecesOf128() {
        #expect(PrefillChunks.ranges(tokenCount: 512, size: 128) == [0 ..< 128, 128 ..< 256, 256 ..< 384, 384 ..< 512])
    }

    @Test func aRemainderBecomesTheLastPiece() {
        #expect(PrefillChunks.ranges(tokenCount: 300, size: 128) == [0 ..< 128, 128 ..< 256, 256 ..< 300])
        #expect(PrefillChunks.ranges(tokenCount: 129, size: 128) == [0 ..< 128, 128 ..< 129])
    }

    @Test func aShortLeftIsOnePiece() {
        #expect(PrefillChunks.ranges(tokenCount: 26, size: 128) == [0 ..< 26])
        #expect(PrefillChunks.ranges(tokenCount: 1, size: 128) == [0 ..< 1])
    }

    @Test func noTokensMeansNoPieces() {
        #expect(PrefillChunks.ranges(tokenCount: 0, size: 128).isEmpty)
    }
}
