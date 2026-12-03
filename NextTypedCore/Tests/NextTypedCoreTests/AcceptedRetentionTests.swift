import Foundation
import Testing
@testable import NextTypedCore

@Suite struct AcceptedRetentionTests {
    private func entry(inserted: Int = 10, lengthAfter: Int? = 100, at: Double = 0,
                       position: CaretWordPosition = .boundary) -> PendingRetention {
        PendingRetention(fieldToken: 1, insertedCharacters: inserted, fieldLengthAfterInsert: lengthAfter,
                         acceptedAtSeconds: at, position: position)
    }

    // MARK: Outcomes

    /// A field as the App reads it: a string, answering digests of UTF-16 ranges.
    private func digests(of field: String) -> (Int, Int) -> UInt64? {
        let units = Array(field.utf16)
        return { start, length in
            guard start >= 0, start + length <= units.count else { return nil }
            return RangeDigest.of(String(decoding: units[start..<start + length], as: UTF16.self))
        }
    }

    private func accepted(_ text: String, in field: String) -> PendingRetention {
        let start = (field as NSString).range(of: text).location
        return PendingRetention(fieldToken: 1, insertedCharacters: text.count, fieldLengthAfterInsert: field.utf16.count,
                                acceptedAtSeconds: 0, position: .boundary,
                                startUTF16: start, lengthUTF16: text.utf16.count, digest: RangeDigest.of(text))
    }

    private func outcome(_ e: PendingRetention, now: String) -> RetentionOutcome {
        AcceptedRetentionLedger.outcome(of: e, currentFieldLength: now.utf16.count, digestOfRange: digests(of: now))
    }

    @Test func anUntouchedRangeIsKept() {
        let e = accepted(" laeuft", in: "Der Hund laeuft")
        #expect(outcome(e, now: "Der Hund laeuft") == .kept(7))
    }

    @Test func typingOnAfterTheRangeKeepsIt() {
        let e = accepted(" laeuft", in: "Der Hund laeuft")
        #expect(outcome(e, now: "Der Hund laeuft schnell durch den Park") == .kept(7))
    }

    @Test func typingBeforeTheRangeMovesItAndKeepsIt() {
        let e = accepted(" laeuft", in: "Der Hund laeuft")
        #expect(outcome(e, now: "Heute: Der Hund laeuft") == .kept(7))
    }

    @Test func deletingTheRangeWhileTypingOnIsLostEvenIfTheFieldDidNotShrink() {
        let e = accepted(" laeuft", in: "Der Hund laeuft")
        #expect(outcome(e, now: "Der Hund und noch viel mehr Text") == .kept(0))
    }

    @Test func deletingTheRangeShrinksTheFieldAndIsLost() {
        let e = accepted(" laeuft", in: "Der Hund laeuft")
        #expect(outcome(e, now: "Der Hund") == .kept(0))
    }

    @Test func aPartlyEditedRangeIsLost() {
        let e = accepted(" laeuft", in: "Der Hund laeuft")
        #expect(outcome(e, now: "Der Hund laeuf") == .kept(0))
    }

    @Test func anEntryWithoutARangeOrAnUnreadableFieldIsUnknown() {
        let e = accepted(" laeuft", in: "Der Hund laeuft")
        #expect(AcceptedRetentionLedger.outcome(of: e, currentFieldLength: nil, digestOfRange: { _, _ in nil }) == .unknown)
        #expect(AcceptedRetentionLedger.outcome(of: entry(), currentFieldLength: 100, digestOfRange: { _, _ in 1 }) == .unknown)
        #expect(AcceptedRetentionLedger.outcome(of: e, currentFieldLength: 15, digestOfRange: { _, _ in nil }) == .unknown)
    }

    @Test func theTextInEffectsFollowsTheCharacterCount() {
        let ghost = Presentation.continuation(ContinuationGhost(" laeuft"))
        #expect(AcceptedWordCount.textInEffects([.insert(" laeuft")], showing: ghost) == " laeuft")
        #expect(AcceptedWordCount.textInEffects([.insert(" laeuft")], showing: .none) == "")
    }

    // MARK: Timing

    @Test func anEntryIsDueAfterThirtySecondsOnly() {
        var ledger = AcceptedRetentionLedger()
        ledger.register(entry(at: 100))
        #expect(ledger.takeDue(atSeconds: 129.9).isEmpty)
        #expect(ledger.takeDue(atSeconds: 130).count == 1)
        #expect(ledger.pending.isEmpty)
    }

    @Test func aFocusChangeTakesEveryEntryAtOnce() {
        var ledger = AcceptedRetentionLedger()
        ledger.register(entry(at: 100))
        ledger.register(entry(at: 105))
        #expect(ledger.takeAll().count == 2)
        #expect(ledger.takeAll().isEmpty)
    }

