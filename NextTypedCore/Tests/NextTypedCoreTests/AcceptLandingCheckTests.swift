import Testing
@testable import NextTypedCore

@Suite("AcceptLandingCheck")
struct AcceptLandingCheckTests {
    private func classify(_ before: String, _ inserted: String, _ host: String?) -> AcceptLandingOutcome {
        AcceptLandingCheck.classify(before: before, inserted: inserted, hostTextBeforeCaret: host)
    }

    @Test func landedWhenHostEndsWithBeforePlusInserted() {
        #expect(classify("Hello", " world", "Hello world") == .landed)
    }

    @Test func landedWhenHostHoldsEarlierTextToo() {
        #expect(classify("is nice", " today", "Intro line\nThe day is nice today") == .landed)
    }

    @Test func emptyBeforeIsNotMissingWhenHostDiffers() {
        #expect(classify("", "Hello", "Other") == .unverifiable(.diverged))
    }

    @Test func landedWithGermanUmlauts() {
        #expect(classify("Ich möchte", " über den", "Ich möchte über den") == .landed)
    }

    @Test func landedWhenInsertionEndsWithSpace() {
        #expect(classify("Hi", " there ", "Hi there ") == .landed)
    }

    @Test func landedWhenInsertionEndsWithNewline() {
        #expect(classify("Dear Sam,", "\n\nthanks", "Dear Sam,\n\nthanks") == .landed)
    }

    @Test func missingWhenNothingLanded() {
        #expect(classify("Hello", " world", "Hello") == .missing)
    }

    @Test func missingWhenOnlyPartOfTheWordLanded() {
        #expect(classify("Hello", " world", "Hello wor") == .missing)
    }

    @Test func lateEchoStillShowingOldTextCountsAsMissing() {
        #expect(classify("Guten Tag", " zusammen", "Guten Tag") == .missing)
    }

    @Test func extraSpaceAfterTheInsertedText() {
        #expect(classify("Hello", " world", "Hello world ") == .extraSpace)
    }

    @Test func extraSpaceBetweenOldTextAndInsertedText() {
        #expect(classify("Hello ", " world", "Hello   world") == .extraSpace)
    }

    @Test func doubleWhenTheInsertionLandedTwice() {
        #expect(classify("Hello", " world", "Hello world world") == .double)
    }

    @Test func doubleWithEmptyTextBefore() {
        #expect(classify("", "abc", "abcabc") == .double)
    }

    @Test func noAXTextIsUnverifiable() {
        #expect(classify("Hello", " world", nil) == .unverifiable(.noAXText))
    }

    @Test func unrelatedHostTextIsUnverifiable() {
        #expect(classify("Hello", " world", "Something else") == .unverifiable(.diverged))
    }

    @Test func logTokensCarryKindsOnly() {
        #expect(AcceptLandingOutcome.landed.logToken == "landed")
        #expect(AcceptLandingOutcome.missing.logToken == "mismatch kind=missing")
        #expect(AcceptLandingOutcome.extraSpace.logToken == "mismatch kind=extra-space")
        #expect(AcceptLandingOutcome.double.logToken == "mismatch kind=double")
        #expect(AcceptLandingOutcome.unverifiable(.echoTimeout).logToken == "unverifiable reason=echo-timeout")
    }
}
