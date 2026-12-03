import Testing
@testable import NextTypedCore

@Suite struct ModelStorageSummaryTests {
    private let root = "/Users/a/.cache/huggingface/hub"

    private func make(_ folder: String?, exists: Bool = true, size: Int64? = 3_438_534_656)
        -> ModelStorageSummary {
        ModelStorageSummary.make(
            loadedFolder: folder, hubCacheRoot: root,
            folderExists: { _ in exists }, sizeOfFolder: { _ in size })
    }

    @Test func localFolderShowsSizeAndIsNotDeletable() {
        let summary = make("/Users/a/Models/Qwen3.5-4B-Base-MLX-6bit")
        #expect(summary.location == .localFolder)
        #expect(summary.path == "/Users/a/Models/Qwen3.5-4B-Base-MLX-6bit")
        #expect(summary.sizeLabel == "3.2 GB")
        #expect(summary.isDeletable == false)
    }

    @Test func hubSnapshotIsDeletableAndNamesTheRepoFolder() {
        let summary = make(root + "/models--Robin1333k--Qwen3.5-4B-Base-MLX-6bit/snapshots/dd24809")
        #expect(summary.location == .hubCache)
        #expect(summary.path == root + "/models--Robin1333k--Qwen3.5-4B-Base-MLX-6bit")
        #expect(summary.isDeletable)
    }

    @Test func missingFolderHasNoPathAndIsNotDeletable() {
        let summary = make(root + "/models--x--y/snapshots/1", exists: false)
        #expect(summary.location == .missing)
        #expect(summary.path == nil)
        #expect(summary.sizeLabel == "Not on disk")
        #expect(summary.isDeletable == false)
    }

    @Test func noLoadedFolderIsMissing() {
        #expect(make(nil).location == .missing)
    }

    @Test func unreadableSizeStaysDeletableForTheHubCache() {
        let summary = make(root + "/models--x--y/snapshots/1", size: nil)
        #expect(summary.sizeLabel == "Size unknown")
        #expect(summary.isDeletable)
    }

    @Test func unreadableSizeOfALocalFolderIsUnknown() {
        let summary = make("/Users/a/Models/m", size: nil)
        #expect(summary.sizeLabel == "Size unknown")
        #expect(summary.isDeletable == false)
    }

    @Test func aSiblingFolderThatSharesTheRootPrefixIsLocal() {
        let summary = make("/Users/a/.cache/huggingface/hub2/models--x--y/snapshots/1")
        #expect(summary.location == .localFolder)
        #expect(summary.isDeletable == false)
    }

    @Test func aFolderInTheCacheWithoutARepoComponentIsNotDeletable() {
        let summary = make(root + "/something-else")
        #expect(summary.location == .localFolder)
        #expect(summary.isDeletable == false)
    }

    @Test func sizesUseTheAppsUnits() {
        #expect(make("/m", size: 1_549_799_424).sizeLabel == "1.4 GB")
        #expect(make("/m", size: 150 * 1_048_576).sizeLabel == "150 MB")
    }

    @Test func memoryLabelAndTierWording() {
        #expect(ModelStorageSummary.memoryLabel(footprintBytes: 3_650_722_201) == "3.4 GB")
        #expect(ModelStorageSummary.memoryLabel(footprintBytes: nil) == "Unknown")
        #expect(ModelResidencyPolicy.ModelState.loaded.tierLabel == "Active")
        #expect(ModelResidencyPolicy.ModelState.flushed.tierLabel == "Flushed")
        #expect(ModelResidencyPolicy.ModelState.unloaded.tierLabel == "Unloaded")
    }
}
