import Foundation
import NextTypedCore

/// Launch-time configuration for the runtime harness. Read **once** from the process environment, so a
/// harness run can never leave a poisoned state behind: the variables die with the process, and nothing here
/// is persisted. Takes precedence over the matching `UserDefaults` keys (which keep working underneath —
/// scenarios exercise the same keys a user sets).
///
/// Release builds ignore the environment entirely (`#if DEBUG`), so a shipping binary has no harness surface
/// at all — the zero-telemetry commitment is untouched.
///
/// Variables (all `NEXTTYPED_*`):
/// - `NEXTTYPED_ENGINE=fake|real` — which `PredictionEngine` the coordinator builds (default real).
/// - `NEXTTYPED_HARNESS_SOCKET=<path>` — start the DEBUG query channel at this UNIX-socket path.
/// - `NEXTTYPED_PERSONALIZATION=off|temp` — force style-profile capture off (the harness default
///   whenever the socket is set), or use a throwaway profile file + Keychain tag (`temp`).
/// - `NEXTTYPED_STYLE_KEYCHAIN_SERVICE=<name>` — store the style profile under this throwaway Keychain
///   service and file name instead of the shipping ones (see `StyleProfileStorageNames`). A real
///   service name is ignored. With it set, the posture defaults to `user` (the real Keychain path, the
///   throwaway item) instead of `off`, so the encrypted store and its repair row can be exercised.
/// - `NEXTTYPED_OCR=off` — force screen-context OCR off. `on` lifts the forced-off a harness run applies by default.
/// - (no variable) with the socket set, the per-app **learning denylist** is neutralised — see
///   `neutralisesLearningDenylist`; `NEXTTYPED_LEARNING_DENYLIST=user` opts back out.
/// - `NEXTTYPED_HINT_HOST_OVERRIDE=<host>` — the setup-hint rows treat this page host as their own (a local
///   fixture page stands in for Google Docs). Only the hint rows read it.
/// - `NEXTTYPED_REPLY_HOST_OVERRIDE=<host>` — the reply-context gate treats this page host as claude.ai (a local
///   fixture page stands in for a chat transcript). Only the reply applicability check reads it.
/// - `NEXTTYPED_SUPPRESS_ONBOARDING=1` — never show the permission/nudge windows.
enum HarnessEnvironment {
    enum Engine: String { case fake, real }
    enum Personalization: String { case off, temp, user }

    static var isActive: Bool { socketPath != nil }

    static var engine: Engine {
        #if DEBUG
        return Engine(rawValue: value("NEXTTYPED_ENGINE") ?? "") ?? .real
        #else
        return .real
        #endif
    }

    static var socketPath: String? {
        #if DEBUG
        return value("NEXTTYPED_HARNESS_SOCKET")
        #else
        return nil
        #endif
    }

    /// Personalization posture. With the socket set and nothing else said, capture is **off** — a harness
    /// run types real sentences, and those must never be learned into the user's profile.
    static var personalization: Personalization {
        #if DEBUG
        if let raw = value("NEXTTYPED_PERSONALIZATION"), let p = Personalization(rawValue: raw) { return p }
        if styleKeychainServiceOverride != nil { return .user }
        return isActive ? .off : .user
        #else
        return .user
        #endif
    }

    /// The throwaway Keychain service for the style profile, DEBUG builds only. Raw value; the storage
    /// names decide whether it is acceptable.
    static var styleKeychainServiceOverride: String? {
        #if DEBUG
        return value("NEXTTYPED_STYLE_KEYCHAIN_SERVICE")
        #else
        return nil
        #endif
    }

    /// Under the harness the per-app **learning denylist** is neutralised. It is a `UserDefaults`
    /// preference the harness does not control, and a machine where the fixture host is denylisted fails
    /// the personalization scenarios for a reason that has nothing to do with the product — capture
    /// never starts, so `commit()` reaches its guard with an empty buffer and even the `[style]:
    /// discard` line is skipped. Safe because the run's text cannot reach the user's profile anyway:
    /// `personalization` is `.off` unless a scenario opted into a throwaway profile + Keychain tag
    /// (`.temp`). Same treatment the posture already gets — env wins, `UserDefaults` keeps working
    /// underneath for every non-harness launch.
    ///
    /// `NEXTTYPED_LEARNING_DENYLIST=user` opts back out, keeping the user's denylist live. That exists
    /// for exactly one reason: without it the `[style]: capture blocked` line this ticket added could
    /// never execute in a run, and an unexercised code path is what `FIMAccept.terminalJoin` was before
    /// it got a call site.
    static var neutralisesLearningDenylist: Bool {
        #if DEBUG
        return isActive && value("NEXTTYPED_LEARNING_DENYLIST") != "user"
        #else
        return false
        #endif
    }

    /// Debug builds only: multiplies the temporary quiet's expiry sleep, so a five minute quiet can end
    /// within a scenario. Release builds always return `nil` and keep the real duration.
    static var quietSecondsScale: Double? {
        #if DEBUG
        return TemporaryQuietDuration.parseScale(value("NEXTTYPED_QUIET_SECONDS_SCALE"))
        #else
        return nil
        #endif
    }

    /// Debug builds only: multiplies the timed pause's wait, so a 30 minute pause can end within a
    /// scenario. Release builds always return `nil` and keep the real duration.
    static var pauseSecondsScale: Double? {
        #if DEBUG
        return TemporaryQuietDuration.parseScale(value("NEXTTYPED_PAUSE_SECONDS_SCALE"))
        #else
        return nil
        #endif
    }

    static var ocrForcedOff: Bool {
        #if DEBUG
        // `on` lifts the harness default for a scenario that needs screen text. The user's own
        // setting and the Screen Recording grant still decide whether a capture happens.
        let requested = value("NEXTTYPED_OCR")
        return requested == "off" || (isActive && requested != "on")
        #else
        return false
        #endif
    }

    /// Debug builds only: the page host that the setup-hint rows treat as their own host.
    static var hintHostOverride: String? {
        #if DEBUG
        return value("NEXTTYPED_HINT_HOST_OVERRIDE")
        #else
        return nil
        #endif
    }

    /// Debug builds only: the page host that the reply-context gate treats as claude.ai.
    static var replyHostOverride: String? {
        #if DEBUG
        return value("NEXTTYPED_REPLY_HOST_OVERRIDE")
        #else
        return nil
        #endif
    }

    static var suppressOnboarding: Bool {
        #if DEBUG
        return value("NEXTTYPED_SUPPRESS_ONBOARDING") == "1" || isActive
        #else
        return false
        #endif
    }

    /// `NEXTTYPED_KEEP_STATISTICS=1`: the run's usage-statistics file survives this launch. The runner sets it
    /// on a relaunch, so a scenario can prove the counts outlive a quit; a first launch starts from zero.
    static var keepsStatisticsFile: Bool {
        #if DEBUG
        return isActive && value("NEXTTYPED_KEEP_STATISTICS") == "1"
        #else
        return false
        #endif
    }

    private static func value(_ key: String) -> String? {
        guard let v = ProcessInfo.processInfo.environment[key], !v.isEmpty else { return nil }
        return v
    }
}
