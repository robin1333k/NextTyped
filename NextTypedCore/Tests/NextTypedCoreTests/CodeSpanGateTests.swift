import Testing
@testable import NextTypedCore

@Suite("CodeSpanGate")
struct CodeSpanGateTests {
    @Test(arguments: [
        ("", CodeSpanVerdict.notInCode),
        ("Use the ", .notInCode),
        ("Use the `fo", .inCode(.inline)),
        ("Use the `foo` ", .notInCode),
        ("Use the `foo`", .notInCode),
        ("a `b` and `c", .inCode(.inline)),
        ("Use ``a ` b", .inCode(.inline)),
        ("Use ``a ` b`` then", .notInCode),
        ("Use \\`not code", .notInCode),
        ("Use `a\\` still code", .notInCode),
        ("Use `a\nstill the same paragraph", .inCode(.inline)),
        ("Stray ` here\n\nNext paragraph", .notInCode),
        ("Stray ` here\n  \nNext paragraph", .notInCode),
        ("Stray ` here\nbacktick in the last line `", .notInCode),
        ("Intro\n```swift\nlet x = 1", .inCode(.fence)),
        ("Intro\n```swift\nlet x = 1\n```", .notInCode),
        ("Intro\n```swift\nlet x = 1\n```\nBack in prose", .notInCode),
        ("```\ncode\n\nmore code with `tick", .inCode(.fence)),
        ("~~~\ncode", .inCode(.fence)),
        ("~~~\ncode\n~~~ ", .notInCode),
        ("```\ncode\n~~~\nmore", .inCode(.fence)),
        ("````\ncode\n```\nmore", .inCode(.fence)),
        ("````\ncode\n````", .notInCode),
        ("Prose with `open\n```\nfence\n```\nafter", .notInCode),
        ("Mid-line ```` opens a four-tick span `x`", .inCode(.inline)),
        ("```", .inCode(.fence)),
        ("a\r\n```\r\ncode\r\n", .inCode(.fence)),
    ])
    func verdictTable(text: String, expected: CodeSpanVerdict) {
        #expect(CodeSpanGate.verdict(textBeforeCaret: text) == expected)
    }

    @Test func veryLongPrefixIsFast() {
        let text = String(repeating: "Plain prose with `code` spans and more words.\n", count: 20_000) + "`open"
        let clock = ContinuousClock()
        var verdict = CodeSpanVerdict.notInCode
        let elapsed = clock.measure { verdict = CodeSpanGate.verdict(textBeforeCaret: text) }
        #expect(verdict == .inCode(.inline))
        // A linear scan of 900 KB; 2 s leaves room for a debug build on a loaded Mac and still catches a quadratic scan.
        #expect(elapsed < .seconds(2))
    }
}
