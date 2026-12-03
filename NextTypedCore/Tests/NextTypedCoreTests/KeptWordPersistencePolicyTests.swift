import Testing
@testable import NextTypedCore

@Suite struct KeptWordPersistencePolicyTests {
    @Test func storesOnlyWithPersonalizationOnAnEligibleSurfaceAndNoDenylist() {
        #expect(KeptWordPersistencePolicy.decide(
            personalizationEnabled: true, surfaceProvenEligible: true, learningBlocked: false) == .store)
    }

    @Test func personalizationOffStoresNothing() {
        #expect(KeptWordPersistencePolicy.decide(
            personalizationEnabled: false, surfaceProvenEligible: true, learningBlocked: false)
            == .skip(reason: "personalization-off"))
    }

    @Test func aDenylistedAppStoresNothing() {
        #expect(KeptWordPersistencePolicy.decide(
            personalizationEnabled: true, surfaceProvenEligible: true, learningBlocked: true)
            == .skip(reason: "denylisted"))
    }

    @Test func anUnprovenSurfaceStoresNothing() {
        #expect(KeptWordPersistencePolicy.decide(
            personalizationEnabled: true, surfaceProvenEligible: false, learningBlocked: false)
            == .skip(reason: "surface-unproven"))
    }
}
