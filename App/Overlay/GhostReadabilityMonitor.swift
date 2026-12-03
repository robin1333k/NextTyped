import AppKit
import NextTypedCore

/// Decides the ghost's contrast level and the bubble text scale from the two General pickers and
/// the macOS Increase Contrast setting, and logs a change of level once, not per frame.
///
/// In DEBUG builds the `increaseContrastOverride` defaults key (`on` or `off`) replaces the system
/// setting, which is how the harness drives it without touching System Settings.
@MainActor
final class GhostReadabilityMonitor {
    struct Snapshot: Equatable {
        var resolved: GhostReadability.Resolved
        var scale: BubbleTextScale
    }

    private let store: AppSettingsStore
    private var lastLogged: GhostReadability.Resolved?

    init(store: AppSettingsStore = AppSettingsStore()) {
        self.store = store
        // The monitor lives as long as the app, so the observer is never removed.
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
            object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { _ = self?.snapshot() }
            }
    }

    /// The current level and scale. Logs `[appearance]: contrast level=… source=…` when the level
    /// or its source differs from the last logged one.
    func snapshot() -> Snapshot {
        let resolved = GhostReadability.resolve(setting: store.ghostContrast,
                                                systemIncreaseContrast: Self.systemIncreaseContrast)
        if resolved != lastLogged {
            lastLogged = resolved
            acLog("[appearance]: contrast level=%@ source=%@", resolved.level.rawValue, resolved.source.rawValue)
        }
        return Snapshot(resolved: resolved, scale: store.bubbleTextScale)
    }

    private static var systemIncreaseContrast: Bool {
        #if DEBUG
        switch UserDefaults.standard.string(forKey: "increaseContrastOverride") {
        case "on": return true
        case "off": return false
        default: break
        }
        #endif
        return NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
    }
}
