import Foundation

/// The deterministic correction rules. The raw value is the log token.
public enum MechanicalFixRuleID: String, CaseIterable, Equatable, Sendable {
    case doubleSpace = "double-space"
    case repeatedWord = "repeated-word"
    case spaceAfterPeriod = "space-after-period"
    case loneI = "lone-i"
    case sentenceCapital = "sentence-capital"

    /// A capital rule fixes what some people leave lowercase on purpose, so it ships off and three
    /// refusals switch it off for the session. The other rules leave no refusal memory.
    public var isCapitalRule: Bool { self == .loneI || self == .sentenceCapital }

    /// The `UserDefaults` key of the rule's switch in the App. The first three keep their original keys.
    public var defaultsKey: String {
        switch self {
        case .loneI: return "mechanicalFixLoneI"
        case .sentenceCapital: return "mechanicalFixSentenceCapital"
        case .doubleSpace, .repeatedWord, .spaceAfterPeriod: return "mechanicalFix.\(rawValue)"
        }
    }

    /// Whether the rule starts switched on when the user has not touched its switch.
    public var isOnByDefault: Bool { !isCapitalRule }

    /// The key a refusal of this rule gets in the `SpellRefusalLedger`. The prefix keeps it apart from a word.
    public var refusalKey: String { "rule:\(rawValue)" }
}

/// One deterministic text rule. It reads only the text before the caret and either proposes a
/// `Correction` or returns nil. No model, no dictionary.
public protocol MechanicalFix: Sendable {
    var id: MechanicalFixRuleID { get }
    func fix(in textBeforeCaret: String) -> Correction?
    /// The language the rule needs to read the paragraph in, or nil when it is language-free.
    var requiredLanguage: String? { get }
}

extension MechanicalFix {
    public var requiredLanguage: String? { nil }
}

/// Two spaces in a row right before the caret.
///
/// Skipped when nothing but whitespace precedes them (indentation, a line start) and after a period,
/// because two spaces after a sentence end is a deliberate typing habit.
public struct DoubleSpaceFix: MechanicalFix {
    public let id = MechanicalFixRuleID.doubleSpace
    public init() {}

    public func fix(in textBeforeCaret: String) -> Correction? {
        guard textBeforeCaret.hasSuffix("  ") else { return nil }
        let head = textBeforeCaret.dropLast(2)
        guard let before = head.last, !before.isWhitespace, before != "." else { return nil }
        return Correction(original: "  ", replacement: " ", charactersBackFromCaret: 2, kind: .mechanical(rule: id))
    }
}

/// The same word twice in a row, once the second one is closed by a space (`the the `).
public struct RepeatedWordFix: MechanicalFix {
    public let id = MechanicalFixRuleID.repeatedWord
    public init() {}

    /// Words that are correct twice in a row, lowercased: `had had`, `that that`, `ha ha`, `bye bye`,
    /// `no no`, `so so`, `very very`, and the German `das das`.
    static let allowedPairs: Set<String> = ["had", "that", "ha", "bye", "no", "so", "very", "das"]

    public func fix(in textBeforeCaret: String) -> Correction? {
        guard textBeforeCaret.hasSuffix(" ") else { return nil }
        let body = Array(textBeforeCaret.dropLast())
        guard let secondStart = Self.runStart(in: body, endingAt: body.count),
              secondStart >= 2, body[secondStart - 1] == " " else { return nil }
        let spaceIndex = secondStart - 1
        guard let firstStart = Self.runStart(in: body, endingAt: spaceIndex) else { return nil }
        // The first word must begin a token: only whitespace, an opening quote or bracket, or nothing before it.
        if firstStart > 0 {
            let lead = body[firstStart - 1]
            guard lead.isWhitespace || "\"'([{\u{201C}\u{2018}".contains(lead) else { return nil }
        }
        let first = String(body[firstStart..<spaceIndex])
        let second = String(body[secondStart...])
        guard first.count >= 2, first.lowercased() == second.lowercased(),
              !Self.allowedPairs.contains(first.lowercased()) else { return nil }
        let original = first + " " + second + " "
        return Correction(original: original, replacement: first + " ",
                          charactersBackFromCaret: original.count, kind: .mechanical(rule: id))
    }

