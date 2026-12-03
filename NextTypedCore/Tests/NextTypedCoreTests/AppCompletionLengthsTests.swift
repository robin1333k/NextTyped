import Testing
@testable import NextTypedCore

@Suite("Completion length per app")
struct AppCompletionLengthsTests {
    @Test func noOverrideUsesTheGlobalLength() {
        let o = AppCompletionLengths(decoding: nil)
        #expect(o.effectiveLength(app: "com.apple.TextEdit", global: .medium) == .medium)
        #expect(o.effectiveLength(app: nil, global: .long) == .long)
    }

    @Test func anOverrideAppliesToItsAppOnly() {
        let o = AppCompletionLengths(decoding: ["com.apple.TextEdit": "short"])
        #expect(o.effectiveLength(app: "com.apple.TextEdit", global: .long) == .short)
        #expect(o.effectiveLength(app: "com.apple.Notes", global: .long) == .long)
        #expect(o.override(for: "com.apple.TextEdit") == .short)
        #expect(o.override(for: "com.apple.Notes") == nil)
    }

    @Test func aGarbageStoredValueFallsBackToTheGlobalLength() {
        let o = AppCompletionLengths(decoding: ["a": "huge", "b": 7, "c": "word"])
        #expect(o.effectiveLength(app: "a", global: .long) == .long)
        #expect(o.effectiveLength(app: "b", global: .short) == .short)
        #expect(o.effectiveLength(app: "c", global: .long) == .word)
        #expect(AppCompletionLengths(decoding: "nonsense").effectiveLength(app: "a", global: .short) == .short)
    }

    @Test func settingNilRemovesTheOverride() {
        var o = AppCompletionLengths(decoding: ["a": "long"])
        o.set(nil, for: "a")
        #expect(o.effectiveLength(app: "a", global: .short) == .short)
        #expect(o.encoded.isEmpty)
        o.set(.word, for: "b")
        #expect(o.encoded == ["b": "word"])
    }
}
