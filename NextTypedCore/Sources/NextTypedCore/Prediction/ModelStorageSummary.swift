/// What Settings → General says about the model's files: where they are, how large, and whether the
/// app may delete them. Pure: the file-system facts come in as closures.
///
/// Only a model the app downloaded itself, a folder under `models--<org>--<name>` in the Hugging Face
/// cache, is deletable. A folder the user put somewhere else (for example `~/Models`) never is.
public struct ModelStorageSummary: Equatable, Sendable {
    public enum Location: Equatable, Sendable {
        /// A folder outside the Hub cache. Shown, never deleted by the app.
        case localFolder
        /// The app's own download in the Hub cache. `path` is the repo folder that holds all its files.
        case hubCache
        /// No loaded folder, or the folder is gone.
        case missing
    }

    public let location: Location
    /// The folder shown and revealed: the repo folder for the Hub cache, the loaded folder otherwise.
    public let path: String?
    /// Bytes on disk; `nil` when the size could not be read.
    public let sizeBytes: Int64?

    public var isDeletable: Bool { location == .hubCache }

    public var sizeLabel: String {
        if location == .missing { return "Not on disk" }
        guard let sizeBytes else { return "Size unknown" }
        return ByteLabel.size(sizeBytes)
    }

    /// - Parameters:
    ///   - loadedFolder: the folder the engine loaded the weights from, or `nil` before a load.
    ///   - hubCacheRoot: the Hub cache directory (`.../hub`).
    ///   - folderExists: whether a folder is on disk.
    ///   - sizeOfFolder: total bytes under a folder, or `nil` when unreadable.
    public static func make(
        loadedFolder: String?, hubCacheRoot: String,
        folderExists: (String) -> Bool, sizeOfFolder: (String) -> Int64?
    ) -> ModelStorageSummary {
        guard let loadedFolder, folderExists(loadedFolder) else {
            return ModelStorageSummary(location: .missing, path: nil, sizeBytes: nil)
        }
        if let repoFolder = hubRepoFolder(of: loadedFolder, root: hubCacheRoot) {
            return ModelStorageSummary(location: .hubCache, path: repoFolder, sizeBytes: sizeOfFolder(repoFolder))
        }
        return ModelStorageSummary(location: .localFolder, path: loadedFolder, sizeBytes: sizeOfFolder(loadedFolder))
    }

    /// `<root>/models--<org>--<name>` when `folder` lies inside it, else `nil`.
    private static func hubRepoFolder(of folder: String, root: String) -> String? {
        let prefix = root.hasSuffix("/") ? root : root + "/"
        guard folder.hasPrefix(prefix) else { return nil }
        let component = folder.dropFirst(prefix.count).split(separator: "/").first.map(String.init)
        guard let component, component.hasPrefix("models--") else { return nil }
        return prefix + component
    }

    /// The memory line: the process footprint, in the app's units.
    public static func memoryLabel(footprintBytes: Int64?) -> String {
        guard let footprintBytes else { return "Unknown" }
        return ByteLabel.size(footprintBytes)
    }
}

extension ModelResidencyPolicy.ModelState {
    /// The residency tier as Settings words it.
    public var tierLabel: String {
        switch self {
        case .loaded: "Active"
        case .flushed: "Flushed"
        case .unloaded: "Unloaded"
        }
    }
}
