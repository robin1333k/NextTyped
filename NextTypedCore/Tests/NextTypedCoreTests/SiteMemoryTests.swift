import Testing
@testable import NextTypedCore

/// The hold of a page's status line must be decided in the same call that reads the surface, so the
/// verdict that follows always sees it.
struct SiteMemoryTests {
    private let page = SurfaceIdentity(bundleID: "com.apple.Safari", host: "example.com")
    private let bar = SurfaceIdentity(bundleID: "com.apple.Safari", host: nil)
    private let edit = SurfaceIdentity(bundleID: "com.apple.TextEdit", host: nil)

    @Test func aPageFieldIsRememberedAndHoldsNothing() {
        let memory = SiteMemory()
        let site = memory.note(page)
        #expect(site == page)
        #expect(memory.heldFromHostlessField == false)
    }

    @Test func theAddressBarAfterAPageHoldsThePageSite() {
        let memory = SiteMemory()
        _ = memory.note(page)
        let site = memory.note(bar)
        #expect(site == page)
        #expect(memory.heldFromHostlessField == true)
    }

    @Test func theAddressBarWithNoEarlierPageHoldsNothing() {
        let memory = SiteMemory()
        _ = memory.note(bar)
        #expect(memory.heldFromHostlessField == false)
    }

    @Test func aHostlessFieldOfAnotherAppForgetsTheSite() {
        let memory = SiteMemory()
        _ = memory.note(page)
        let site = memory.note(edit)
        #expect(site == nil)
        #expect(memory.heldFromHostlessField == false)
    }

    @Test func switchingToAnotherAppDropsTheSite() {
        let memory = SiteMemory()
        _ = memory.note(page)
        memory.forget(unlessBundle: "com.apple.TextEdit")
        #expect(memory.heldFromHostlessField == false)
        #expect(memory.note(bar) == nil)
    }

    @Test func switchingToTheSameAppKeepsTheSite() {
        let memory = SiteMemory()
        _ = memory.note(page)
        memory.forget(unlessBundle: "com.apple.Safari")
        #expect(memory.note(bar) == page)
    }
}
