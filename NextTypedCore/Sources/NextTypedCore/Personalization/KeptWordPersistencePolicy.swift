/// Whether a word that just entered the ignore list may be written to the style profile. The ignore list
/// itself always works in memory; this decides only the copy on disk. Same fail-closed shape as the
/// capture commit: no positive proof, nothing stored.
public enum KeptWordPersistencePolicy {
    public enum Decision: Equatable, Sendable {
        case store
        /// `reason` is the token after `[style]: kept-word skipped reason=`.
        case skip(reason: String)
    }

    public static func decide(
        personalizationEnabled: Bool,
        surfaceProvenEligible: Bool,
        learningBlocked: Bool
    ) -> Decision {
        if !personalizationEnabled { return .skip(reason: "personalization-off") }
        if learningBlocked { return .skip(reason: "denylisted") }
        if !surfaceProvenEligible { return .skip(reason: "surface-unproven") }
        return .store
    }
}
