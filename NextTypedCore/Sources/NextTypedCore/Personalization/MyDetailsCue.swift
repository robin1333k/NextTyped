import Foundation

/// Decides whether the text before the caret ends in a phrase that asks for one of the user's own
/// details ("my email is", "Best regards,"), and builds the ghost text for the stored value.
///
/// Pure functions over strings. The language is a parameter because language detection stays in the
/// App. The cue must end at the caret, optionally followed by one comma and one space (a sign-off
/// cue may also be followed by one line break, because the name goes on the next line). A cue inside
/// an open quotation on the current line does not fire: the user is quoting someone, not asking for
/// their own details.
public enum MyDetailsCue {
    private static let cues: [CueLanguage: [(MyDetailsField, [String])]] = [
        .en: [
            (.email, ["my email is", "my email address is", "my e-mail is", "my e-mail address is",
                      "email me at", "e-mail me at"]),
            (.phone, ["my number is", "my phone number is", "my phone is", "my mobile number is",
                      "call me on", "call me at"]),
            (.name, ["my name is"]),
            (.address, ["my address is", "my postal address is", "my mailing address is"]),
            (.signOff, ["best regards", "kind regards", "warm regards",
                        "yours sincerely", "best wishes", "regards,", "sincerely,", "best,"]),
        ],
        .de: [
            (.email, ["meine e-mail ist", "meine email ist", "meine e-mail-adresse ist",
                      "meine email-adresse ist", "meine mailadresse ist", "schreib mir an",
                      "schreiben sie mir an"]),
            (.phone, ["meine nummer ist", "meine telefonnummer ist", "meine handynummer ist",
                      "meine mobilnummer ist", "ruf mich an unter", "rufen sie mich an unter"]),
            (.name, ["mein name ist", "ich heiße", "ich heisse"]),
            (.address, ["meine adresse ist", "meine anschrift ist", "meine postadresse ist"]),
            (.signOff, ["mit freundlichen grüßen", "mit freundlichem gruß", "viele grüße",
                        "liebe grüße", "beste grüße", "herzliche grüße", "freundliche grüße"]),
        ],
    ]

    /// The cue language for the text before the caret: the one language whose cue list ends at the
    /// caret. A cue phrase names its own language more reliably than a recognizer reading a few words,
    /// so `reading` is evaluated only when both lists match, and `nil` means no cue.
    public static func language(textBeforeCaret: String, reading: @autoclosure () -> LanguageReading?) -> CueLanguage? {
        let matching = CueLanguage.allCases.filter { field(textBeforeCaret: textBeforeCaret, language: $0) != nil }
        guard matching.count > 1 else { return matching.first }
        guard let reading = reading() else { return nil }
        return matching.first { $0.rawValue == LanguagePolicy.baseSubtag(reading.tag) }
    }

    /// The field to offer, or `nil` when no cue ends at the caret.
    public static func field(textBeforeCaret: String, language: CueLanguage) -> MyDetailsField? {
        // At most one trailing space, or for a sign-off one trailing line break, then one comma.
        var body = Substring(textBeforeCaret)
        var brokeLine = false
        if body.last == " " {
            body = body.dropLast()
        } else if body.last == "\n" {
            body = body.dropLast()
            brokeLine = true
        }
        if body.last?.isWhitespace == true { return nil }
        guard !body.isEmpty else { return nil }

        // A phrase ending in a comma ("best,") needs the comma typed; any other phrase may be followed
        // by one, which is dropped before matching.
        let bare = body.last == "," ? body.dropLast() : body
        let withComma = body.lowercased()
        let withoutComma = bare.lowercased()
        var best: (field: MyDetailsField, length: Int, keepsComma: Bool)?
        for (field, phrases) in cues[language] ?? [] {
            if brokeLine, field != .signOff { continue }
            for phrase in phrases {
                let keepsComma = phrase.hasSuffix(",")
                let haystack = keepsComma ? withComma : withoutComma
                guard haystack.hasSuffix(phrase) else { continue }
                let before = haystack.dropLast(phrase.count).last
                if let before, before.isLetter || before.isNumber { continue }
                if best == nil || phrase.count > best!.length { best = (field, phrase.count, keepsComma) }
            }
        }
        guard let best else { return nil }
        let head = String((best.keepsComma ? body : bare).dropLast(best.length))
        return isInsideQuotation(head) ? nil : best.field
    }

    /// The ghost text that offers `value` after `textBeforeCaret`: the value itself, led by a space
    /// (or a line break for a sign-off) when the caret does not already follow whitespace.
    public static func ghostText(for value: String, field: MyDetailsField,
                                 textBeforeCaret: String) -> String {
        guard let last = textBeforeCaret.last, !last.isWhitespace else { return value }
        return (field == .signOff ? "\n" : " ") + value
    }

    /// True when the current line has an opening quotation mark that is not closed before its end.
    private static func isInsideQuotation(_ head: String) -> Bool {
        let line = head.split(separator: "\n", omittingEmptySubsequences: false).last ?? ""
        var depth = 0
        var straightOpen = false
        for ch in line {
            switch ch {
            case "\"": straightOpen.toggle()
            case "\u{201C}", "\u{201E}", "\u{00AB}", "\u{2039}": depth += 1
            case "\u{201D}", "\u{00BB}", "\u{203A}": depth = max(0, depth - 1)
            default: break
            }
        }
        return straightOpen || depth > 0
    }
}
