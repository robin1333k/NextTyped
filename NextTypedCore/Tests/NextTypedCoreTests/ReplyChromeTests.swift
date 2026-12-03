import Testing
@testable import NextTypedCore

@Suite struct ReplyChromeTests {
    let recipe = ReplySurfaceDescriptor.anthropicChat
    var labels: [String] { recipe.allLabels }

    // MARK: Cleaner

    @Test func removesLeadingLabelAndPluginLine() {
        let r = ReplyChromeCleaner.clean(
            "Claude responded:\nUsed plugin roma roma: update items\nThe answer is 42.", labels: labels)
        #expect(r.text == "The answer is 42.")
        #expect(r.droppedLines == 2)
    }

    @Test func stripsLabelFromTheSameLineAsBody() {
        let r = ReplyChromeCleaner.clean("Claude responded: Sure, here you go.", labels: labels)
        #expect(r.text == "Sure, here you go.")
        #expect(r.droppedLines == 0)
    }

    @Test func germanLabelIsRemoved() {
        let r = ReplyChromeCleaner.clean("Claude hat geantwortet:\nHier ist die Lösung.", labels: labels)
        #expect(r.text == "Hier ist die Lösung.")
    }

    @Test func germanStatusLineIsRemoved() {
        let r = ReplyChromeCleaner.clean("Plugin verwendet: Roma\nFertig.", labels: labels)
        #expect(r.text == "Fertig.")
        #expect(r.droppedLines == 1)
    }

    @Test func sentenceWithRespondedStaysUntouched() {
        let s = "The server responded with a 500 and Claude responded that it would retry."
        let r = ReplyChromeCleaner.clean(s, labels: labels)
        #expect(r.text == s)
        #expect(r.droppedLines == 0)
    }

    @Test func proseStartingWithSearchedStays() {
        let s = "Searched for a flight yesterday."
        #expect(ReplyChromeCleaner.clean(s, labels: labels).text == s)
    }

    @Test func buttonCaptionsAndThinkingAreDropped() {
        let r = ReplyChromeCleaner.clean("Thinking\nCopy\nRetry\nReal text.\nKopieren", labels: labels)
        #expect(r.text == "Real text.")
        #expect(r.droppedLines == 4)
    }

    @Test func nothingLeftIsEmpty() {
        let r = ReplyChromeCleaner.clean("Claude responded:\nUsed tool web search", labels: labels)
        #expect(r.text == "")
        #expect(r.droppedLines == 2)
    }

    // MARK: Transcript builder (synthetic AX nodes, chrome between messages)

    @Test func onlyMessageTextIsReturnedInOrder() {
        var b = ReplyTranscriptBuilder(descriptor: recipe)
        let nodes: [ReplyNode] = [
            ReplyNode(role: "AXHeading", text: "You said:"),
            ReplyNode(role: "AXStaticText", text: "my question"),
            ReplyNode(role: "AXHeading", text: "Claude responded:"),
            ReplyNode(role: "AXStaticText", text: "Claude responded:"),
            ReplyNode(role: "AXStaticText", text: "Used plugin roma roma: update items"),
            ReplyNode(role: "AXStaticText", text: "First paragraph."),
            ReplyNode(role: "AXButton", text: "Copy"),
            ReplyNode(role: "AXStaticText", text: "Thinking"),
            ReplyNode(role: "AXStaticText", text: "Second paragraph."),
        ]
        for n in nodes { b.add(n) }
        let out = b.finish()
        #expect(out.turns.count == 2)
        #expect(recipe.selectReplyContext(from: out.turns) == "First paragraph. Second paragraph.")
        #expect(out.chromeDroppedLines == 2)
    }

    @Test func chromeOnlyReplyYieldsNoContext() {
        var b = ReplyTranscriptBuilder(descriptor: recipe)
        b.add(ReplyNode(role: "AXHeading", text: "Claude responded:"))
        b.add(ReplyNode(role: "AXStaticText", text: "Used plugin roma roma: update items"))
        let out = b.finish()
        #expect(recipe.selectReplyContext(from: out.turns) == nil)
        #expect(out.chromeDroppedLines == 1)
    }

    @Test func buttonSubtreesAreSkipped() {
        #expect(recipe.skipsSubtree(role: "AXButton", subrole: nil))
        #expect(!recipe.skipsSubtree(role: "AXStaticText", subrole: nil))
        #expect(!recipe.skipsSubtree(role: nil, subrole: nil))
    }

    @Test func bodyProseQuotingALabelIsKept() {
        var b = ReplyTranscriptBuilder(descriptor: recipe)
        b.add(ReplyNode(role: "AXHeading", text: "Claude responded:"))
        b.add(ReplyNode(role: "AXStaticText", text: "Earlier you said that the build was green, so I looked again."))
        let out = b.finish()
        #expect(recipe.selectReplyContext(from: out.turns)
            == "Earlier you said that the build was green, so I looked again.")
    }
}
