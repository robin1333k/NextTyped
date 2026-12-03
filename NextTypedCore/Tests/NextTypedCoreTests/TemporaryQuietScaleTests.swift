import Testing
@testable import NextTypedCore

@Suite("Temporary quiet sleep scale")
struct TemporaryQuietScaleTests {
    @Test func noScaleKeepsTheShippingDuration() {
        #expect(TemporaryQuietDuration.fiveMinutes.sleepSeconds(scale: nil) == 300)
        #expect(TemporaryQuietDuration.oneHour.sleepSeconds(scale: nil) == 3600)
    }

    @Test func aScaleMultipliesTheSeconds() {
        #expect(TemporaryQuietDuration.fiveMinutes.sleepSeconds(scale: 0.01) == 3)
        #expect(TemporaryQuietDuration.fifteenMinutes.sleepSeconds(scale: 0.005) == 4.5)
    }

    @Test func aNonPositiveScaleIsIgnored() {
        #expect(TemporaryQuietDuration.fiveMinutes.sleepSeconds(scale: 0) == 300)
        #expect(TemporaryQuietDuration.fiveMinutes.sleepSeconds(scale: -2) == 300)
    }

    @Test func theScaleParserAcceptsOnlyPositiveNumbers() {
        #expect(TemporaryQuietDuration.parseScale("0.01") == 0.01)
        #expect(TemporaryQuietDuration.parseScale("abc") == nil)
        #expect(TemporaryQuietDuration.parseScale("0") == nil)
        #expect(TemporaryQuietDuration.parseScale(nil) == nil)
    }
}
