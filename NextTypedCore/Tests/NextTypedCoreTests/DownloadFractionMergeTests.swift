import Testing
@testable import NextTypedCore

@Suite("DownloadFractionMerge")
struct DownloadFractionMergeTests {
    @Test func cacheBytesGiveAPartialFractionWhileTheCallbackIsStuck() {
        var merge = DownloadFractionMerge()
        #expect(merge.merge(callback: 0.01) == 0.01)
        #expect(merge.merge(cachedBytes: 1_600, baselineBytes: 0, totalBytes: 3_200) == 0.5)
        #expect(merge.merge(callback: 0.01) == nil)
    }

    @Test func aWarmCacheIsNotProgress() {
        var merge = DownloadFractionMerge()
        #expect(merge.merge(cachedBytes: 3_200, baselineBytes: 3_200, totalBytes: 3_200) == nil)
    }

    @Test func onlyTheCallbackReportsCompletion() {
        var merge = DownloadFractionMerge()
        #expect(merge.merge(cachedBytes: 3_300, baselineBytes: 0, totalBytes: 3_200) == 0.99)
        #expect(merge.merge(callback: 1.0) == 1.0)
    }

    @Test func neverGoesBack() {
        var merge = DownloadFractionMerge()
        #expect(merge.merge(callback: 0.6) == 0.6)
        #expect(merge.merge(cachedBytes: 800, baselineBytes: 0, totalBytes: 3_200) == nil)
        #expect(merge.merge(callback: .nan) == nil)
    }
}
