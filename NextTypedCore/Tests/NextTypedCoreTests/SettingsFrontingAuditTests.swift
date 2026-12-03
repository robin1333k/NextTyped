import Testing
@testable import NextTypedCore

@Suite("SettingsFrontingAudit: the logged verdict against the window server's z-order")
struct SettingsFrontingAuditTests {
    private typealias Win = SettingsFrontingAudit.Window
    private let me: Int32 = 500

    private func truth(_ windows: [Win]) -> SettingsFrontingAudit.Truth {
        SettingsFrontingAudit.truth(windows: windows, ownPID: me)
    }

    @Test("Our layer-0 window first in the list is topmost, with no app above")
    func topmost() {
        let t = truth([Win(pid: 500, owner: "NextTyped", layer: 0), Win(pid: 7, owner: "Finder", layer: 0)])
        #expect(t == SettingsFrontingAudit.Truth(present: true, layer: 0, topmost: true, appAbove: nil))
    }

    @Test("A Finder window drawn over ours names Finder as the app above")
    func sandwich() {
        let t = truth([Win(pid: 7, owner: "Finder", layer: 0), Win(pid: 500, owner: "NextTyped", layer: 0),
                       Win(pid: 9, owner: "Claude", layer: 0)])
        #expect(t == SettingsFrontingAudit.Truth(present: true, layer: 0, topmost: false, appAbove: "Finder"))
    }

    @Test("Our own layer-25 windows above our layer-0 window are not Settings and do not hide it")
    func ownFloatingWindowsAbove() {
        let t = truth([Win(pid: 500, owner: "NextTyped", layer: 25), Win(pid: 500, owner: "NextTyped", layer: 25),
                       Win(pid: 500, owner: "NextTyped", layer: 0), Win(pid: 7, owner: "Finder", layer: 0)])
        #expect(t == SettingsFrontingAudit.Truth(present: true, layer: 0, topmost: true, appAbove: nil))
    }

    @Test("An app window above ours is still found when our status item sits above both")
    func appAboveWithStatusItem() {
        let t = truth([Win(pid: 500, owner: "NextTyped", layer: 25), Win(pid: 7, owner: "Finder", layer: 0),
                       Win(pid: 500, owner: "NextTyped", layer: 0)])
        #expect(t == SettingsFrontingAudit.Truth(present: true, layer: 0, topmost: false, appAbove: "Finder"))
    }

    @Test("Only a status item of ours means Settings is absent, so hidden matches")
    func hiddenWithStatusItemOnly() {
        let t = truth([Win(pid: 500, owner: "NextTyped", layer: 25), Win(pid: 7, owner: "Finder", layer: 0)])
        #expect(t == SettingsFrontingAudit.Truth(present: false, layer: nil, topmost: false, appAbove: nil))
        #expect(SettingsFrontingAudit.compare(verdict: "hidden", loggedAbove: "-", truth: t) == .match)
    }

    @Test("No window of ours means not present")
    func absent() {
        let t = truth([Win(pid: 7, owner: "Finder", layer: 0)])
        #expect(t == SettingsFrontingAudit.Truth(present: false, layer: nil, topmost: false, appAbove: nil))
    }

    @Test("fronted matches only a topmost window on layer 0")
    func frontedMatch() {
        let top = SettingsFrontingAudit.Truth(present: true, layer: 0, topmost: true, appAbove: nil)
        let floating = SettingsFrontingAudit.Truth(present: true, layer: 3, topmost: true, appAbove: nil)
        let under = SettingsFrontingAudit.Truth(present: true, layer: 0, topmost: false, appAbove: "Finder")
        #expect(SettingsFrontingAudit.compare(verdict: "fronted", loggedAbove: "-", truth: top) == .match)
        #expect(SettingsFrontingAudit.compare(verdict: "fronted", loggedAbove: "-", truth: floating) == .mismatch)
        #expect(SettingsFrontingAudit.compare(verdict: "fronted", loggedAbove: "-", truth: under) == .mismatch)
    }

    @Test("behind-app matches an app above, and only when the logged owner is that app")
    func behindMatch() {
        let under = SettingsFrontingAudit.Truth(present: true, layer: 0, topmost: false, appAbove: "Finder")
        let top = SettingsFrontingAudit.Truth(present: true, layer: 0, topmost: true, appAbove: nil)
        #expect(SettingsFrontingAudit.compare(verdict: "behind-app", loggedAbove: "Finder", truth: under) == .match)
        #expect(SettingsFrontingAudit.compare(verdict: "behind-app", loggedAbove: "Claude", truth: under) == .mismatch)
        #expect(SettingsFrontingAudit.compare(verdict: "behind-app", loggedAbove: "Finder", truth: top) == .mismatch)
    }

