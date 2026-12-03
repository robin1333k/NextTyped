import Foundation

/// Which apps screen-context OCR may read and photograph. It follows the default mode: with
/// `everywhere`, only apps the user switched off are left out; with `onlySwitchedOn`, only apps the
/// user switched on are read, so an app that is off for suggestions is never captured either.
///
/// The shipped blocklist stays out of this on purpose. It answers "do we complete in this app", and
/// extending it to "never photograph" would drop Terminal and Xcode from ambient context for reasons
/// unrelated to privacy. Website rules are not consulted either, since a capture covers a whole screen
/// and not one page.
public enum OCRAppScope: Sendable, Equatable {
    case everywhere(except: Set<String>)
    case only(Set<String>)

    public init(policy: AppEnablementPolicy) {
        switch policy.defaultMode {
        case .everywhere:
            self = .everywhere(except: Set(policy.overrides.filter { !$0.value }.keys))
        case .onlySwitchedOn:
            self = .only(Set(policy.overrides.filter { $0.value }.keys))
        }
    }

    /// True when OCR may run while this app is focused and may include its windows in a capture.
    public func permits(_ bundleID: String) -> Bool {
        switch self {
        case .everywhere(let except): return !except.contains(bundleID)
        case .only(let allowed): return allowed.contains(bundleID)
        }
    }

    /// True when this app's pixels must be left out of every capture.
    public func excludesFromCapture(_ bundleID: String) -> Bool { !permits(bundleID) }
}
