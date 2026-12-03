import AppKit
import NextTypedCore

/// Gives the app a Dock icon and a Cmd-Tab entry while one of its own windows (Settings, a guide
/// window) is open, and takes both away when the last one closes. The app launches as an agent
/// (`LSUIElement`), so at rest it has neither.
@MainActor
enum DockPresenceController {
    private static var tracker = DockPresence.Tracker()
    /// The app that was in front before the first window opened, so closing the last window can hand
    /// the focus back to it.
    private static var previousApp: NSRunningApplication?

    static func windowOpened(_ window: NSWindow) {
        let wasAccessory = NSApp.activationPolicy() == .accessory
        if wasAccessory {
            let front = NSWorkspace.shared.frontmostApplication
            if front?.processIdentifier != ProcessInfo.processInfo.processIdentifier { previousApp = front }
        }
        apply(tracker.open(key(window)))
    }

    static func windowClosed(_ window: NSWindow) {
        let policy = tracker.close(key(window))
        apply(policy)
        guard policy == .accessory, let previous = previousApp else { return }
        previousApp = nil
        // Leaving the regular policy does not hand focus back by itself. Only do it while we still
        // hold the foreground, so a user who already clicked into another app is not interrupted.
        if NSApp.isActive { previous.activate() }
    }

    /// Closes the window's tracking when it closes. One observer per window; the notification fires
    /// once per close.
    static func trackClose(of window: NSWindow) {
        NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window,
                                               queue: .main) { note in
            guard let closing = note.object as? NSWindow else { return }
            MainActor.assumeIsolated { windowClosed(closing) }
        }
    }

    private static func key(_ window: NSWindow) -> String { "\(ObjectIdentifier(window).hashValue)" }

    private static func apply(_ policy: DockPresence.Policy) {
        let target: NSApplication.ActivationPolicy = policy == .regular ? .regular : .accessory
        guard NSApp.activationPolicy() != target else { return }
        NSApp.setActivationPolicy(target)
        acLog("[settings]: dock policy=%@", policy == .regular ? "regular" : "accessory")
    }
}
