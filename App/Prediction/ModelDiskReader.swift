import NextTypedCore
import Foundation

/// Reads the two numbers the free-disk check needs: the free bytes on the home volume and the bytes
/// of this repo already in the Hub cache. The rule itself is pure Core (`ModelDiskCheck`).
enum ModelDiskReader {
    /// Nil when the repo has no known size (an override repo) or the volume cannot be read: the
    /// download then goes ahead as before.
    static func verdict(repoId: String) -> ModelDiskVerdict? {
        guard let downloadBytes = ShippingModel.downloadBytes(repoId: repoId),
              let freeBytes = freeBytes() else { return nil }
        return ModelDiskCheck.verdict(downloadBytes: downloadBytes, cachedBytes: cachedBytes(repoId: repoId),
                                      freeBytes: freeBytes)
    }

    static func freeBytes() -> Int64? {
#if DEBUG
        // Test seam for the too-small path: `defaults write com.robinklotz.NextTyped
        // debugModelFreeDiskBytes -int 1000000` makes the next Hub load refuse without touching the disk.
        let override = UserDefaults.standard.object(forKey: "debugModelFreeDiskBytes") as? NSNumber
        if let override { return override.int64Value }
#endif
        let home = URL(fileURLWithPath: NSHomeDirectory())
        let values = try? home.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage
    }

    /// The Hub cache directory: `HF_HUB_CACHE`, else `HF_HOME/hub`, else `~/.cache/huggingface/hub`.
    static func hubCacheRoot() -> URL {
#if DEBUG
        // Test seam for the delete scenario: a throwaway cache folder, never the real cache.
        if let override = UserDefaults.standard.string(forKey: "debugModelCacheRoot"), !override.isEmpty {
            return URL(fileURLWithPath: override, isDirectory: true)
        }
#endif
        let environment = ProcessInfo.processInfo.environment
        if let hubCache = environment["HF_HUB_CACHE"], !hubCache.isEmpty {
            return URL(fileURLWithPath: hubCache)
        } else if let home = environment["HF_HOME"], !home.isEmpty {
            return URL(fileURLWithPath: home).appendingPathComponent("hub")
        }
        return URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".cache/huggingface/hub")
    }

    /// Bytes under `models--<org>--<name>/blobs` in the Hub cache, so a resumed or cached download needs
    /// less room.
    static func cachedBytes(repoId: String) -> Int64 {
        let folder = "models--" + repoId.replacingOccurrences(of: "/", with: "--")
        let blobs = hubCacheRoot().appendingPathComponent(folder).appendingPathComponent("blobs")
        return folderBytes(blobs.path) ?? 0
    }

    /// For the download progress watcher only: `cachedBytes` plus the in-flight URLSession temp files
    /// (`CFNetworkDownload_*.tmp`; a file moves into `blobs/` only when complete, so the bytes would
    /// otherwise jump from 1 % to 100 %). Never use it for the disk verdict, where stale temp files
    /// would understate the missing bytes.
    static func progressBytes(repoId: String) -> Int64 {
        cachedBytes(repoId: repoId) + inFlightTemporaryBytes()
    }

    /// Counts every app's `CFNetworkDownload_*` file, so the caller must take a baseline first and report
    /// only the growth (`MLXPredictionEngine` does). It polls the directory once a second while a download
    /// runs, never otherwise.
    static func inFlightTemporaryBytes() -> Int64 {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory())
        let files = (try? FileManager.default.contentsOfDirectory(
            at: dir, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        var total: Int64 = 0
        for file in files where file.lastPathComponent.hasPrefix("CFNetworkDownload_") {
            total += Int64((try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
        }
        return total
    }

    /// Bytes of the regular files under `path`. Symlinks count as themselves, so a Hub snapshot folder
    /// of links is not counted twice next to its blobs. `nil` when the folder cannot be listed.
    static func folderBytes(_ path: String) -> Int64? {
        guard let files = FileManager.default.enumerator(
            at: URL(fileURLWithPath: path), includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey])
        else { return nil }
        var total: Int64 = 0
        for case let file as URL in files {
            let values = try? file.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
            if values?.isRegularFile == true { total += Int64(values?.fileSize ?? 0) }
        }
        return total
    }

    /// The facts Settings shows about the loaded model's files.
    static func storageSummary(loadedFolder: URL?) -> ModelStorageSummary {
        let manager = FileManager.default
        return ModelStorageSummary.make(
            loadedFolder: loadedFolder?.resolvingSymlinksInPath().path,
            hubCacheRoot: hubCacheRoot().resolvingSymlinksInPath().path,
            folderExists: { manager.fileExists(atPath: $0) },
            sizeOfFolder: { folderBytes($0) })
    }
}
