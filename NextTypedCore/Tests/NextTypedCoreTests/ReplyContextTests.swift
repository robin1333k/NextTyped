import Testing
@testable import NextTypedCore

@Suite struct ReplyContextTests {
    let recipe = ReplySurfaceDescriptor.anthropicChat

    // MARK: Speaker classification (fail-closed)

    @Test func classifiesInterlocutorEN() {
        #expect(recipe.classify("Claude responded:") == .interlocutor)
        #expect(recipe.classify("Claude said") == .interlocutor)
    }

    @Test func classifiesUserEN() {
        #expect(recipe.classify("You said:") == .user)
    }

    @Test func classifiesInterlocutorDE() {
        // Defensive DE variants — a wrong guess is fail-closed, but the shipped guesses classify.
        #expect(recipe.classify("Claude hat geantwortet:") == .interlocutor)
    }

    @Test func classifiesUserDE() {
        #expect(recipe.classify("Du sagtest:") == .user)
        #expect(recipe.classify("Du hast gesagt:") == .user)
    }

    @Test func unknownLabelIsUnknown() {
        #expect(recipe.classify("System message") == .unknown)
        #expect(recipe.classify("Tool result") == .unknown)
    }

    @Test func nilOrEmptyLabelIsUnknown() {
        #expect(recipe.classify(nil) == .unknown)
        #expect(recipe.classify("") == .unknown)
    }

    @Test func caseInsensitive() {
        #expect(recipe.classify("CLAUDE RESPONDED") == .interlocutor)
        #expect(recipe.classify("you said") == .user)
    }

    @Test func userPatternWinsOverInterlocutor() {
        // A pathological label matching BOTH must classify as the user (never emit own text).
        let d = ReplySurfaceDescriptor(
            id: "t", bundleIDs: [],
            interlocutorPatterns: ["responded"],
            userPatterns: ["you"],
            headCapChars: 100
        )
        #expect(d.classify("You responded") == .user)
    }

    // MARK: Turn selection (most-recent interlocutor, fail-closed)

    @Test func selectsMostRecentInterlocutorTurn() {
        let turns = [
            ReplyTurn(speakerLabel: "You said:", text: "first question"),
            ReplyTurn(speakerLabel: "Claude responded:", text: "first answer"),
            ReplyTurn(speakerLabel: "You said:", text: "second question"),
            ReplyTurn(speakerLabel: "Claude responded:", text: "second answer"),
        ]
        #expect(recipe.selectReplyContext(from: turns) == "second answer")
    }

    @Test func ignoresTrailingUserTurn() {
        // The user is mid-reply: the last turn is theirs, but we want the interlocutor's PRIOR turn.
        let turns = [
            ReplyTurn(speakerLabel: "Claude responded:", text: "the answer"),
            ReplyTurn(speakerLabel: "You said:", text: "my half-typed reply"),
        ]
        #expect(recipe.selectReplyContext(from: turns) == "the answer")
    }

    @Test func failsClosedWhenNoInterlocutorTurn() {
        // Only user turns / unknown headings → emit nothing (never fall back to the user's own text).
        let turns = [
            ReplyTurn(speakerLabel: "You said:", text: "only me talking"),
            ReplyTurn(speakerLabel: nil, text: "unattributed chrome text"),
        ]
        #expect(recipe.selectReplyContext(from: turns) == nil)
    }

    @Test func failsClosedOnEmptyTurns() {
        #expect(recipe.selectReplyContext(from: []) == nil)
    }

    @Test func skipsEmptyInterlocutorText() {
        let turns = [
            ReplyTurn(speakerLabel: "Claude responded:", text: "   \n  "),
        ]
        #expect(recipe.selectReplyContext(from: turns) == nil)
    }

    @Test func trimsAndHeadCaps() {
        let long = String(repeating: "a", count: 5000)
        let turns = [ReplyTurn(speakerLabel: "Claude responded:", text: "  " + long + "  ")]
        let out = recipe.selectReplyContext(from: turns)
        #expect(out?.count == recipe.headCapChars)
    }

    // MARK: Applicability

    @Test func recipeAppliesToClaudeSurfaces() {
        #expect(recipe.bundleIDs.contains("com.anthropic.claudefordesktop"))
        #expect(recipe.bundleIDs.contains("com.apple.Safari") == false)
        #expect(recipe.bundleIDs.contains("com.apple.TextEdit") == false)
    }

