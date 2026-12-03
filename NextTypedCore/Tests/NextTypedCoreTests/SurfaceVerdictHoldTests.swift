import Testing
@testable import NextTypedCore

/// Opening the menu bar menu moves a browser's read focus to its address bar. The status line keeps the
/// verdict of the page field it came from while that happens.
struct SurfaceVerdictHoldTests {
    @Test func addressBarVerdictKeepsThePageVerdictWhenTheSiteIsHeld() {
        let next = SurfaceVerdict.nextShown(current: .on, incoming: .smallField, siteHeldFromHostlessField: true)
        #expect(next == .on)
    }

    @Test func addressBarVerdictShowsWhenNoSiteIsHeld() {
        let next = SurfaceVerdict.nextShown(current: .on, incoming: .smallField, siteHeldFromHostlessField: false)
        #expect(next == .smallField)
    }

    @Test func withNothingShownYetTheAddressBarVerdictShows() {
        let next = SurfaceVerdict.nextShown(current: nil, incoming: .smallField, siteHeldFromHostlessField: true)
        #expect(next == .smallField)
    }

    @Test func otherVerdictsAlwaysReplaceEvenWithAHeldSite() {
        let next = SurfaceVerdict.nextShown(current: .on, incoming: .rejected(.secure), siteHeldFromHostlessField: true)
        #expect(next == .rejected(.secure))
    }
}