    /// The start of the run of letters that ends right before `end`, or nil when that run is empty.
    private static func runStart(in chars: [Character], endingAt end: Int) -> Int? {
        var i = end
        while i > 0, chars[i - 1].isLetter { i -= 1 }
        return i < end ? i : nil
    }
}

/// `word.Word`: a period that joins a lowercase word and a capitalised one, with the space left out.
///
/// The whole whitespace-delimited token must be that one shape, so URLs, domains with a path,
/// file names with several dots, e-mail addresses, versions and `z.B` (one-letter parts) never match.
public struct SpaceAfterPeriodFix: MechanicalFix {
    public let id = MechanicalFixRuleID.spaceAfterPeriod
    public init() {}

    /// Capitalised domain and file endings that follow a period without being a sentence start.
    static let extensionStopList: Set<String> = [
        "com", "org", "net", "edu", "gov", "info", "biz", "app", "dev", "html", "json", "yaml",
        "swift", "java", "docx", "xlsx", "pptx", "jpeg", "markdown", "python",
    ]

    public func fix(in textBeforeCaret: String) -> Correction? {
        let token = textBeforeCaret.split(whereSeparator: \.isWhitespace).last.map(String.init) ?? ""
        guard !textBeforeCaret.isEmpty, let last = textBeforeCaret.last, !last.isWhitespace else { return nil }
        let chars = Array(token.drop(while: { "\"'([{\u{201C}\u{2018}".contains($0) }))
        guard chars.filter({ $0 == "." }).count == 1, let dot = chars.firstIndex(of: ".") else { return nil }
        let before = chars[..<dot], after = chars[(dot + 1)...]
        guard before.count >= 2, before.allSatisfy({ $0.isLetter && $0.isLowercase }),
              after.count >= 3, let head = after.first, head.isLetter, head.isUppercase,
              after.dropFirst().allSatisfy({ $0.isLetter && $0.isLowercase }),
              before.map(String.init).joined() != "www",
              !Self.extensionStopList.contains(String(after).lowercased()) else { return nil }
        let original = "." + String(after)
        return Correction(original: original, replacement: ". " + String(after),
                          charactersBackFromCaret: original.count, kind: .mechanical(rule: id))
    }
}

/// A lone lowercase `i` closed by a space becomes `I`. English only.
public struct LoneIFix: MechanicalFix {
    public let id = MechanicalFixRuleID.loneI
    public var requiredLanguage: String? { "en" }
    public init() {}

    public func fix(in textBeforeCaret: String) -> Correction? {
        guard textBeforeCaret.hasSuffix(" ") else { return nil }
        let body = textBeforeCaret.dropLast()
        guard body.last == "i" else { return nil }
        let head = body.dropLast()
        if let lead = head.last {
            guard lead.isWhitespace || "\"'([{\u{201C}\u{2018}".contains(lead) else { return nil }
        }
        return Correction(original: "i ", replacement: "I ", charactersBackFromCaret: 2, kind: .mechanical(rule: id))
    }
}

/// A lowercase word closed by a space right after a sentence end (`. `, `! `, `? `, or a paragraph
/// break after one) gets its first letter capitalised. English only.
///
/// Stop list: a sentence end that is really an abbreviation (`e.g.`, `i.e.`, `Dr.`, `etc.`, `z. B.`), a
/// single letter or initial, a number or list marker, a token with a dot, slash, colon or at sign
/// inside (URLs, file names, addresses), and an ellipsis.
public struct SentenceCapitalFix: MechanicalFix {
    public let id = MechanicalFixRuleID.sentenceCapital
    public var requiredLanguage: String? { "en" }
    public init() {}

    /// Words, lowercased and without the period, after which a period rarely ends a sentence.
    static let abbreviations: Set<String> = [
        "dr", "mr", "mrs", "ms", "prof", "sr", "jr", "st", "mt", "vs", "etc", "no", "nr", "inc", "ltd",
        "co", "fig", "approx", "cf", "al", "ca", "vol", "ed", "esp", "est", "dept", "gen", "gov", "sen",
        "rev", "hon", "capt", "col", "lt", "sgt", "ave", "blvd", "rd",
    ]

