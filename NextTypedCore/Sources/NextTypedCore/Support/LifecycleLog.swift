import Foundation

/// What happened to the process. The raw value is the token written after `event=`.
public enum LifecycleEvent: String, Sendable, CaseIterable {
    case launch
    case quit
    case signal
    case crashRestart = "crash-restart"
    case loginItemLaunch = "login-item-launch"
    case wake
    case sleep
    case memoryWarning = "memory-warning"
    case uncleanPreviousExit = "unclean-previous-exit"
}

/// The `detail=` value of a lifecycle line: a short token from a closed set or a validated build id,
/// never free text. An unknown token cannot be constructed; ``build(_:)`` renders `build-invalid`
/// for anything but digits and dots.
public struct LifecycleDetail: Sendable, Equatable {
    public let token: String

    private init(_ token: String) { self.token = token }

    public static let none = LifecycleDetail("none")
    public static let sigterm = LifecycleDetail("sigterm")
    public static let sigint = LifecycleDetail("sigint")
    public static let sighup = LifecycleDetail("sighup")
    public static let sigpipe = LifecycleDetail("sigpipe")
    public static let memoryWarning = LifecycleDetail("warning")
    public static let memoryCritical = LifecycleDetail("critical")

    public static func quit(_ reason: LifecycleQuitReason) -> LifecycleDetail { LifecycleDetail(reason.rawValue) }

    /// `build-<digits and dots>`, from `CFBundleVersion`.
    public static func build(_ raw: String) -> LifecycleDetail {
        let ok = !raw.isEmpty && raw.count <= 20 && raw.allSatisfy { $0.isASCII && ($0.isNumber || $0 == ".") }
        return LifecycleDetail(ok ? "build-\(raw)" : "build-invalid")
    }

    /// The event the previous run ended on, for `unclean-previous-exit`.
    public static func after(_ event: LifecycleEvent) -> LifecycleDetail { LifecycleDetail("after-\(event.rawValue)") }

    /// Accepts a token read back from the file only when it has the closed shape `[a-z0-9.-]{1,40}`.
    static func parsed(_ raw: String) -> LifecycleDetail? {
        guard !raw.isEmpty, raw.count <= 40,
              raw.allSatisfy({ $0.isASCII && ($0.isLowercase || $0.isNumber || $0 == "-" || $0 == ".") })
        else { return nil }
        return LifecycleDetail(raw)
    }
}

/// Why a clean quit happened.
public enum LifecycleQuitReason: String, Sendable, CaseIterable {
    case user, update, logout, shutdown, unknown

    /// Picks the reason from what the app knows when `applicationShouldTerminate` runs. The Apple
    /// event quit reason (`why?`) is the four-character code macOS puts on the quit event.
    public static func resolve(updateInProgress: Bool, powerOffNotified: Bool,
                               userChoseQuit: Bool, appleEventReason: UInt32?) -> LifecycleQuitReason {
        if updateInProgress { return .update }
        if powerOffNotified { return .shutdown }
        switch appleEventReason {
        case Self.code("rlgo"): return .logout
        case Self.code("rsdn"), Self.code("rrst"): return .shutdown
        default: break
        }
        return userChoseQuit ? .user : .unknown
    }

    private static func code(_ s: String) -> UInt32 { s.utf8.reduce(0) { $0 << 8 | UInt32($1) } }
}

/// One parsed or to-be-written line of the lifecycle log.
public struct LifecycleEntry: Sendable, Equatable {
    public var date: Date
    public var pid: Int32
    public var event: LifecycleEvent
    public var detail: LifecycleDetail
    public init(date: Date, pid: Int32, event: LifecycleEvent, detail: LifecycleDetail) {
        self.date = date; self.pid = pid; self.event = event; self.detail = detail
    }

    /// `2026-11-18T10:00:00Z pid=412 event=launch detail=build-42`
    public var line: String {
        "\(date.formatted(.iso8601)) pid=\(pid) event=\(event.rawValue) detail=\(detail.token)"
    }

    /// Reads one line back. A line that does not have exactly this shape is not an entry, so a
    /// corrupted or edited file cannot carry free text into the diagnostics report.
    public init?(line: String) {
        let parts = line.split(separator: " ", omittingEmptySubsequences: false)
        guard parts.count == 4,
              let date = try? Date.ISO8601FormatStyle().parse(String(parts[0])),
              parts[1].hasPrefix("pid="), let pid = Int32(parts[1].dropFirst(4)),
              parts[2].hasPrefix("event="), let event = LifecycleEvent(rawValue: String(parts[2].dropFirst(6))),
              parts[3].hasPrefix("detail="), let detail = LifecycleDetail.parsed(String(parts[3].dropFirst(7)))
        else { return nil }
        self.init(date: date, pid: pid, event: event, detail: detail)
    }
}

/// The always-on lifecycle log (launch, quit, signals, sleep, wake). Pure decisions only; the app
/// writes the file. Holds events and process ids, no typed text and no context.
public enum LifecycleLog {
    /// Two files of this size each, about 200 KB together.
    public static let maxBytesPerFile = 100_000
    /// Lines the diagnostics report carries.
    public static let reportLineCount = 50

    /// True when appending `lineBytes` would take the current file past the cap and it already holds
    /// something. The app then renames it to the older file and starts a new one.
    public static func shouldRotate(currentBytes: Int, appendingBytes lineBytes: Int) -> Bool {
        currentBytes > 0 && currentBytes + lineBytes > maxBytesPerFile
    }

    /// The lines to write at launch, before the `launch` line itself: `unclean-previous-exit` when the
    /// last entry on disk is not a `quit`, and `crash-restart` when in addition a crash report is newer
    /// than that entry. `previousLast` is nil for a first run or an unreadable file.
    public static func startupFindings(previousLast: LifecycleEntry?, newestCrashReport: Date?) -> [(LifecycleEvent, LifecycleDetail)] {
        guard let last = previousLast, last.event != .quit else { return [] }
        var found: [(LifecycleEvent, LifecycleDetail)] = [(.uncleanPreviousExit, .after(last.event))]
        if let crash = newestCrashReport, crash >= last.date { found.append((.crashRestart, .none)) }
        return found
    }

    /// The last entry of a log text, ignoring lines that are not entries.
    public static func lastEntry(in text: String) -> LifecycleEntry? {
        text.split(separator: "\n").reversed().lazy.compactMap { LifecycleEntry(line: String($0)) }.first
    }

    /// The newest `count` entries over the older file and the current one, oldest first. Lines that
    /// are not entries are dropped.
    public static func recentEntries(older: String, current: String, count: Int = reportLineCount) -> [LifecycleEntry] {
        let all = (older + "\n" + current).split(separator: "\n").compactMap { LifecycleEntry(line: String($0)) }
        return Array(all.suffix(count))
    }
}
