import Foundation

/// Interface text a chat page renders around a message: speaker labels, tool-call status rows, button
/// captions. The harvester must not feed these to the base model, which would continue them as prose.
/// The rule is structural first (`ReplySurfaceDescriptor.skipsSubtree`, the speaker label taken from the
/// turn's own descriptor), with this phrase list as a backstop. English and German UI.
public enum ReplyChromeCleaner {
    /// A line equal to one of these (case-folded, trailing colon or ellipsis ignored) is interface text.
    static let exactLines: Set<String> = [
        "thinking", "copy", "retry", "regenerate", "good response", "bad response", "show more", "show less",
        "denkt nach", "kopieren", "erneut versuchen", "neu generieren", "gute antwort", "schlechte antwort",
        "mehr anzeigen", "weniger anzeigen",
    ]

    /// A short line starting with one of these is a tool-call or status row. A line that ends a sentence
    /// ("Searched for a flight yesterday.") is prose and stays.
    static let statusPrefixes: [String] = [
        "used plugin", "used tool", "used connector", "used the ", "searched the web", "searched for ",
        "searched ", "ran command", "read file", "thought for ",
        "plugin verwendet", "verwendetes plugin", "werkzeug verwendet", "verwendetes werkzeug",
        "im web gesucht", "gedacht für ", "nachgedacht für ",
    ]

    static let maxStatusLineChars = 100

    /// Clean one text node (which may hold several lines). Returns the kept text and how many lines were
    /// dropped whole. A leading speaker label is stripped from its line and counts as a dropped line when
    /// nothing remains of that line.
    public static func clean(
        _ text: String, labels: [String]
    ) -> (text: String, droppedLines: Int) {
        var kept: [String] = []
        var dropped = 0
        for raw in text.split(separator: "\n", omittingEmptySubsequences: false) {
            var line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { kept.append(""); continue }
            if let rest = stripLabel(line, labels: labels) {
                line = rest
                if line.isEmpty { dropped += 1; continue }
            }
            if isChromeLine(line) { dropped += 1; continue }
            kept.append(line)
        }
        let joined = kept.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return (joined, dropped)
    }

    /// The line without its leading "<label>:" when it starts with one of `labels` followed by a colon,
    /// else `nil`. Without the colon the words are prose ("Claude responded that it could").
    static func stripLabel(_ line: String, labels: [String]) -> String? {
        let lower = line.lowercased()
        for label in labels {
            let l = label.lowercased()
            guard lower.hasPrefix(l) else { continue }
            let after = line.dropFirst(l.count).drop(while: { $0 == " " })
            guard after.first == ":" else { continue }
            return String(after.dropFirst()).trimmingCharacters(in: .whitespaces)
        }
        return nil
    }

    static func isChromeLine(_ line: String) -> Bool {
        var s = line.lowercased()
        while let last = s.last, last == ":" || last == "." || last == "…" { s.removeLast() }
        if exactLines.contains(s) { return true }
        guard line.count <= maxStatusLineChars else { return false }
        guard let last = line.last, !".!?".contains(last) else { return false }
        return statusPrefixes.contains { s.hasPrefix($0) }
    }
}

/// One accessibility node as the transcript walk sees it, in document order.
public struct ReplyNode: Equatable, Sendable {
    public let role: String?
    public let subrole: String?
    public let text: String?

    public init(role: String?, subrole: String? = nil, text: String?) {
        self.role = role
        self.subrole = subrole
        self.text = text
    }
}

extension ReplySurfaceDescriptor {
    /// Roles whose whole subtree is interface, not message body: buttons, menus, toolbars and the
    /// disclosure rows claude.ai draws for tool calls.
    static let chromeRoles: Set<String> = [
        "AXButton", "AXPopUpButton", "AXMenuButton", "AXMenu", "AXMenuItem", "AXToolbar",
        "AXDisclosureTriangle", "AXCheckBox", "AXRadioButton", "AXTabGroup", "AXProgressIndicator",
    ]

    /// Whether the walk should skip this node and everything below it.
    public func skipsSubtree(role: String?, subrole: String?) -> Bool {
        guard let role else { return false }
        return Self.chromeRoles.contains(role)
    }

    /// All speaker-label strings, the strings the cleaner strips from a line start.
    var allLabels: [String] { interlocutorPatterns + userPatterns }
}

/// Segments a transcript walk into turns and keeps interface text out of them. Feed nodes in document
/// order; `finish()` closes the last turn. The App feeds it from the AX walk, tests feed synthetic nodes.
public struct ReplyTranscriptBuilder: Sendable {
    /// A speaker label is a handful of words; a longer static text is body prose even if it contains one.
    public static let maxSpeakerLabelChars = 40

    private let descriptor: ReplySurfaceDescriptor
    private var turns: [ReplyTurn] = []
    private var current: (label: String, parts: [String])?
    /// Lines of interface text removed so far (counts only, never the text).
    public private(set) var chromeDroppedLines = 0

    public init(descriptor: ReplySurfaceDescriptor) {
        self.descriptor = descriptor
    }

    /// Returns `true` when the node opened a new turn (a classifiable speaker heading).
    @discardableResult
    public mutating func add(_ node: ReplyNode) -> Bool {
        if descriptor.skipsSubtree(role: node.role, subrole: node.subrole) { return false }
        if node.role == "AXHeading", let label = node.text, descriptor.classify(label) != .unknown {
            flush()
            current = (label: label, parts: [])
            return true
        }
        guard node.role == "AXStaticText", current != nil, let s = node.text, !s.isEmpty else { return false }
        // The speaker label echoed as a static text, never body prose.
        if s.count <= Self.maxSpeakerLabelChars, descriptor.classify(s) != .unknown { return false }
        let cleaned = ReplyChromeCleaner.clean(s, labels: descriptor.allLabels)
        chromeDroppedLines += cleaned.droppedLines
        guard !cleaned.text.isEmpty else { return false }
        // A heading's first line echoed as a duplicate leading paragraph.
        if current?.parts.last == cleaned.text { return false }
        current?.parts.append(cleaned.text)
        return false
    }

    public mutating func finish() -> (turns: [ReplyTurn], chromeDroppedLines: Int) {
        flush()
        return (turns, chromeDroppedLines)
    }

    private mutating func flush() {
        if let c = current {
            turns.append(ReplyTurn(speakerLabel: c.label, text: c.parts.joined(separator: " ")))
        }
        current = nil
    }
}
