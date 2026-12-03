import Foundation

/// Compares the verdict the app logged for a Settings open with what the window server says.
///
/// The app decides `fronted` from its own facts. A run from outside reads `CGWindowListCopyWindowInfo`
/// (front to back) and asks the same question of the window server, so a wrong verdict cannot hide
/// behind the app's own reading. The harness runner reads the window list; this type holds the
/// comparison so it is tested without a window server.
public enum SettingsFrontingAudit {
    /// One entry of the window server's list, front to back.
    public struct Window: Equatable, Sendable {
        public var pid: Int32
        public var owner: String
        public var layer: Int
        /// Window size in points; 0 when unknown.
        public var width: Double
        public var height: Double
        public var alpha: Double
        public init(pid: Int32, owner: String, layer: Int, width: Double = 1000, height: Double = 700, alpha: Double = 1) {
            self.pid = pid; self.owner = owner; self.layer = layer
            self.width = width; self.height = height; self.alpha = alpha
        }
        /// A transparent or tiny window (a helper panel, a hairline) is never the Settings window.
        public var isSubstantial: Bool { alpha > 0.01 && width >= 200 && height >= 150 }
    }

    /// What the window server shows about our Settings window.
    public struct Truth: Equatable, Sendable {
        /// The app has a window in the list.
        public var present: Bool
        /// The layer of the Settings window: always 0 when present, since only layer-0 windows qualify.
        public var layer: Int?
        /// No other app's layer-0 window sits above ours.
        public var topmost: Bool
        /// Owner of the first other-app layer-0 window above ours.
        public var appAbove: String?
        public init(present: Bool, layer: Int?, topmost: Bool, appAbove: String?) {
            self.present = present; self.layer = layer; self.topmost = topmost; self.appAbove = appAbove
        }
    }

    public enum Outcome: String, Equatable, Sendable {
        case match, mismatch
        /// The verdict names a process fact (`app-inactive`, `not-key`) the z-order cannot judge.
        case unjudged
    }

    /// `windows` is the window server's list, front to back. The app also owns a status item and
    /// the ghost overlay on higher layers, so the Settings window is our topmost layer-0 window;
    /// windows of ours on other layers are not Settings and never count as "present".
    public static func truth(windows: [Window], ownPID: Int32) -> Truth {
        guard let mine = windows.firstIndex(where: { $0.pid == ownPID && $0.layer == 0 && $0.isSubstantial }) else {
            return Truth(present: false, layer: nil, topmost: false, appAbove: nil)
        }
        let above = windows[..<mine].first { $0.pid != ownPID && $0.layer == 0 }
        return Truth(present: true, layer: 0, topmost: above == nil, appAbove: above?.owner)
    }

    /// One line per window of ours, for the run bundle when the post-close check fails.
    public static func describeOwn(windows: [Window], ownPID: Int32) -> String {
        windows.filter { $0.pid == ownPID }
            .map { "layer \($0.layer) \(Int($0.width))x\(Int($0.height)) alpha \($0.alpha)" }
            .joined(separator: ", ")
    }

    public static func compare(verdict: String, loggedAbove: String, truth: Truth) -> Outcome {
        switch verdict {
        case "fronted":
            return truth.present && truth.layer == 0 && truth.topmost ? .match : .mismatch
        case "behind-app":
            return truth.appAbove != nil && truth.appAbove == loggedAbove ? .match : .mismatch
        case "hidden":
            return truth.present ? .mismatch : .match
        case "occluded":
            return truth.appAbove != nil ? .match : .mismatch
        default:
            return .unjudged
        }
    }

    public struct Logged: Equatable, Sendable {
        public var verdict: String
        public var above: String
        public var policy: Int?
    }

    /// Reads the `[settings]: open <verdict> ... above=<owner> policy=<n> ...` line.
    public static func parse(logLine: String) -> Logged? {
        let tag = "[settings]: open "
        guard let at = logLine.range(of: tag) else { return nil }
        let rest = logLine[at.upperBound...]
        guard let verdict = rest.split(separator: " ").first.map(String.init) else { return nil }
        var above = "-"
        if let a = rest.range(of: "above=") {
            let tail = rest[a.upperBound...]
            // The owner may hold spaces ("Claude Desktop"), so it runs to the next " policy=".
            let end = tail.range(of: " policy=")?.lowerBound ?? tail.endIndex
            above = String(tail[..<end])
        }
        var policy: Int?
        if let p = rest.range(of: "policy=") {
            policy = Int(rest[p.upperBound...].prefix { $0.isNumber || $0 == "-" })
        }
        return Logged(verdict: verdict, above: above, policy: policy)
    }

    /// The policy the app must hold: regular (Dock icon, Cmd-Tab entry) while a Settings window is
    /// open, accessory when none is.
    public static func expectedPolicy(settingsOpen: Bool) -> String {
        policyName(DockPresence.policy(openWindowCount: settingsOpen ? 1 : 0).rawValue)
    }

    public static func policyName(_ raw: Int) -> String {
        switch raw {
        case 0: return "regular"
        case 1: return "accessory"
        case 2: return "prohibited"
        default: return "unknown(\(raw))"
        }
    }
}

/// When the app shows in the Dock. It is an agent at rest and a regular app while at least one of
/// its own windows (Settings, a guide window) is open, so the window is reachable with Cmd-Tab.
public enum DockPresence {
    /// Raw values equal `NSApplication.ActivationPolicy`.
    public enum Policy: Int, Equatable, Sendable {
        case regular = 0
        case accessory = 1
    }

    public static func policy(openWindowCount: Int) -> Policy {
        openWindowCount > 0 ? .regular : .accessory
    }

    /// Counts open windows by identity, so a window that reports "open" twice counts once and the
    /// policy falls back only when the last window closes.
    public struct Tracker: Sendable {
        private var open: Set<String> = []
        public init() {}

        @discardableResult
        public mutating func open(_ id: String) -> Policy {
            open.insert(id)
            return DockPresence.policy(openWindowCount: open.count)
        }

        @discardableResult
        public mutating func close(_ id: String) -> Policy {
            open.remove(id)
            return DockPresence.policy(openWindowCount: open.count)
        }
    }
}
