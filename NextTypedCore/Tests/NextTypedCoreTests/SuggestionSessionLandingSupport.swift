@testable import NextTypedCore

/// The accept-landing effects are covered by `SuggestionSessionAcceptLandingTests`. The other session
/// suites assert the effects of what an accept does to the host and the ghost, so they read the
/// reducer through these two calls, which leave the landing effects out.
extension SuggestionSession {
    private static func withoutLanding(_ effects: [Effect]) -> [Effect] {
        effects.filter {
            switch $0 {
            case .verifyAcceptLanding, .logAccept, .scheduleLandingTimeout: return false
            default: return true
            }
        }
    }

    /// Handles the event and, when a `Tab` accept asks for a landing verdict, answers `landed` and
    /// returns the effects the echo goes on with, so tests of the echo see what they saw before.
    mutating func handleIgnoringLanding(_ event: Event) -> [Effect] {
        let effects = handle(event)
        let verdictGeneration = effects.lazy.compactMap { effect -> Int? in
            if case .verifyAcceptLanding(_, _, let generation?) = effect { return generation } else { return nil }
        }.first
        guard let verdictGeneration else { return Self.withoutLanding(effects) }
        return Self.withoutLanding(handle(.acceptLandingChecked(.landed, generation: verdictGeneration)))
    }

    mutating func interceptKeyIgnoringLanding(_ key: AcceptanceKey) -> (TapDecision, [Effect]) {
        let (decision, effects) = interceptKey(key)
        return (decision, Self.withoutLanding(effects))
    }
}

extension SuggestionSession {
    mutating func interceptKeyIgnoringLanding(_ key: AcceptanceKey, now: Double) -> (TapDecision, [Effect]) {
        let (decision, effects) = interceptKey(key, now: now)
        return (decision, Self.withoutLanding(effects))
    }
}
