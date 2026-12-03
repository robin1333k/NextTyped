/// The user's "Suggest spelling fixes" switch (General). Wraps any `SpellChecker`: while the switch is
/// off it returns a clean verdict without asking the base, so no spell check runs and the continuation
/// ghost is untouched. The switch is read on every call, so a change applies to the next keystroke.
public struct GatedSpellChecker: SpellChecker {
    private let base: any SpellChecker
    private let isEnabled: @Sendable () -> Bool
    private let log: @Sendable (String) -> Void
    private let vetoEnabled: @Sendable () -> Bool

    /// - Parameter vetoEnabled: whether a word that occurs earlier in the text keeps its correction
    ///   from showing (`SpellVeto`). Read on every call.
    public init(
        base: any SpellChecker,
        isEnabled: @escaping @Sendable () -> Bool,
        vetoEnabled: @escaping @Sendable () -> Bool = { true },
        log: @escaping @Sendable (String) -> Void
    ) {
        self.base = base
        self.isEnabled = isEnabled
        self.vetoEnabled = vetoEnabled
        self.log = log
    }

    public func verdict(for context: TypingContext) async -> SpellVerdict {
        guard isEnabled() else {
            log("[gate]: spelling-fix off reason=user")
            return .clean(nil)
        }
        let verdict = await base.verdict(for: context)
        guard vetoEnabled(), let correction = verdict.correction else { return verdict }
        let kept = SpellVeto.apply(correction: correction, prefix: context.textBeforeCaret,
                                   windowContext: context.windowContext)
        guard kept == nil else { return verdict }
        log("[gate]: spell-veto reason=earlier-occurrence")
        // A word the user already wrote is meant, so it is not a suspected typo either.
        return .clean(nil)
    }
}
