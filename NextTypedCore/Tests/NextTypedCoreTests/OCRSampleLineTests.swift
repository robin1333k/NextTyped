import Testing
@testable import NextTypedCore

/// The text sample a debug build appends to the screen-text pass line, and the German fidelity of the
/// scrub chain that feeds it. Vision-like strings in, the prompt text out.
@Suite struct OCRSampleLineTests {

    @Test func joinsLinesWithASeparatorSoTheSampleStaysOnOneLogLine() {
        #expect(OCRSampleLine.format("Erste Zeile\nZweite Zeile", limit: 100) == "Erste Zeile ⏎ Zweite Zeile")
    }

    @Test func cutsAtTheLimitCountingCharactersNotBytes() {
        #expect(OCRSampleLine.format("äöüß und mehr Text", limit: 4) == "äöüß")
    }

    @Test func aMissingOrEmptyTextIsAnEmptySample() {
        #expect(OCRSampleLine.format(nil, limit: 10) == "")
        #expect(OCRSampleLine.format("", limit: 10) == "")
    }

    @Test func theScrubChainKeepsGermanCharactersAndDropsTheDigitRun() {
        let recognised = "Größe ändern für Übungen, schön und süß\nKonto 123456789012 bleibt privat"
        let scrubbed = SensitiveTextScrub.scrub(recognised)
        #expect(scrubbed == "Größe ändern für Übungen, schön und süß\nKonto … bleibt privat")
    }

    @Test func theScrubbedSampleOfAKnownTextWindowShowsTheSentenceAndNoDigitRun() {
        let window = "Der Hund läuft über die Straße.\nReferenz 123456789012\nÄ Ö Ü ß"
        let sample = OCRSampleLine.format(SensitiveTextScrub.scrub(window), limit: 200)
        #expect(sample == "Der Hund läuft über die Straße. ⏎ Referenz … ⏎ Ä Ö Ü ß")
    }
}