    public func fix(in textBeforeCaret: String) -> Correction? {
        guard textBeforeCaret.hasSuffix(" ") else { return nil }
        let body = Array(textBeforeCaret.dropLast())
        var wordStart = body.count
        while wordStart > 0, body[wordStart - 1].isLetter { wordStart -= 1 }
        guard wordStart < body.count, let first = body[wordStart...].first, first.isLowercase else { return nil }
        // Whitespace between the sentence end and the word.
        var gapStart = wordStart
        while gapStart > 0, body[gapStart - 1].isWhitespace { gapStart -= 1 }
        guard gapStart < wordStart, gapStart > 0, ".!?".contains(body[gapStart - 1]) else { return nil }
        // The token that ends in the sentence end.
        var tokenStart = gapStart - 1
        while tokenStart > 0, !body[tokenStart - 1].isWhitespace { tokenStart -= 1 }
        let token = String(body[tokenStart..<gapStart]).trimmingCharacters(in: CharacterSet(charactersIn: "\"'([{\u{201C}\u{2018}"))
        guard !Self.isStopped(token) else { return nil }
        let word = String(body[wordStart...])
        let replacement = first.uppercased() + word.dropFirst() + " "
        return Correction(original: word + " ", replacement: replacement,
                          charactersBackFromCaret: word.count + 1, kind: .mechanical(rule: id))
    }

    /// Whether the token that ends in a sentence-end mark is not a sentence end.
    private static func isStopped(_ token: String) -> Bool {
        guard let mark = token.last else { return true }
        if mark != "." { return false }   // `!` and `?` end sentences
        let stem = token.dropLast()
        if stem.isEmpty || stem.hasSuffix(".") || stem.hasSuffix("\u{2026}") { return true }   // ellipsis
        if stem.contains(where: { ".:/@\\".contains($0) || $0.isNumber }) { return true }
        if stem.count == 1 { return true }   // initial, `z.`, `B.`
        return abbreviations.contains(stem.lowercased())
    }
}

/// Runs the enabled rules in order and returns the first fix. Logs `[gate]: mechanical-fix rule=<name>`
/// when a rule fires.
public struct MechanicalFixChecker: Sendable {
    private let rules: [any MechanicalFix]
    private let isEnabled: @Sendable (MechanicalFixRuleID) -> Bool
    private let language: @Sendable (String, String?) -> SpellLanguageVerdict
    private let log: @Sendable (String) -> Void

    /// - Parameter language: reads the language of the text before the caret (and the app's bundle id,
    ///   for a language pin) for the rules that need one. The default is unsure, so a language-bound rule never fires without a reader.
    public init(
        rules: [any MechanicalFix] = [DoubleSpaceFix(), RepeatedWordFix(), SpaceAfterPeriodFix(),
                                      LoneIFix(), SentenceCapitalFix()],
        isEnabled: @escaping @Sendable (MechanicalFixRuleID) -> Bool,
        language: @escaping @Sendable (String, String?) -> SpellLanguageVerdict = { _, _ in .open },
        log: @escaping @Sendable (String) -> Void = { _ in }
    ) {
        self.rules = rules
        self.isEnabled = isEnabled
        self.language = language
        self.log = log
    }

    public func correction(for context: TypingContext) -> Correction? {
        guard context.selectionLength == 0 else { return nil }
        for rule in rules where isEnabled(rule.id) {
            if let fix = rule.fix(in: context.textBeforeCaret) {
                if let needed = rule.requiredLanguage {
                    switch language(context.textBeforeCaret, context.bundleID) {
                    case .open:
                        log("[gate]: spell-language-open rule=\(rule.id.rawValue)")
                        continue
                    case .language(let tag):
                        guard tag == needed else { continue }
                    }
                }
                log("[gate]: mechanical-fix rule=\(rule.id.rawValue)")
                return fix
            }
        }
        return nil
    }
}

/// Adds the mechanical fixes beside a base spell checker. A spelling correction on the same word wins;
/// a mechanical fix is only offered when the base proposes none. The two switches are independent, so
/// this wraps the base checker from outside the spelling-fix switch.
public struct MechanicalFixSpellChecker: SpellChecker {
    private let base: any SpellChecker
    private let checker: MechanicalFixChecker

    public init(base: any SpellChecker, checker: MechanicalFixChecker) {
        self.base = base
        self.checker = checker
    }

    public func verdict(for context: TypingContext) async -> SpellVerdict {
        let verdict = await base.verdict(for: context)
        guard verdict.correction == nil, let fix = checker.correction(for: context) else { return verdict }
        switch verdict {
        case .clean: return .clean(fix)
        case .typoSuspected: return .typoSuspected(fix)
        }
    }
}