    // MARK: Surface applicability (bundle plus host)

    @Test func claudeDesktopAppliesOnAnyHost() {
        #expect(recipe.applies(bundleID: "com.anthropic.claudefordesktop", siteHost: nil))
        #expect(recipe.applies(bundleID: "com.anthropic.claudefordesktop", siteHost: "mail.google.com"))
    }

    @Test func safariAppliesOnlyOnClaudeAi() {
        #expect(recipe.applies(bundleID: "com.apple.Safari", siteHost: "claude.ai"))
        #expect(recipe.applies(bundleID: "com.apple.Safari", siteHost: "mail.google.com") == false)
        #expect(recipe.applies(bundleID: "com.apple.Safari", siteHost: "claude.ai.evil.example") == false)
        #expect(recipe.applies(bundleID: "com.apple.Safari", siteHost: nil) == false)
    }

    @Test func otherAppsNeverApply() {
        #expect(recipe.applies(bundleID: "com.apple.TextEdit", siteHost: "claude.ai") == false)
    }
}

@Suite struct ReplyHarvestBackoffTests {
    @Test func firstHarvestIsAllowed() {
        #expect(ReplyHarvestBackoff().allowsHarvest(now: 100))
    }

    @Test func failedHarvestBlocksUntilWindowPasses() {
        var b = ReplyHarvestBackoff(window: 30)
        b.recordFailure(now: 100)
        #expect(b.allowsHarvest(now: 101) == false)
        #expect(b.allowsHarvest(now: 129.9) == false)
        #expect(b.allowsHarvest(now: 130))
    }

    @Test func successClearsTheBackoff() {
        var b = ReplyHarvestBackoff(window: 30)
        b.recordFailure(now: 100)
        b.recordSuccess()
        #expect(b.allowsHarvest(now: 101))
    }
}

@Suite struct ReplyOffPageLogTests {
    @Test func logsFirstOffPageHost() {
        var log = ReplyOffPageLog()
        let r1 = log.shouldLog(host: "localhost", focusedHash: 1, droppedCache: false)
        #expect(r1)
    }

    @Test func staysQuietOnTheSameHost() {
        var log = ReplyOffPageLog()
        _ = log.shouldLog(host: "localhost", focusedHash: 1, droppedCache: false)
        let r2 = log.shouldLog(host: "localhost", focusedHash: 1, droppedCache: false)
        #expect(!r2)
    }

    @Test func logsAgainWhenTheHostChanges() {
        var log = ReplyOffPageLog()
        _ = log.shouldLog(host: "example.com", focusedHash: 1, droppedCache: false)
        let r3 = log.shouldLog(host: "localhost", focusedHash: 1, droppedCache: false)
        #expect(r3)
    }

    @Test func logsAHostlessPageOnceAndThenAHost() {
        var log = ReplyOffPageLog()
        let r4 = log.shouldLog(host: nil, focusedHash: 1, droppedCache: false)
        #expect(r4)
        let r5 = log.shouldLog(host: nil, focusedHash: 1, droppedCache: false)
        #expect(!r5)
        let r6 = log.shouldLog(host: "localhost", focusedHash: 1, droppedCache: false)
        #expect(r6)
    }

    @Test func logsWhenACachedTurnWasDropped() {
        var log = ReplyOffPageLog()
        _ = log.shouldLog(host: "localhost", focusedHash: 1, droppedCache: false)
        let r7 = log.shouldLog(host: "localhost", focusedHash: 1, droppedCache: true)
        #expect(r7)
    }

    @Test func logsAgainAfterTheReplyPageAppliedAgain() {
        var log = ReplyOffPageLog()
        _ = log.shouldLog(host: "localhost", focusedHash: 1, droppedCache: false)
        log.replyPageApplied()
        let r8 = log.shouldLog(host: "localhost", focusedHash: 1, droppedCache: false)
        #expect(r8)
    }

    @Test func logsAgainOnTheSameHostWhenTheFocusedElementChanges() {
        var log = ReplyOffPageLog()
        _ = log.shouldLog(host: "localhost", focusedHash: 1, droppedCache: false)
        let again = log.shouldLog(host: "localhost", focusedHash: 2, droppedCache: false)
        #expect(again)
        let quiet = log.shouldLog(host: "localhost", focusedHash: 2, droppedCache: false)
        #expect(!quiet)
    }
}
