import Testing
@testable import NextTypedCore

@Suite("WindowContextKey")
struct WindowContextKeyTests {
    private func key(pid: Int32 = 10, window: Int = 1, focused: Int = 5, title: String? = "Inbox", url: String? = nil) -> WindowContextKey {
        WindowContextKey(pid: pid, windowHash: window, focusedHash: focused, title: title, pageURL: url)
    }

    @Test func sameWindowFieldAndTitleAreEqual() {
        #expect(key() == key())
    }

    @Test func aTabSwitchWithAnotherTitleChangesTheKey() {
        #expect(key(title: "Private letter") != key(title: "Public forum"))
    }

    @Test func aDifferentFocusedFieldChangesTheKey() {
        #expect(key(focused: 5) != key(focused: 6))
    }

    @Test func aDifferentWindowOrProcessChangesTheKey() {
        #expect(key(window: 1) != key(window: 2))
        #expect(key(pid: 10) != key(pid: 11))
    }

    @Test func aMissingTitleDiffersFromAnyTitleButEqualsAnotherMissingOne() {
        #expect(key(title: nil) != key(title: ""))
        #expect(key(title: nil) == key(title: nil))
    }

    @Test func theKeyHoldsNoTitleText() {
        let description = String(describing: key(title: "Secret subject"))
        #expect(!description.contains("Secret"))
    }

    @Test func aConversationSwitchWithSameWindowFieldAndTitleChangesTheKeyThroughTheURL() {
        #expect(key(title: "Claude", url: "https://claude.ai/chat/aaa") != key(title: "Claude", url: "https://claude.ai/chat/bbb"))
        #expect(key(title: "Claude", url: "https://claude.ai/chat/aaa") == key(title: "Claude", url: "https://claude.ai/chat/aaa"))
    }

    @Test func aMissingURLDiffersFromAnyURL() {
        #expect(key(url: nil) != key(url: "https://example.com/"))
        #expect(key(url: nil) == key(url: nil))
    }

    @Test func theKeyHoldsNoURLText() {
        let description = String(describing: key(url: "https://example.com/private-path"))
        #expect(!description.contains("private-path"))
    }
}