    @Test func anAcceptThatInsertedNothingIsNotRegistered() {
        var ledger = AcceptedRetentionLedger()
        ledger.register(entry(inserted: 0))
        #expect(ledger.pending.isEmpty)
    }

    // MARK: Batch and day arithmetic

    @Test func keptAndUnknownOutcomesFoldIntoTheBatchDifferently() {
        var batch = UsageBatch()
        let e = entry()
        batch.noteRetention(.kept(6), of: e)
        batch.noteRetention(.unknown, of: e)
        #expect(batch.measuredCharacters == 10)
        #expect(batch.keptCharacters == 6)
    }

    @Test func keptShareIsKeptOverMeasured() {
        var stats = UsageStatistics()
        let day = UsageDay(daysSinceEpoch: 20_000)
        stats.record(UsageBatch(measuredCharacters: 40, keptCharacters: 30), on: day)
        #expect(stats[day].keptSharePercent == 75)
        #expect(DayUsage().keptSharePercent == nil)
    }

    @Test func suggestedShareIsInsertedOverKeystrokesPlusInserted() {
        var stats = UsageStatistics()
        let day = UsageDay(daysSinceEpoch: 20_000)
        stats.record(UsageBatch(keystrokes: 90, insertedCharacters: 30), on: day)
        #expect(stats[day].suggestedSharePercent == 25)
        #expect(DayUsage().suggestedSharePercent == nil)
    }

    @Test func shownAndAcceptedAreSplitByCaretPosition() {
        var batch = UsageBatch()
        batch.noteShown(.midWord)
        batch.noteShown(.boundary)
        batch.noteShown(.boundary)
        batch.noteAccept(characters: 7, from: .boundary)
        batch.noteAccept(characters: 4, from: .midWord)
        var stats = UsageStatistics()
        let day = UsageDay(daysSinceEpoch: 20_000)
        stats.record(batch, on: day)
        #expect(stats[day].shownMidWord == 1)
        #expect(stats[day].shownBoundary == 2)
        #expect(stats[day].acceptedMidWord == 1)
        #expect(stats[day].acceptedBoundary == 1)
        #expect(stats[day].insertedCharacters == 11)
        #expect(stats.totals.shownBoundary == 2)
    }

    @Test func aFileWrittenBeforeTheNewCountersStillDecodes() throws {
        let old = #"{"days":{"20000":{"acceptedWords":3,"keystrokes":40,"activeSeconds":30,"acceptedWordsByApp":{"a":3}}}}"#
        let stats = try JSONDecoder().decode(UsageStatistics.self, from: Data(old.utf8))
        let day = stats[UsageDay(daysSinceEpoch: 20_000)]
        #expect(day.acceptedWords == 3)
        #expect(day.insertedCharacters == 0)
        #expect(day.shownMidWord == 0)
    }

    @Test func newCountersSurviveARoundTripAndTheWindowStillPrunes() throws {
        var stats = UsageStatistics()
        let today = UsageDay(daysSinceEpoch: 20_000)
        stats.record(UsageBatch(insertedCharacters: 5, measuredCharacters: 5, keptCharacters: 2), on: today.advanced(by: -100))
        stats.record(UsageBatch(insertedCharacters: 8, measuredCharacters: 8, keptCharacters: 8), on: today)
        let back = try JSONDecoder().decode(UsageStatistics.self, from: JSONEncoder().encode(stats))
        #expect(back == stats)
        #expect(back.days.count == 1)
        #expect(back[today].keptCharacters == 8)
    }

    // MARK: Caret position and character count

    @Test func caretPositionFollowsTheCharacterBeforeTheCaret() {
        #expect(CaretWordPosition.classify(textBeforeCaret: "Der Hu") == .midWord)
        #expect(CaretWordPosition.classify(textBeforeCaret: "Der Hund ") == .boundary)
        #expect(CaretWordPosition.classify(textBeforeCaret: "Ende.") == .boundary)
        #expect(CaretWordPosition.classify(textBeforeCaret: "") == .boundary)
        #expect(CaretWordPosition.classify(textBeforeCaret: "Nr 4") == .midWord)
    }

    @Test func insertedCharactersCountOnlyAContinuationAccept() {
        let ghost = Presentation.continuation(ContinuationGhost(" laeuft"))
        #expect(AcceptedWordCount.charactersInEffects([.insert(" laeuft")], showing: ghost) == 7)
        #expect(AcceptedWordCount.charactersInEffects([.insert(" laeuft")], showing: .none) == 0)
    }
}
