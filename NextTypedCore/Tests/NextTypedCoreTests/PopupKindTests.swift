import Testing
@testable import NextTypedCore

@Suite struct PopupKindTests {
    @Test func knownNamesMap() {
        #expect(PopupKind.classify("true") == .true)
        #expect(PopupKind.classify("0") == .false)
        #expect(PopupKind.classify("ListBox") == .listbox)
        #expect(PopupKind.classify("dialog") == .dialog)
    }

    @Test func typedTextNeverSurvives() {
        let kind = PopupKind.classify("my secret password")
        #expect(kind == .other)
        #expect(kind.rawValue == "other")
    }
}
