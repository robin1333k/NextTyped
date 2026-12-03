import Foundation

/// The lengths the menu's "Pause for" submenu offers.
public enum PauseChoice: CaseIterable, Equatable, Sendable {
    case thirtyMinutes
    case oneHour
    case untilTomorrow

    /// The word the `[pause]: timed` log line carries.
    public var logToken: String {
        switch self {
        case .thirtyMinutes: return "30m"
        case .oneHour: return "1h"
        case .untilTomorrow: return "tomorrow"
        }
    }
}

/// Maps a `PauseChoice` to the date the pause ends, and words the menu line. Pure: the clock and the
/// calendar come in as arguments, so the daylight-saving and midnight cases are testable.
public enum PauseSchedule {
    /// Hour of the morning "until tomorrow" ends at, in the calendar's time zone.
    public static let morningHour = 6

    /// When a pause chosen at `now` ends. "Until tomorrow" is the next 06:00 local time strictly after
    /// `now`: chosen at 14:00 it ends at 06:00 the next day, chosen at 00:30 it ends at 06:00 that same
    /// morning, chosen at 06:00 sharp it ends the next day. The calendar resolves 06:00 on a day with a
    /// clock change, so the pause is 23 or 25 hours long, not a fixed 24.
    public static func end(for choice: PauseChoice, now: Date, calendar: Calendar) -> Date {
        switch choice {
        case .thirtyMinutes: return now.addingTimeInterval(30 * 60)
        case .oneHour: return now.addingTimeInterval(60 * 60)
        case .untilTomorrow:
            let parts = DateComponents(hour: morningHour, minute: 0, second: 0)
            return calendar.nextDate(after: now, matching: parts, matchingPolicy: .nextTime)
                ?? now.addingTimeInterval(24 * 60 * 60)
        }
    }

    /// True once the wall clock has reached `end`. The App compares this on wake, because a timer that
    /// slept through a system sleep may not have fired.
    public static func hasEnded(_ end: Date, now: Date) -> Bool { now >= end }

    /// The menu status line while a pause runs. `until == nil` is the plain toggle.
    public static func statusText(until: Date?, now: Date, calendar: Calendar) -> String {
        guard let until else { return "Paused" }
        let c = calendar.dateComponents([.hour, .minute], from: until)
        let clock = String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0)
        if calendar.isDate(until, inSameDayAs: now) { return "Paused until \(clock)" }
        return "Paused until tomorrow \(clock)"
    }

    /// The wait the expiry timer sleeps. A positive `scale` shortens it for debug runs.
    public static func sleepSeconds(forWait wait: TimeInterval, scale: Double?) -> TimeInterval {
        guard let scale, scale > 0 else { return wait }
        return wait * scale
    }
}
