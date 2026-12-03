/// The `rapidTabSwallowMs` knob: how long after a `Tab` that took the last word of a ghost one more
/// `Tab` is swallowed instead of reaching the host. A fast typist taps through a ghost window and
/// presses once more before the refill has a ghost ready; that key would indent or leave the field.
/// Read once at launch from `com.robinklotz.NextTyped`. The clock is App-side; Core only learns
/// whether the swallow is on (`SuggestionSession(rapidTabSwallow:)`) and when the window ran out
/// (`.rapidTabWindowExpired`).
public enum RapidTabSwallow {
    public static let defaultMilliseconds = 300
    public static let range = 0...1000

    /// `stored` is the raw `defaults` value, `nil` when the key is absent.
    public static func milliseconds(stored: Int?) -> Int {
        guard let stored else { return defaultMilliseconds }
        return min(max(stored, range.lowerBound), range.upperBound)
    }

    /// Zero turns the swallow off: no window ever opens and no clock runs.
    public static func isEnabled(milliseconds: Int) -> Bool { milliseconds > 0 }
}
