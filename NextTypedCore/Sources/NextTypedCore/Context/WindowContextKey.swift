/// Identity of the page a cached window harvest belongs to.
///
/// The window alone is not enough: a Safari tab, a chat or a mail message changes the visible text
/// while the window element stays the same. The key adds the focused element and the window title,
/// so a content switch makes the cached text stale. A web page adds the URL of its `AXWebArea`: a chat
/// or conversation switch in Claude Desktop or Slack keeps window, field and title but changes the
/// URL path. Title and URL are kept only as hashes (in memory, per process), never as text.
public struct WindowContextKey: Equatable, Sendable, CustomStringConvertible {
    public let pid: Int32
    public let windowHash: Int
    public let focusedHash: Int
    /// `nil` when the window reports no title; distinct from an empty title.
    private let titleHash: Int?
    /// `nil` outside a web area or when the area reports no URL.
    private let pageHash: Int?

    public init(pid: Int32, windowHash: Int, focusedHash: Int, title: String?, pageURL: String? = nil) {
        self.pid = pid
        self.windowHash = windowHash
        self.focusedHash = focusedHash
        self.titleHash = title.map { $0.hashValue }
        self.pageHash = pageURL.map { $0.hashValue }
    }

    public var description: String {
        "WindowContextKey(pid: \(pid), window: \(windowHash), focused: \(focusedHash), title: \(titleHash == nil ? "none" : "hashed"), page: \(pageHash == nil ? "none" : "hashed"))"
    }
}
