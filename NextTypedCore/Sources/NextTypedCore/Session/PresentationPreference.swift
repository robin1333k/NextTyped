import Foundation

/// How a continuation ghost is placed in one app. `automatic` lets the routing choose inline or bubble;
/// `alwaysBubble` draws every continuation in the below-line bubble. A spelling correction ignores it.
public enum PresentationPreference: String, Equatable, Sendable {
    case automatic
    case alwaysBubble = "bubble"

    /// The `[gate]:` token for a ghost this preference moved to the bubble, nil when it changed nothing.
    public func gateToken(app: String?) -> String? {
        switch self {
        case .automatic: return nil
        case .alwaysBubble: return "presentation-forced app=\(app ?? "") mode=bubble"
        }
    }
}

/// The per-app ghost style from the Apps pane, stored as bundle id to `"bubble"`. An app with no entry
/// is `automatic`; a damaged entry is dropped.
public struct AppPresentationPreferences: Equatable, Sendable {
    private var stored: [String: String]

    public init() { stored = [:] }

    public init(decoding value: Any?) {
        var stored: [String: String] = [:]
        if let dict = value as? [String: Any] {
            for (id, raw) in dict where !id.isEmpty {
                if let text = raw as? String, text == PresentationPreference.alwaysBubble.rawValue {
                    stored[id] = text
                }
            }
        }
        self.stored = stored
    }

    /// The value to persist.
    public var encoded: [String: String] { stored }

    public func preference(for app: String?) -> PresentationPreference {
        guard let app, stored[app] != nil else { return .automatic }
        return .alwaysBubble
    }

    public mutating func set(_ preference: PresentationPreference, for app: String) {
        switch preference {
        case .automatic: stored[app] = nil
        case .alwaysBubble: stored[app] = preference.rawValue
        }
    }
}
