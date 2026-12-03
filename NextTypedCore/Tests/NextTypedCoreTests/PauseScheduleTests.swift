import Foundation
import Testing
@testable import NextTypedCore

@Suite("Timed pause schedule")
struct PauseScheduleTests {
    private func calendar(_ zone: String) -> Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: zone)!
        return c
    }

    private func date(_ s: String, _ zone: String) -> Date {
        let f = ISO8601DateFormatter()
        f.timeZone = TimeZone(identifier: zone)!
        f.formatOptions = [.withFullDate, .withTime, .withColonSeparatorInTime, .withSpaceBetweenDateAndTime]
        return f.date(from: s)!
    }

    private let berlin = "Europe/Berlin"

    @Test func thirtyMinutesEndsHalfAnHourLater() {
        let now = date("2026-11-26 14:10:00", berlin)
        let end = PauseSchedule.end(for: .thirtyMinutes, now: now, calendar: calendar(berlin))
        #expect(end == date("2026-11-26 14:40:00", berlin))
    }

    @Test func oneHourEndsAnHourLater() {
        let now = date("2026-11-26 14:10:00", berlin)
        let end = PauseSchedule.end(for: .oneHour, now: now, calendar: calendar(berlin))
        #expect(end == date("2026-11-26 15:10:00", berlin))
    }

    @Test func untilTomorrowInTheAfternoonEndsAtSixNextMorning() {
        let now = date("2026-11-26 14:10:00", berlin)
        let end = PauseSchedule.end(for: .untilTomorrow, now: now, calendar: calendar(berlin))
        #expect(end == date("2026-11-27 06:00:00", berlin))
    }

    @Test func untilTomorrowAfterMidnightEndsAtSixThatMorning() {
        let now = date("2026-11-27 00:30:00", berlin)
        let end = PauseSchedule.end(for: .untilTomorrow, now: now, calendar: calendar(berlin))
        #expect(end == date("2026-11-27 06:00:00", berlin))
    }

    @Test func untilTomorrowAtExactlySixSkipsToTheNextDay() {
        let now = date("2026-11-27 06:00:00", berlin)
        let end = PauseSchedule.end(for: .untilTomorrow, now: now, calendar: calendar(berlin))
        #expect(end == date("2026-11-28 06:00:00", berlin))
    }

    @Test func untilTomorrowAcrossTheSpringForwardNightIsStillSixLocal() {
        // Europe/Berlin moved to summer time on 2027-03-28 at 02:00. The night is 23 hours long.
        let now = date("2027-03-27 22:00:00", berlin)
        let end = PauseSchedule.end(for: .untilTomorrow, now: now, calendar: calendar(berlin))
        #expect(end == date("2027-03-28 06:00:00", berlin))
        #expect(end.timeIntervalSince(now) == 7 * 3600)
    }

    @Test func untilTomorrowAcrossTheFallBackNightIsStillSixLocal() {
        // Europe/Berlin moved back on 2026-10-25 at 03:00. The night is 25 hours long.
        let now = date("2026-10-24 22:00:00", berlin)
        let end = PauseSchedule.end(for: .untilTomorrow, now: now, calendar: calendar(berlin))
        #expect(end == date("2026-10-25 06:00:00", berlin))
        #expect(end.timeIntervalSince(now) == 9 * 3600)
    }

    @Test func aPauseIsOverOnceTheWallClockReachesItsEnd() {
        let end = date("2026-11-26 15:00:00", berlin)
        #expect(!PauseSchedule.hasEnded(end, now: date("2026-11-26 14:59:59", berlin)))
        #expect(PauseSchedule.hasEnded(end, now: end))
        #expect(PauseSchedule.hasEnded(end, now: date("2026-11-27 03:00:00", berlin)))
    }

    @Test func theLogTokensAreStable() {
        #expect(PauseChoice.thirtyMinutes.logToken == "30m")
        #expect(PauseChoice.oneHour.logToken == "1h")
        #expect(PauseChoice.untilTomorrow.logToken == "tomorrow")
    }

    @Test func theStatusTextNamesTheClockTimeForToday() {
        let now = date("2026-11-26 14:10:00", berlin)
        let end = date("2026-11-26 15:30:00", berlin)
        #expect(PauseSchedule.statusText(until: end, now: now, calendar: calendar(berlin)) == "Paused until 15:30")
    }

    @Test func theStatusTextSaysTomorrowForTheNextDay() {
        let now = date("2026-11-26 14:10:00", berlin)
        let end = date("2026-11-27 06:00:00", berlin)
        #expect(PauseSchedule.statusText(until: end, now: now, calendar: calendar(berlin)) == "Paused until tomorrow 06:00")
    }

    @Test func withoutAnEndTheStatusTextIsPlainPaused() {
        let now = date("2026-11-26 14:10:00", berlin)
        #expect(PauseSchedule.statusText(until: nil, now: now, calendar: calendar(berlin)) == "Paused")
    }

    @Test func theSleepScaleShortensTheWait() {
        #expect(PauseSchedule.sleepSeconds(forWait: 1800, scale: nil) == 1800)
        #expect(PauseSchedule.sleepSeconds(forWait: 1800, scale: 0.005) == 9)
        #expect(PauseSchedule.sleepSeconds(forWait: 1800, scale: 0) == 1800)
    }
}

@Suite("Pause expiry in the reducer")
struct PauseExpiryReducerTests {
    @Test func anExpiredPauseUnpausesAndRegeneratesNothing() {
        var s = SuggestionSession()
        _ = s.handle(.setPaused(true))
        #expect(s.handle(.pauseExpired) == [])
    }

    @Test func anExplicitResumeStillRegenerates() {
        var s = SuggestionSession()
        _ = s.handle(.setPaused(true))
        #expect(!s.handle(.setPaused(false)).isEmpty)
    }

    @Test func anExpiryOfASessionThatIsNotPausedDoesNothing() {
        var s = SuggestionSession()
        #expect(s.handle(.pauseExpired) == [])
    }
}
