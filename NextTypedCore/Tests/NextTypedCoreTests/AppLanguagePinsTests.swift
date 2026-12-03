import Testing
@testable import NextTypedCore

@Suite("AppLanguagePins: a pin wins over detection and the list")
struct AppLanguagePinsTests {
    private func reading(_ tag: String, _ p: Double, letters: Int = 50) -> LanguageReading {
        LanguageReading(tag: tag, probability: p, runnerUpProbability: 0.02, letterCount: letters)
    }

    @Test func pinnedAppReadsAsThePinWhateverTheDetectorSays() {
        let pins = AppLanguagePins(decoding: ["com.tinyspeck.slackmacgap": "de"])
        let result = pins.effectiveLanguage(app: "com.tinyspeck.slackmacgap",
                                            detected: reading("en", 0.95), languages: WritingLanguages())
        #expect(result.reading?.tag == "de")
        #expect(result.reading?.probability == 1.0)
        #expect(result.reading?.runnerUpProbability == 0)
        #expect(result.pinned == "de")
        #expect(result.logLine == "[gate]: language-pinned app=com.tinyspeck.slackmacgap lang=de")
    }

    @Test func pinnedAppWithNoReadableTextIsStillSure() {
        let pins = AppLanguagePins(decoding: ["a.b": "de"])
        let result = pins.effectiveLanguage(app: "a.b", detected: nil, languages: WritingLanguages())
        #expect(result.reading?.tag == "de")
        #expect(result.reading?.letterCount == LanguagePolicy.minimumLetters)
    }

    @Test func unpinnedAppKeepsTheDetectedReadingUnchanged() {
        let pins = AppLanguagePins(decoding: ["a.b": "de"])
        let detected = reading("en", 0.95)
        let result = pins.effectiveLanguage(app: "c.d", detected: detected, languages: WritingLanguages())
        #expect(result.reading == detected)
        #expect(result.pinned == nil)
        #expect(result.logLine == nil)
    }

    @Test func unpinnedAppStillUsesTheWritingLanguagesList() {
        let detected = LanguageReading(tag: "en", probability: 0.8, runnerUpProbability: 0.15, letterCount: 50,
                                       hypotheses: [LanguageHypothesis(tag: "de", probability: 0.15)])
        let result = AppLanguagePins().effectiveLanguage(app: "c.d", detected: detected,
                                                         languages: WritingLanguages(tags: ["de"]))
        #expect(result.reading?.tag == "de")
        #expect(result.logLine == "[gate]: language-constrained from=en to=de")
    }

    @Test func pinOutsideTheListStillWins() {
        let pins = AppLanguagePins(decoding: ["a.b": "fr"])
        let result = pins.effectiveLanguage(app: "a.b", detected: reading("de", 0.9),
                                            languages: WritingLanguages(tags: ["de", "en"]))
        #expect(result.reading?.tag == "fr")
        #expect(result.pinned == "fr")
    }

    @Test func pinToASwitchedOffLanguageStillGivesAnOffVerdict() {
        let pins = AppLanguagePins(decoding: ["a.b": "de"])
        let result = pins.effectiveLanguage(app: "a.b", detected: reading("en", 0.95, letters: 5),
                                            languages: WritingLanguages())
        let policy = LanguagePolicy(disabled: [.tag("de")])
        #expect(policy.verdict(for: result.reading) == .off("de"))
    }

    @Test func unknownAppAndMissingBundleFallBack() {
        let pins = AppLanguagePins(decoding: ["a.b": "de"])
        #expect(pins.pin(for: nil) == nil)
        #expect(pins.pin(for: "") == nil)
        #expect(pins.pin(for: "x.y") == nil)
    }

    @Test func decodingDropsDamagedEntriesAndNormalisesTags() {
        let pins = AppLanguagePins(decoding: ["a.b": "de-CH", "c.d": 3, "e.f": "", "g.h": " EN "])
        #expect(pins.encoded == ["a.b": "de", "g.h": "en"])
        #expect(AppLanguagePins(decoding: "nonsense").encoded.isEmpty)
        #expect(AppLanguagePins(decoding: nil).encoded.isEmpty)
    }

    @Test func settingNilRemovesThePin() {
        var pins = AppLanguagePins(decoding: ["a.b": "de"])
        pins.set(nil, for: "a.b")
        #expect(pins.pin(for: "a.b") == nil)
        pins.set("fr", for: "a.b")
        #expect(pins.pin(for: "a.b") == "fr")
    }

    @Test func pickerKeepsAPinWhenTheWritingLanguagesListIsEmpty() {
        let pins = AppLanguagePins(decoding: ["a.b": "de"])
        #expect(pins.pickerChoices(for: "a.b", writingLanguages: []) == ["de"])
        #expect(pins.pickerChoices(for: "a.b", writingLanguages: ["en"]) == ["en", "de"])
        #expect(pins.pickerChoices(for: "a.b", writingLanguages: ["de", "en"]) == ["de", "en"])
        #expect(pins.pickerChoices(for: "c.d", writingLanguages: []).isEmpty)
    }
}
