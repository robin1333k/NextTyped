/// The clause-stop rule for the greedy decode: where does a generated continuation end — plus the
/// two shaping guards that make its output safe to render.
///
/// "Word character" is the same content definition the `SuggestionValueGate` uses
/// (`Character.isWordCharacter` = letter/number), so the system has exactly one answer to "is
/// there content?". Offline eval-gated before wiring (`eval/probe_clause_stop.py`, 2026-07-04):
/// boundary-cut hit-rate 8→38 % EN / 0→15 % DE with the empty-rate 69→0 %, and byte-identical
/// output on all 108 mid-clause cuts.
///
/// The §3 render guard that used to live here (`isSuppressedBoundaryLead`) is gone: a
/// boundary-punctuation lead at a whitespace caret is no longer suppressed but **joined**, by
/// `BoundaryLeadJoin` in the reducer.
///
/// Known scoping (deliberate, pinned by tests): a sentence-final period *before a closing quote*
/// (`…"Halt." Dann`) is not a boundary (followed by a non-whitespace char), and `…`/`,`/`;` are
/// neither content nor boundary — such clauses run on to the next real boundary or the engine's
/// safety caps.
public enum ClauseStop {
    /// The first complete clause, **including any leading boundary tokens**: text up to and
    /// including the first sentence-ending punctuation that follows a word character and is
    /// followed by whitespace/end-of-string, or up to (excluding) the first newline-class grapheme
    /// (`Character.isNewline`: LF, CR, **CRLF**, VT, FF, NEL, LS, PS — a bare `"\n"` compare would
    /// let a CRLF through and a literal Return could reach the ghost) that follows a word
    /// character. `nil` while no such boundary has appeared — used both to stop the decode early
    /// and to cut the final output.
    public static func firstClause(_ s: String) -> String? {
        var seenContent = false
        let chars = Array(s)
        for k in chars.indices {
            let c = chars[k]
            if c.isWordCharacter {
                seenContent = true
                continue
            }
            guard seenContent else { continue }   // leading boundary run: decode on
            if c.isNewline { return String(chars[..<k]) }
            if c == "." || c == "!" || c == "?" {
                if k + 1 >= chars.count || chars[k + 1].isWhitespace {
                    return String(chars[...k])
                }
            }
        }
        return nil
    }

    /// Keep at most `max` whitespace-delimited words, preserving a leading space if the input led
    /// with whitespace (the ghost is drawn immediately after the caret). Lifted from the engine
    /// when the flatten became a design invariant.
    public static func trimToWords(_ s: String, max: Int) -> String {
        let leading = s.first?.isWhitespace == true ? " " : ""
        let words = s.split(whereSeparator: { $0 == " " || $0.isNewline }).prefix(max)
        let joined = words.joined(separator: " ")
        return joined.isEmpty ? "" : leading + joined
    }
}
