import Testing
@testable import NextTypedCore

@Suite("SpellingVariant.swissGerman: ss for the sharp s on a German ghost")
struct SwissSpellingVariantTests {

    private let germanPrefix = "Ich wohne seit zwei Jahren in einer kleinen Wohnung an der "

    @Test func aGermanGhostLosesItsSharpS() {
        #expect(SpellingVariant.swissGerman.apply(to: "Straße in der Nähe", textBeforeCaret: germanPrefix)
                == "Strasse in der Nähe")
        #expect(SpellingVariant.swissGerman.apply(to: "Maßnahme war nötig, weil wir spät dran waren",
                                                  textBeforeCaret: "Die ")
                == "Massnahme war nötig, weil wir spät dran waren")
    }

    @Test func aWordInsideALongerGhostIsRewritten() {
        #expect(SpellingVariant.swissGerman.apply(
            to: "Fußball spielen wir am Wochenende auf dem großen Platz",
            textBeforeCaret: "Im Sommer wollen wir viel ")
                == "Fussball spielen wir am Wochenende auf dem grossen Platz")
    }

    @Test func theCapitalSharpSBecomesSS() {
        #expect(SpellingVariant.swissGerman.apply(to: "STRAẞE und GROẞ", textBeforeCaret: "Die ")
                == "STRASSE und GROSS")
    }

    @Test func aFragmentGluedToTheWordBeingTypedIsRewritten() {
        #expect(SpellingVariant.swissGerman.apply(to: "ße in der Stadt", textBeforeCaret: germanPrefix + "Stra")
                == "sse in der Stadt")
    }

    @Test func aGhostWithoutASharpSIsUnchanged() {
        let text = "Strasse in der Nähe"
        #expect(SpellingVariant.swissGerman.apply(to: text, textBeforeCaret: germanPrefix) == text)
    }

    @Test func anEnglishGhostIsUnchanged() {
        let text = "the Straße was named after the street and the weather was grand"
        #expect(SpellingVariant.swissGerman.apply(
            to: text, textBeforeCaret: "I went to the market yesterday and then I walked along the long ")
                == text)
    }

    @Test func offAndTheEnglishVariantsStayAsTheyWere() {
        let text = "Straße in der Nähe"
        #expect(SpellingVariant.off.apply(to: text, textBeforeCaret: germanPrefix) == text)
        #expect(SpellingVariant.british.apply(to: text, textBeforeCaret: germanPrefix) == text)
        #expect(SpellingVariant.british.apply(to: "the color of the organization", textBeforeCaret: "a note about ")
                == "the colour of the organisation")
    }

    @Test func theStoredValueRoundTrips() {
        #expect(SpellingVariant(stored: "swissGerman") == .swissGerman)
        #expect(SpellingVariant.swissGerman.rawValue == "swissGerman")
    }

    // MARK: Spell fix

    private struct Fake: WordSpelling {
        let accepted: [String: Set<String>]
        func isMisspelled(_ word: String, language: String) async -> Bool {
            accepted[language]?.contains(word) != true
        }
        func guesses(for word: String, language: String) async -> [String] { [] }
        func hasCompletions(for word: String, in context: String, language: String) async -> Bool { false }
    }

    @Test func aDeCHDictionaryAcceptsStrasse() async {
        let words = VariantAwareWordSpelling(
            base: Fake(accepted: ["de_CH": ["Strasse"], "de": ["Straße"]]),
            installed: ["en", "de", "de_CH"], preferred: ["de-DE"], spellingVariant: { .swissGerman })
        #expect(await !words.isMisspelled("Strasse", language: "de"))
        #expect(await words.isMisspelled("Strase", language: "de"))
    }

    @Test func withoutADeCHDictionaryTheSharpSFormDecides() async {
        let words = VariantAwareWordSpelling(
            base: Fake(accepted: ["de": ["Straße", "Maßnahme", "Fußball"]]),
            installed: ["en", "de"], preferred: ["de-DE"], spellingVariant: { .swissGerman })
        #expect(await !words.isMisspelled("Strasse", language: "de"))
        #expect(await !words.isMisspelled("Massnahme", language: "de"))
        #expect(await !words.isMisspelled("Fussball", language: "de"))
        #expect(await words.isMisspelled("Strase", language: "de"))
    }

    @Test func withoutTheVariantStrasseIsStillStruck() async {
        let words = VariantAwareWordSpelling(
            base: Fake(accepted: ["de": ["Straße"]]),
            installed: ["en", "de"], preferred: ["de-DE"])
        #expect(await words.isMisspelled("Strasse", language: "de"))
    }

    @Test func theFallbackDoesNotApplyToEnglish() async {
        let words = VariantAwareWordSpelling(
            base: Fake(accepted: ["en": ["Maßx"]]),
            installed: ["en", "de"], preferred: ["en-US"], spellingVariant: { .swissGerman })
        #expect(await words.isMisspelled("Massx", language: "en"))
    }
}
