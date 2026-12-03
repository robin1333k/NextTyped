/// The per-app completion length: a map from bundle id to a `CompletionLength` that replaces the global
/// step for that app. A missing app, or a stored value that is not a known step, resolves to the global one.
public struct AppCompletionLengths: Equatable, Sendable {
    private var steps: [String: CompletionLength]

    public init() { steps = [:] }

    /// Decodes the stored `[bundle id: step name]` dictionary. Anything that is not such a dictionary
    /// yields no overrides, and an entry with a mistyped or unknown step is dropped, never a crash.
    public init(decoding stored: Any?) {
        var steps: [String: CompletionLength] = [:]
        if let dict = stored as? [String: Any] {
            for (id, value) in dict {
                if let raw = value as? String, let length = CompletionLength(rawValue: raw) {
                    steps[id] = length
                }
            }
        }
        self.steps = steps
    }

    /// The value to persist: bundle id to step name.
    public var encoded: [String: String] { steps.mapValues(\.rawValue) }

    public func override(for app: String) -> CompletionLength? { steps[app] }

    /// `nil` removes the override ("Default" in the Apps pane).
    public mutating func set(_ length: CompletionLength?, for app: String) { steps[app] = length }

    public func effectiveLength(app: String?, global: CompletionLength) -> CompletionLength {
        app.flatMap { steps[$0] } ?? global
    }
}
