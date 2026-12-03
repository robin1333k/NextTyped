import Testing
@testable import NextTypedCore

@Suite struct PresentationPreferenceTests {
    @Test func forcedBubbleReplacesInlineWhereInlineFitsAndNothingOverlaps() {
        let placement = ContinuationRouting.placement(
            hasTextToRight: false, hasTextBelow: false, usesMarkerGeometry: false,
            fitsInline: true, roomForMeaningfulInline: true, preference: .alwaysBubble)
        #expect(placement == .bubble)
    }

    @Test func forcedBubbleReplacesTheSplitOnTheMarkerPath() {
        let placement = ContinuationRouting.placement(
            hasTextToRight: false, hasTextBelow: false, usesMarkerGeometry: true,
            fitsInline: false, roomForMeaningfulInline: true, preference: .alwaysBubble)
        #expect(placement == .bubble)
    }

    @Test func automaticKeepsInlineWhereInlineFits() {
        let placement = ContinuationRouting.placement(
            hasTextToRight: false, hasTextBelow: false, usesMarkerGeometry: false,
            fitsInline: true, roomForMeaningfulInline: true, preference: .automatic)
        #expect(placement == .inlineWrapped)
    }

    @Test func omittedPreferenceIsAutomatic() {
        let placement = ContinuationRouting.placement(
            hasTextToRight: false, hasTextBelow: false, usesMarkerGeometry: true,
            fitsInline: false, roomForMeaningfulInline: true)
        #expect(placement == .splitInlineAndBubble)
    }

    @Test func storeDefaultsToAutomaticAndReadsAStoredBubble() {
        let prefs = AppPresentationPreferences(decoding: ["com.apple.TextEdit": "bubble"])
        #expect(prefs.preference(for: "com.apple.TextEdit") == .alwaysBubble)
        #expect(prefs.preference(for: "com.apple.Notes") == .automatic)
        #expect(prefs.preference(for: nil) == .automatic)
    }

    @Test func storeDropsDamagedEntries() {
        let prefs = AppPresentationPreferences(decoding: ["a": "wide", "b": 3, "": "bubble", "c": "bubble"])
        #expect(prefs.encoded == ["c": "bubble"])
        #expect(AppPresentationPreferences(decoding: "nonsense").encoded.isEmpty)
    }

    @Test func settingAutomaticRemovesTheEntry() {
        var prefs = AppPresentationPreferences()
        prefs.set(.alwaysBubble, for: "x")
        #expect(prefs.encoded == ["x": "bubble"])
        prefs.set(.automatic, for: "x")
        #expect(prefs.encoded.isEmpty)
    }

    @Test func gateLineNamesAppAndModeOnlyWhenForced() {
        #expect(PresentationPreference.alwaysBubble.gateToken(app: "com.apple.TextEdit")
                == "presentation-forced app=com.apple.TextEdit mode=bubble")
        #expect(PresentationPreference.automatic.gateToken(app: "com.apple.TextEdit") == nil)
    }
}