    @Test("hidden matches an absent window; occluded needs an app above; app-inactive and not-key stay unjudged")
    func others() {
        let none = SettingsFrontingAudit.Truth(present: false, layer: nil, topmost: false, appAbove: nil)
        let under = SettingsFrontingAudit.Truth(present: true, layer: 0, topmost: false, appAbove: "Finder")
        let top = SettingsFrontingAudit.Truth(present: true, layer: 0, topmost: true, appAbove: nil)
        #expect(SettingsFrontingAudit.compare(verdict: "hidden", loggedAbove: "-", truth: none) == .match)
        #expect(SettingsFrontingAudit.compare(verdict: "hidden", loggedAbove: "-", truth: top) == .mismatch)
        #expect(SettingsFrontingAudit.compare(verdict: "occluded", loggedAbove: "-", truth: under) == .match)
        #expect(SettingsFrontingAudit.compare(verdict: "occluded", loggedAbove: "-", truth: top) == .mismatch)
        #expect(SettingsFrontingAudit.compare(verdict: "app-inactive", loggedAbove: "-", truth: top) == .unjudged)
        #expect(SettingsFrontingAudit.compare(verdict: "not-key", loggedAbove: "-", truth: top) == .unjudged)
        #expect(SettingsFrontingAudit.compare(verdict: "nonsense", loggedAbove: "-", truth: top) == .unjudged)
    }

    @Test("The logged line yields verdict, above and policy")
    func parse() {
        let line = "[settings]: open behind-app escalated=1 active=1 visible=1 key=1 unoccluded=1 above=Claude Desktop policy=1 space=1"
        let p = SettingsFrontingAudit.parse(logLine: line)
        #expect(p?.verdict == "behind-app")
        #expect(p?.above == "Claude Desktop")
        #expect(p?.policy == 1)
        #expect(SettingsFrontingAudit.parse(logLine: "[settings]: model folder /x") == nil)
        let ok = SettingsFrontingAudit.parse(logLine: "[settings]: open fronted escalated=0 active=1 visible=1 key=1 unoccluded=1 above=- policy=1 space=1")
        #expect(ok?.above == "-")
    }

    @Test("Activation policy 1 is accessory, the only value a closed Settings may leave")
    func policy() {
        #expect(SettingsFrontingAudit.policyName(1) == "accessory")
        #expect(SettingsFrontingAudit.policyName(0) == "regular")
        #expect(SettingsFrontingAudit.policyName(2) == "prohibited")
    }

    @Test("A tiny or transparent layer-0 window of ours is not Settings, so absent")
    func helperWindowIsNotSettings() {
        let t = truth([Win(pid: 500, owner: "NextTyped", layer: 0, width: 1, height: 1),
                       Win(pid: 500, owner: "NextTyped", layer: 0, width: 800, height: 600, alpha: 0),
                       Win(pid: 7, owner: "Finder", layer: 0)])
        #expect(t == SettingsFrontingAudit.Truth(present: false, layer: nil, topmost: false, appAbove: nil))
    }

    @Test("describeOwn lists only our windows with layer, size and alpha")
    func describeOwn() {
        let d = SettingsFrontingAudit.describeOwn(
            windows: [Win(pid: 7, owner: "Finder", layer: 0), Win(pid: 500, owner: "NextTyped", layer: 0, width: 40, height: 20, alpha: 1)],
            ownPID: me)
        #expect(d == "layer 0 40x20 alpha 1.0")
    }

    @Test("The expected policy is regular while a Settings window is open and accessory once none is")
    func expectedPolicy() {
        #expect(SettingsFrontingAudit.expectedPolicy(settingsOpen: true) == "regular")
        #expect(SettingsFrontingAudit.expectedPolicy(settingsOpen: false) == "accessory")
    }

    @Test("The Dock icon stays while any of our windows is open and goes with the last one")
    func dockPresence() {
        #expect(DockPresence.policy(openWindowCount: 0) == .accessory)
        #expect(DockPresence.policy(openWindowCount: 1) == .regular)
        #expect(DockPresence.policy(openWindowCount: 2) == .regular)
    }

    @Test("Opening and closing windows by identity tracks the count, and a repeated open counts once")
    func dockPresenceTracker() {
        var t = DockPresence.Tracker()
        #expect(t.open("settings") == .regular)
        #expect(t.open("settings") == .regular)
        #expect(t.open("guide") == .regular)
        #expect(t.close("settings") == .regular)
        #expect(t.close("guide") == .accessory)
        #expect(t.close("guide") == .accessory)
    }
}
