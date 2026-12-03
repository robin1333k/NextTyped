/// What the menu bar and Settings say about the on-device model.
public enum ModelLoadState: Equatable, Sendable {
    case loading
    /// 0...1 of bytes fetched (Hub first-run path only).
    case downloading(Double)
    case ready
    case failed
    /// The weights were released by the residency ladder or "Unload model now". The next prediction reloads.
    case unloaded
    /// Free memory ran low: the weights are out and every load is refused until memory recovers, so
    /// typing does not reload them.
    case heldForMemory
    /// The user deleted the downloaded model files. The next prediction downloads them again.
    case missing

    public var menuLabel: String {
        switch self {
        case .loading:              return "Loading model…"
        case .downloading(let f):   return "Downloading model… \(Int((f * 100).rounded()))%"
        case .ready:                return "Model ready"
        case .failed:               return "Model could not load"
        case .unloaded:             return "Model unloaded to save memory"
        case .heldForMemory:        return "Model unloaded: memory is low"
        case .missing:              return "Model deleted"
        }
    }

    /// A second menu line that says what happens next, or `nil`.
    public var menuDetail: String? {
        switch self {
        case .heldForMemory: "It reloads when enough memory is free"
        case .missing: "It downloads again when you type"
        default: nil
        }
    }

    /// Whether the model itself is set up (present on disk and loadable), so Setup counts it as done.
    /// True while it is out for memory, which is not something the user has to fix.
    public var isSetUp: Bool { self != .missing && (canPredict || self == .heldForMemory) }

    /// Whether the menu should offer a Retry button.
    public var isFailed: Bool { self == .failed }

    /// Whether the menu offers "Unload model now": only while the weights are resident and idle.
    public var offersUnloadNow: Bool { self == .ready }

    /// Whether a prediction can run now or after an automatic reload (`ready` or `unloaded`).
    public var canPredict: Bool { self == .ready || self == .unloaded || self == .missing }
}

/// A model transition reported by the engine, in the order it happened.
public enum ModelLoadEvent: Equatable, Sendable {
    case loadingStarted
    case downloading(Double)
    case loadingWeights
    case ready
    case failed
    case unloaded
    /// The low-memory hold started (`true`) or ended (`false`).
    case loadHold(Bool)
    /// The disk cannot take the download, checked before it starts. The state is `.failed`; the
    /// verdict carries the numbers for the Model page.
    case diskTooSmall(ModelDiskVerdict)
    /// The user deleted the downloaded model files from Settings.
    case removed
}

/// The pure rule that folds `ModelLoadEvent`s into a `ModelLoadState`.
public enum ModelLoadStatus {
    public static func apply(_ event: ModelLoadEvent, to state: ModelLoadState) -> ModelLoadState {
        switch event {
        case .ready:                    return .ready
        case .failed, .diskTooSmall:    return .failed
        case .removed:                  return .missing
        case .loadingStarted, .loadingWeights: return .loading
        case .unloaded:
            switch state {
            case .failed, .heldForMemory, .missing: return state
            default:                      return .unloaded
            }
        case .loadHold(true):
            // The unload follows the hold at once; a failure is still the more useful thing to show.
            return state == .failed ? .failed : .heldForMemory
        case .loadHold(false):
            return state == .heldForMemory ? .unloaded : state
        case .downloading(let fraction):
            switch state {
            case .ready, .failed:       return state   // a late tick never overwrites a verdict
            case .loading, .downloading, .unloaded, .heldForMemory, .missing: return .downloading(fraction)
            }
        }
    }
}
