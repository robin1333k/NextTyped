import Testing
@testable import NextTypedCore

@Suite("HostHintPolicy: a setup hint for a verified host after three no-text attempts")
struct HostHintPolicyTests {
    private let docs = SurfaceIdentity(bundleID: "com.apple.Safari", host: "docs.google.com")

    @Test("The third consecutive no-text attempt shows the Google Docs hint, the second does not")
    func thirdAttemptShows() {
        var policy = HostHintPolicy()
        #expect(policy.observe(.noText, on: docs) == nil)
        #expect(policy.observe(.noText, on: docs) == nil)
        #expect(policy.observe(.noText, on: docs) == .show(.googleDocsInSafari))
    }

    @Test("The Google Docs row names the menu path measured in Safari")
    func rowText() {
        let hint = HostHint.googleDocsInSafari
        #expect(hint.id == "google-docs")
        #expect(hint.title == "Google Docs in Safari")
        #expect(hint.setting == "Tools, Accessibility, turn on screen reader support and Braille support")
        #expect(HostHint.all == [hint])
    }

    @Test("A host outside the table gets no hint, however long the streak")
    func unknownHost() {
        var policy = HostHintPolicy()
        for surface in [SurfaceIdentity(bundleID: "com.apple.Safari", host: "example.com"),
                        SurfaceIdentity(bundleID: "com.apple.Safari", host: nil),
                        SurfaceIdentity(bundleID: "com.google.Chrome", host: "docs.google.com"),
                        SurfaceIdentity(bundleID: "com.apple.mail", host: nil)] {
            for _ in 0..<10 { #expect(policy.observe(.noText, on: surface) == nil) }
        }
    }

    @Test("A working attempt resets the streak")
    func workingResets() {
        var policy = HostHintPolicy()
        _ = policy.observe(.noText, on: docs)
        _ = policy.observe(.noText, on: docs)
        #expect(policy.observe(.working, on: docs) == nil)
        #expect(policy.observe(.noText, on: docs) == nil)
        #expect(policy.observe(.noText, on: docs) == nil)
        #expect(policy.observe(.noText, on: docs) == .show(.googleDocsInSafari))
    }

    @Test("The hint shows once per surface, not once per keystroke")
    func onceOnly() {
        var policy = HostHintPolicy()
        for _ in 0..<3 { _ = policy.observe(.noText, on: docs) }
        for _ in 0..<5 { #expect(policy.observe(.noText, on: docs) == nil) }
    }

    @Test("A working attempt after the hint clears it, and a new streak shows it again")
    func clearThenAgain() {
        var policy = HostHintPolicy()
        for _ in 0..<3 { _ = policy.observe(.noText, on: docs) }
        #expect(policy.observe(.working, on: docs) == .clear)
        for _ in 0..<2 { #expect(policy.observe(.noText, on: docs) == nil) }
        #expect(policy.observe(.noText, on: docs) == .show(.googleDocsInSafari))
    }

    @Test("Leaving the surface clears the hint")
    func leavingClears() {
        var policy = HostHintPolicy()
        for _ in 0..<3 { _ = policy.observe(.noText, on: docs) }
        let other = SurfaceIdentity(bundleID: "com.apple.TextEdit", host: nil)
        #expect(policy.observe(.working, on: other) == .clear)
    }

    @Test("A dismissed app never shows its hint, also in a new policy built from the stored list")
    func dismissed() {
        var policy = HostHintPolicy(dismissedBundleIDs: ["com.apple.Safari"])
        for _ in 0..<6 { #expect(policy.observe(.noText, on: docs) == nil) }
        var fresh = HostHintPolicy()
        fresh.dismiss(.googleDocsInSafari)
        #expect(fresh.dismissedBundleIDs == ["com.apple.Safari"])
        for _ in 0..<6 { #expect(fresh.observe(.noText, on: docs) == nil) }
    }

    @Test("Only the bundles of table rows are tracked")
    func tracked() {
        #expect(HostHintPolicy.tracks(bundleID: "com.apple.Safari"))
        #expect(!HostHintPolicy.tracks(bundleID: "com.apple.TextEdit"))
    }

    @Test("The menu line names the host and the setting")
    func menuLine() {
        #expect(HostNotice.setupHint(.googleDocsInSafari).menuText
            == "Google Docs in Safari needs a setting: Tools, Accessibility, turn on screen reader support and Braille support.")
        #expect(!HostNotice.setupHint(.googleDocsInSafari).isBlocking)
    }
}

@Suite("HostHintPolicy.classify: a hidden text area is no text on a hint host")
struct HostHintClassifyTests {
    private let docs = SurfaceIdentity(bundleID: "com.apple.Safari", host: "docs.google.com")
    private let screen = GeometryRect(x: 0, y: 0, width: 1512, height: 982)
    private let visibleCaret = GeometryRect(x: 200, y: 300, width: 1, height: 18)
    private let hiddenCaret = GeometryRect(x: 200, y: -9915, width: 1, height: 18)

    @Test("A two-character value with a caret at y=-9915 counts as no text, reason hidden-area")
    func observedHiddenArea() {
        let read = HostHintPolicy.classify(valueLength: 2, caret: hiddenCaret, screens: [screen], on: docs)
        #expect(read == CoverageRead(observation: .noText, reason: .hiddenArea))
    }

    @Test("A long value whose caret lies on no screen counts as no text")
    func offscreenCaretAlone() {
        let read = HostHintPolicy.classify(valueLength: 40, caret: hiddenCaret, screens: [screen], on: docs)
        #expect(read == CoverageRead(observation: .noText, reason: .hiddenArea))
    }

    @Test("A value shorter than eight characters counts as no text even with a visible caret")
    func shortValue() {
        let read = HostHintPolicy.classify(valueLength: 7, caret: visibleCaret, screens: [screen], on: docs)
        #expect(read.observation == .noText)
        let eight = HostHintPolicy.classify(valueLength: 8, caret: visibleCaret, screens: [screen], on: docs)
        #expect(eight.observation == .working)
    }

    @Test("Forty characters at a visible caret is working, and it resets a streak")
    func visibleReadResets() {
        let working = HostHintPolicy.classify(valueLength: 40, caret: visibleCaret, screens: [screen], on: docs)
        #expect(working == CoverageRead(observation: .working, reason: nil))
        var policy = HostHintPolicy()
        let hidden = HostHintPolicy.classify(valueLength: 2, caret: hiddenCaret, screens: [screen], on: docs)
        _ = policy.observe(hidden.observation, on: docs)
        _ = policy.observe(hidden.observation, on: docs)
        _ = policy.observe(working.observation, on: docs)
        #expect(policy.observe(hidden.observation, on: docs) == nil)
        #expect(policy.observe(hidden.observation, on: docs) == nil)
        #expect(policy.observe(hidden.observation, on: docs) == .show(.googleDocsInSafari))
    }

    @Test("Three hidden-area reads on Google Docs show the hint")
    func threeHiddenReadsShow() {
        var policy = HostHintPolicy()
        let read = HostHintPolicy.classify(valueLength: 2, caret: hiddenCaret, screens: [screen], on: docs)
        #expect(policy.observe(read.observation, on: docs) == nil)
        #expect(policy.observe(read.observation, on: docs) == nil)
        #expect(policy.observe(read.observation, on: docs) == .show(.googleDocsInSafari))
    }

    @Test("Other hosts are unaffected by a short value or an off-screen caret")
    func otherHostsUnchanged() {
        for surface in [SurfaceIdentity(bundleID: "com.apple.Safari", host: "example.com"),
                        SurfaceIdentity(bundleID: "com.apple.TextEdit", host: nil)] {
            let read = HostHintPolicy.classify(valueLength: 2, caret: hiddenCaret, screens: [screen], on: surface)
            #expect(read == CoverageRead(observation: .working, reason: nil))
        }
    }

    @Test("With no caret rect and no screens, only the value length decides")
    func noGeometry() {
        #expect(HostHintPolicy.classify(valueLength: 40, caret: nil, screens: [], on: docs).observation == .working)
        #expect(HostHintPolicy.classify(valueLength: 2, caret: nil, screens: [], on: docs).observation == .noText)
    }

    @Test("The log token names the reason")
    func tokens() {
        #expect(NoTextReason.empty.rawValue == "empty")
        #expect(NoTextReason.hiddenArea.rawValue == "hidden-area")
    }
}


@Suite("HostHintPolicy.aliased: a test host stands in for a hint row's page host")
struct HostHintAliasTests {
    @Test("The override host on a tracked app takes the hint row's page host")
    func aliasesOverrideHost() {
        let local = SurfaceIdentity(bundleID: "com.apple.Safari", host: "localhost")
        let aliased = HostHintPolicy.aliased(local, overrideHost: "localhost")
        #expect(aliased == SurfaceIdentity(bundleID: "com.apple.Safari", host: "docs.google.com"))
        #expect(HostHintPolicy.hint(for: aliased) == .googleDocsInSafari)
    }

    @Test("No override, another host or another app leaves the surface as it is")
    func otherwiseUnchanged() {
        let local = SurfaceIdentity(bundleID: "com.apple.Safari", host: "localhost")
        #expect(HostHintPolicy.aliased(local, overrideHost: nil) == local)
        #expect(HostHintPolicy.aliased(local, overrideHost: "example.com") == local)
        let chrome = SurfaceIdentity(bundleID: "com.google.Chrome", host: "localhost")
        #expect(HostHintPolicy.aliased(chrome, overrideHost: "localhost") == chrome)
        let hostless = SurfaceIdentity(bundleID: "com.apple.Safari", host: nil)
        #expect(HostHintPolicy.aliased(hostless, overrideHost: "localhost") == hostless)
    }
}
