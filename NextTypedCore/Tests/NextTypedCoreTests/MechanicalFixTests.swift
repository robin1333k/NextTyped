import Foundation
import Testing
@testable import NextTypedCore

private final class LogLines: @unchecked Sendable {
    private let lock = NSLock()
    private var _lines: [String] = []
    var lines: [String] { lock.withLock { _lines } }
    func add(_ s: String) { lock.withLock { _lines.append(s) } }
}

private func checker(off: Set<MechanicalFixRuleID> = [], log: @escaping @Sendable (String) -> Void = { _ in }) -> MechanicalFixChecker {
    MechanicalFixChecker(isEnabled: { !off.contains($0) }, log: log)
}

private func fix(_ text: String, off: Set<MechanicalFixRuleID> = []) -> Correction? {
    checker(off: off).correction(for: TypingContext(textBeforeCaret: text))
}

@Suite struct MechanicalFixTests {
    // MARK: double-space

    @Test func doubleSpaceCollapsesToOne() {
        let c = fix("See you  ")
        #expect(c?.original == "  ")
        #expect(c?.replacement == " ")
        #expect(c?.charactersBackFromCaret == 2)
        #expect(c?.kind == .mechanical(rule: .doubleSpace))
    }

    @Test(arguments: [
        "See you ",              // one space
        "See you   ",            // three spaces: alignment, not a typo
        "First line\n  ",        // indentation after a line start
        "  ",                    // nothing before
        "It ended.  ",           // two spaces after a period
    ])
    func doubleSpaceIgnoresItsStopList(text: String) {
        #expect(fix(text) == nil)
    }

    // MARK: repeated-word

    @Test func repeatedWordDropsTheSecond() {
        let c = fix("I went to the the ")
        #expect(c?.original == "the the ")
        #expect(c?.replacement == "the ")
        #expect(c?.charactersBackFromCaret == 8)
        #expect(c?.kind == .mechanical(rule: .repeatedWord))
    }

    @Test func repeatedWordIgnoresCaseWhenComparing() {
        #expect(fix("The the ")?.replacement == "The ")
    }

    @Test(arguments: [
        "he said that that ",    // stop list
        "he had had ",
        "ha ha ",
        "a a ",                  // one-letter word
        "I paid 20 20 ",         // numbers
        "the the",               // second word not closed: could be a prefix of `theory`
        "the then ",             // different words
        "re-the the ",           // first word is not a token start
        "the  the ",             // two spaces between
    ])
    func repeatedWordIgnoresItsStopList(text: String) {
        #expect(fix(text) == nil)
    }

    // MARK: space-after-period

    @Test func spaceAfterPeriodInsertsTheSpace() {
        let c = fix("Thanks for that.Now")
        #expect(c?.original == ".Now")
        #expect(c?.replacement == ". Now")
        #expect(c?.charactersBackFromCaret == 4)
        #expect(c?.kind == .mechanical(rule: .spaceAfterPeriod))
    }

    @Test func spaceAfterPeriodWorksInsideAQuote() {
        #expect(fix("He wrote \"done.Then")?.replacement == ". Then")
    }

    @Test(arguments: [
        "see www.Example",       // www host
        "open example.Com",      // domain ending
        "https://site.org/a.Bcd",// URL
        "mail me@site.Org",      // e-mail
        "file.name.Swift",       // several dots
        "version 1.5",           // version
        "z.B",                   // abbreviation, one-letter parts
        "e.g.Some",              // several dots
        "Dr.Smith",              // capital before the period
        "done. Now",             // already spaced
        "that.No",               // capital word too short to judge yet
        "that.now",              // lowercase after the period
    ])
    func spaceAfterPeriodIgnoresItsStopList(text: String) {
        #expect(fix(text) == nil)
    }

    // MARK: switches, selection, log

    @Test func aRuleSwitchedOffNeverFires() {
        #expect(fix("See you  ", off: [.doubleSpace]) == nil)
        #expect(fix("the the ", off: [.repeatedWord]) == nil)
        #expect(fix("that.Now", off: [.spaceAfterPeriod]) == nil)
        #expect(fix("See you  ", off: [.repeatedWord, .spaceAfterPeriod])?.kind == .mechanical(rule: .doubleSpace))
    }

    @Test func aSelectionBlocksEveryRule() {
        let context = TypingContext(textBeforeCaret: "See you  ", selectionLength: 3)
        #expect(checker().correction(for: context) == nil)
    }

    @Test func aFiringRuleLogsItsGateToken() {
        let log = LogLines()
        _ = checker(log: log.add).correction(for: TypingContext(textBeforeCaret: "the the "))
        #expect(log.lines == ["[gate]: mechanical-fix rule=repeated-word"])
    }

    // MARK: order against the spell checker

    private struct FixedSpell: SpellChecker {
        let verdictValue: SpellVerdict
        func verdict(for context: TypingContext) async -> SpellVerdict { verdictValue }
    }

    @Test func aSpellCorrectionOnTheSameWordWins() async {
        let spell = Correction(original: "Nwo", replacement: "Now", charactersBackFromCaret: 3)
        let combined = MechanicalFixSpellChecker(base: FixedSpell(verdictValue: .clean(spell)), checker: checker())
        let verdict = await combined.verdict(for: TypingContext(textBeforeCaret: "that.Now"))
        #expect(verdict == .clean(spell))
    }

    @Test func aMechanicalFixShowsWhenTheSpellCheckerHasNone() async {
        let combined = MechanicalFixSpellChecker(base: FixedSpell(verdictValue: .clean(nil)), checker: checker())
        let verdict = await combined.verdict(for: TypingContext(textBeforeCaret: "that.Now"))
        #expect(verdict.correction?.replacement == ". Now")
    }

