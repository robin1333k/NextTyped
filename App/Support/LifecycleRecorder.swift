import AppKit
import NextTypedCore

/// Writes the always-on lifecycle log (`~/Library/Logs/NextTyped/lifecycle.log`, plus the rotated
/// `lifecycle.1.log`) and wires the process events that feed it: launch, quit with its reason,
/// termination signals, sleep, wake and memory pressure. It holds event names and process ids, no
/// typed text and no context, never leaves the Mac, and ships in Release builds. What the lines mean
/// and how the rules decide is in `NextTypedCore/Support/LifecycleLog.swift`.
final class LifecycleRecorder: @unchecked Sendable {
    static let shared = LifecycleRecorder()

    private let lock = NSLock()
    private var signalSources: [DispatchSourceSignal] = []
    private var memorySource: DispatchSourceMemoryPressure?
    private var observers: [NSObjectProtocol] = []
    private var userChoseQuit = false
    private var powerOffNotified = false
    private var updateInProgress = false
    private var quitReason: LifecycleQuitReason?

    private var directory: URL {
#if DEBUG
        // The harness points the log at a scratch folder so a scenario can read and delete it.
        if let dir = ProcessInfo.processInfo.environment["NEXTTYPED_LIFECYCLE_DIR"], dir.hasPrefix("/") {
            return URL(fileURLWithPath: dir, isDirectory: true)
        }
#endif
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs/NextTyped", isDirectory: true)
    }
    private var currentURL: URL { directory.appendingPathComponent("lifecycle.log") }
    private var olderURL: URL { directory.appendingPathComponent("lifecycle.1.log") }

    // MARK: Writing

    func record(_ event: LifecycleEvent, _ detail: LifecycleDetail = .none) {
        let line = LifecycleEntry(date: Date(), pid: ProcessInfo.processInfo.processIdentifier,
                                  event: event, detail: detail).line + "\n"
        lock.lock(); defer { lock.unlock() }
        let fm = FileManager.default
        try? fm.createDirectory(at: directory, withIntermediateDirectories: true)
        let size = (try? fm.attributesOfItem(atPath: currentURL.path)[.size] as? Int) ?? 0
        if LifecycleLog.shouldRotate(currentBytes: size, appendingBytes: line.utf8.count) {
            try? fm.removeItem(at: olderURL)
            try? fm.moveItem(at: currentURL, to: olderURL)
        }
        if !fm.fileExists(atPath: currentURL.path) { fm.createFile(atPath: currentURL.path, contents: nil) }
        guard let handle = try? FileHandle(forWritingTo: currentURL) else { return }
        defer { try? handle.close() }
        _ = try? handle.seekToEnd()
        try? handle.write(contentsOf: Data(line.utf8))
    }

    /// The text of both files for the diagnostics report, oldest first.
    func recentEntries() -> [LifecycleEntry] {
        lock.lock(); defer { lock.unlock() }
        return LifecycleLog.recentEntries(older: text(olderURL), current: text(currentURL))
    }

    private func text(_ url: URL) -> String {
        (try? String(contentsOf: url, encoding: .utf8)) ?? ""
    }

    // MARK: Launch

    /// Writes the findings about the previous run, then `launch` (and `login-item-launch`). Call once,
    /// before the loop starts.
    @MainActor func noteLaunch() {
        let previous = recentEntries().last
        for (event, detail) in LifecycleLog.startupFindings(previousLast: previous, newestCrashReport: newestCrashReportDate()) {
            record(event, detail)
        }
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
        record(.launch, .build(build))
        if Self.launchedByLoginItem() { record(.loginItemLaunch) }
        installWatchers()
    }

    /// macOS marks a login-item start on the open-application event (`prdt` = `lgit`).
    private static func launchedByLoginItem() -> Bool {
        let event = NSAppleEventManager.shared().currentAppleEvent
        let value = event?.paramDescriptor(forKeyword: 0x7072_6474)?.enumCodeValue   // keyAEPropData
        return value == 0x6C67_6974                                                  // keyAELaunchedAsLogInItem
    }

    private func newestCrashReportDate() -> Date? {
        let dir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs/DiagnosticReports", isDirectory: true)
        let files = (try? FileManager.default.contentsOfDirectory(
            at: dir, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        return files
            .filter { $0.lastPathComponent.hasPrefix("NextTyped-") && $0.pathExtension == "ips" }
            .compactMap { try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate }
            .max()
    }

    // MARK: Watchers

    @MainActor private func installWatchers() {
        // A handler that logs and then quits through `NSApp.terminate`, so `applicationWillTerminate`
        // writes the `quit` line and the loop stops cleanly.
        let signals: [(Int32, LifecycleDetail)] = [
            (SIGTERM, .sigterm), (SIGINT, .sigint), (SIGHUP, .sighup), (SIGPIPE, .sigpipe),
        ]
        for (number, detail) in signals {
            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
            source.setEventHandler { [weak self] in
                self?.record(.signal, detail)
                MainActor.assumeIsolated { NSApp.terminate(nil) }
            }
            source.resume()
            signalSources.append(source)
        }

        let pressure = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
        pressure.setEventHandler { [weak self, weak pressure] in
            let critical = pressure?.data.contains(.critical) ?? false
            self?.record(.memoryWarning, critical ? .memoryCritical : .memoryWarning)
        }
        pressure.resume()
        memorySource = pressure

        let workspace = NSWorkspace.shared.notificationCenter
        observers.append(workspace.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            self?.record(.sleep)
        })
        observers.append(workspace.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.record(.wake)
        })
        observers.append(workspace.addObserver(forName: NSWorkspace.willPowerOffNotification, object: nil, queue: .main) { [weak self] _ in
            self?.setFlag { $0.powerOffNotified = true }
        })
        // Sparkle posts this just before it quits the app to install an update.
        observers.append(NotificationCenter.default.addObserver(
            forName: Notification.Name("SUUpdaterWillRestartNotification"), object: nil, queue: .main) { [weak self] _ in
            self?.setFlag { $0.updateInProgress = true }
        })
    }

    private func setFlag(_ change: (LifecycleRecorder) -> Void) {
        lock.lock(); defer { lock.unlock() }
        change(self)
    }

    // MARK: Quit

    /// The menu's Quit item calls this before `terminate`.
    func noteUserChoseQuit() { setFlag { $0.userChoseQuit = true } }

    /// Called from `applicationShouldTerminate`, where the quit's Apple event is still current.
    func noteTerminationRequested() {
        let why = NSAppleEventManager.shared().currentAppleEvent?
            .attributeDescriptor(forKeyword: 0x7768_793F)?.enumCodeValue   // 'why?' keyAEQuitReason
        lock.lock()
        quitReason = LifecycleQuitReason.resolve(
            updateInProgress: updateInProgress, powerOffNotified: powerOffNotified,
            userChoseQuit: userChoseQuit, appleEventReason: why)
        lock.unlock()
    }

    /// Called from `applicationWillTerminate`.
    func noteQuit() {
        lock.lock(); let reason = quitReason ?? .unknown; lock.unlock()
        record(.quit, .quit(reason))
    }
}
