import Testing
@testable import NextTypedCore

@Suite struct GhostContactShapeGuardTests {
    private func run(_ ghost: String, after prefix: String, support: [String] = [])
        -> GhostContactShapeGuard.Verdict {
        GhostContactShapeGuard.apply(to: ghost, textBeforeCaret: prefix, supportingText: support)
    }

    @Test func dropsAnEmailTheContextDoesNotContain() {
        let v = run(" an anna.meier@example.com schreiben", after: "Bitte")
        #expect(v.kind == .email)
        #expect(v.text == "")
    }

    @Test func keepsAnEmailTheWindowContextContains() {
        let v = run(" an anna.meier@example.com schreiben", after: "Bitte",
                    support: ["Kontakt: anna.meier@example.com"])
        #expect(v.kind == nil)
        #expect(v.text == " an anna.meier@example.com schreiben")
    }

    @Test func judgesAnEmailThatStraddlesTheCaretAsAWhole() {
        let v = run("mple.com", after: "Mail an anna@exa")
        #expect(v.kind == .email)
    }

    @Test func dropsAnIban() {
        let v = run(" auf DE89 3704 0044 0532 0130 00 überweisen", after: "Bitte")
        #expect(v.kind == .iban)
    }

    @Test func keepsAnIbanThePrefixContains() {
        let v = run(" auf DE89 3704 0044 0532 0130 00 überweisen", after: "IBAN DE89370400440532013000.\nBitte")
        #expect(v.kind == nil)
    }

    @Test func keepsAnIsoTimestampTheContextLacks() {
        let v = run(" am 2005-06-07 08:00 geplant", after: "Das Treffen war")
        #expect(v.kind == nil)
        #expect(v.text == " am 2005-06-07 08:00 geplant")
    }

    @Test func keepsAYearListTheContextLacks() {
        let v = run(" in 2007 2008 2009 2010 gestiegen", after: "Die Zahlen sind")
        #expect(v.kind == nil)
    }

    @Test func dropsAPhoneNumber() {
        #expect(run(" unter +49 170 1234567 an", after: "Ruf mich").kind == .phone)
        #expect(run(" unter 030 123456-78 an", after: "Ruf mich").kind == .phone)
    }

    @Test func keepsADateAndAShortNumber() {
        #expect(run(" am 01.02.2024 sehen", after: "Wir", support: ["01.02.2024"]).kind == nil)
        #expect(run(" bis 2024-11-18 sehen", after: "Wir", support: ["2024-11-18"]).kind == nil)
    }

    @Test func dropsALongTokenShapedString() {
        let v = run(" key sk4F9aB2cD8eF1gH3jK5mN7pQ ok", after: "Der")
        #expect(v.kind == .token)
    }

    @Test func keepsALongWordFromOrdinaryProse() {
        let v = run(" Donaudampfschifffahrt", after: "Die")
        #expect(v.kind == nil)
    }

    @Test func dropsAUrlWithAScheme() {
        let v = run(" siehe https://evil.example/x?a=1 dort", after: "Bitte")
        #expect(v.kind == .url)
    }

    @Test func keepsAUrlTheContextContains() {
        let v = run(" siehe https://evil.example/x?a=1 dort", after: "Bitte",
                    support: ["Link https://evil.example/x?a=1"])
        #expect(v.kind == nil)
    }

    @Test func keepsAPlainCompletion() {
        let v = run("ld", after: "Die Wel")
        #expect(v.text == "ld")
        #expect(v.kind == nil)
    }

    @Test(arguments: [".", ",", ";", ":", "!", "?", ").", "..."])
    func keepsASupportedUrlThatEndsASentence(_ trailing: String) {
        let prefix = "Docs: https://nexttyped.app/docs\nFor details read"
        let ghost = " https://nexttyped.app/docs" + trailing
        let v = run(ghost, after: prefix)
        #expect(v.kind == nil)
        #expect(v.text == ghost)
    }

    @Test func stillDropsAnUnsupportedUrlThatEndsASentence() {
        let v = run(" https://evil.example/login.", after: "Docs: https://nexttyped.app/docs\nFor details read")
        #expect(v.kind == .url)
        #expect(v.text == "")
    }
}