    @Test func aSuspectedTypoStaysSuspectedWithTheFix() async {
        let combined = MechanicalFixSpellChecker(base: FixedSpell(verdictValue: .typoSuspected(nil)), checker: checker())
        let verdict = await combined.verdict(for: TypingContext(textBeforeCaret: "See you  "))
        #expect(verdict.isTypoSuspected)
        #expect(verdict.correction?.replacement == " ")
    }
}

// MARK: capital rules (off by default, English only)

private func capitalChecker(language: SpellLanguageVerdict = .language("en"),
                            on: Set<MechanicalFixRuleID> = [.loneI, .sentenceCapital],
                            log: @escaping @Sendable (String) -> Void = { _ in }) -> MechanicalFixChecker {
    MechanicalFixChecker(isEnabled: { on.contains($0) }, language: { _, _ in language }, log: log)
}

private func capitalFix(_ text: String, language: SpellLanguageVerdict = .language("en"),
                        on: Set<MechanicalFixRuleID> = [.loneI, .sentenceCapital]) -> Correction? {
    capitalChecker(language: language, on: on).correction(for: TypingContext(textBeforeCaret: text))
}

@Suite struct MechanicalCapitalFixTests {
    @Test func theCapitalRulesStartOffAndTheOthersOn() {
        #expect(!MechanicalFixRuleID.loneI.isOnByDefault)
        #expect(!MechanicalFixRuleID.sentenceCapital.isOnByDefault)
        #expect(MechanicalFixRuleID.doubleSpace.isOnByDefault)
        #expect(MechanicalFixRuleID.loneI.defaultsKey == "mechanicalFixLoneI")
        #expect(MechanicalFixRuleID.sentenceCapital.defaultsKey == "mechanicalFixSentenceCapital")
        #expect(MechanicalFixRuleID.repeatedWord.defaultsKey == "mechanicalFix.repeated-word")
    }

    @Test func loneILowercaseBecomesCapital() {
        let c = capitalFix("Yesterday i ")
        #expect(c?.original == "i ")
        #expect(c?.replacement == "I ")
        #expect(c?.charactersBackFromCaret == 2)
        #expect(c?.kind == .mechanical(rule: .loneI))
    }

    @Test func loneIWorksAtTheStartAndInsideAQuote() {
        #expect(capitalFix("i ")?.replacement == "I ")
        #expect(capitalFix("He said \"i ")?.replacement == "I ")
    }

    @Test(arguments: ["Yesterday i", "this is ", "hi ", "i'm ", "(i) ", "Chapter I "])
    func loneIIgnoresOtherShapes(text: String) {
        #expect(capitalFix(text, on: [.loneI]) == nil)
    }

    @Test func sentenceCapitalFixesAfterAPeriod() {
        let c = capitalFix("Hello. how ")
        #expect(c?.original == "how ")
        #expect(c?.replacement == "How ")
        #expect(c?.charactersBackFromCaret == 4)
        #expect(c?.kind == .mechanical(rule: .sentenceCapital))
    }

    @Test(arguments: ["Wow! really ", "Really? yes ", "End of it.\nnext ", "Done.  then "])
    func sentenceCapitalFixesAfterOtherSentenceEnds(text: String) {
        #expect(capitalFix(text)?.kind == .mechanical(rule: .sentenceCapital))
    }

    @Test(arguments: [
        "Use e.g. this ",          // abbreviation with inner dots
        "That is, i.e. this ",
        "See Dr. smith ",          // title
        "Mr. jones ",
        "milk, eggs, etc. and ",
        "Es ist z. B. das ",       // single letters
        "1. do this ",             // list marker
        "It costs 3.5. then ",     // number
        "Open notes.txt. then ",   // file name token
        "Visit example.com/a. then ",
        "Wait... then ",           // ellipsis
        "Hello. Then ",            // already capital
        "Hello.how ",              // no gap
        "hello how ",              // no sentence end
        "Hello, how ",
        "Hello. 4 ",
    ])
    func sentenceCapitalIgnoresItsStopList(text: String) {
        #expect(capitalFix(text, on: [.sentenceCapital]) == nil)
    }

    @Test func aSentenceStartedByLoneIGetsTheLoneIFix() {
        #expect(capitalFix("Hello. i ")?.kind == .mechanical(rule: .loneI))
    }

    @Test func germanTextNeverGetsACapitalFix() {
        #expect(capitalFix("Hallo. wie ", language: .language("de")) == nil)
        #expect(capitalFix("ich habe i ", language: .language("de")) == nil)
    }

    @Test func anUnsureLanguageGivesNoFixAndLogsTheOpenToken() {
        let lines = LogLines()
        let c = capitalChecker(language: .open, log: lines.add)
        #expect(c.correction(for: TypingContext(textBeforeCaret: "Hello. how ")) == nil)
        #expect(lines.lines == ["[gate]: spell-language-open rule=sentence-capital"])
    }

    @Test func aSwitchedOffCapitalRuleNeverFires() {
        #expect(capitalFix("Hello. how ", on: []) == nil)
        #expect(capitalFix("Yesterday i ", on: [.sentenceCapital]) == nil)
    }

    @Test func aFiringCapitalRuleLogsItsGateToken() {
        let lines = LogLines()
        _ = capitalChecker(log: lines.add).correction(for: TypingContext(textBeforeCaret: "Hello. how "))
        #expect(lines.lines == ["[gate]: mechanical-fix rule=sentence-capital"])
    }

    @Test func theLanguageFreeRulesIgnoreTheLanguage() {
        let c = capitalChecker(language: .language("de"), on: [.doubleSpace])
        #expect(c.correction(for: TypingContext(textBeforeCaret: "Hallo  "))?.kind == .mechanical(rule: .doubleSpace))
    }
}
