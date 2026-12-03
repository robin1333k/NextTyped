import Foundation

/// Reduces a URL string to the host a site rule compares against. Nothing past the host is kept.
public enum SiteHost {
    /// Lowercased host with one leading `www.` removed, or `nil` when the string has no host
    /// (`file:`, `about:`, `data:`, malformed input).
    public static func normalize(_ urlString: String) -> String? {
        guard let host = URLComponents(string: urlString)?.host, !host.isEmpty else { return nil }
        return stripWWW(host.lowercased())
    }

    /// The site the menu offers a toggle for. A surface with a host replaces the memory. A hostless
    /// field in the same app (a browser's address bar, whose focus the open menu can take) keeps the
    /// earlier site; a hostless surface in another app forgets it.
    public static func remembered(previous: SurfaceIdentity?, surface: SurfaceIdentity) -> SurfaceIdentity? {
        if surface.host != nil { return surface }
        guard let previous, previous.bundleID == surface.bundleID else { return nil }
        return previous
    }

    static func stripWWW(_ host: String) -> String {
        host.hasPrefix("www.") && host.count > 4 ? String(host.dropFirst(4)) : host
    }
}

/// A per-website choice: a host pattern and whether completions are on there (CT-39).
/// `docs.google.com` matches that host only; `*.example.com` matches every host ending in
/// `.example.com` with at least one more label, never `example.com` itself.
public struct SiteRule: Sendable, Equatable {
    /// The normalized pattern: lowercase, no `www.`, a pasted URL reduced to its host.
    public let pattern: String
    public let enabled: Bool

    /// `nil` when `parse` refuses the pattern.
    public init?(pattern: String, enabled: Bool) {
        guard case .success(let rule) = SiteRule.parse(pattern: pattern, enabled: enabled) else { return nil }
        self = rule
    }

    private init(normalized: String, enabled: Bool) {
        self.pattern = normalized
        self.enabled = enabled
    }

    /// Parses a typed pattern and names the first reason it is refused.
    public static func parse(pattern: String, enabled: Bool) -> Result<SiteRule, SiteRuleInputError> {
        let trimmed = pattern.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .failure(.empty) }
        guard !trimmed.contains(where: \.isWhitespace) else { return .failure(.containsSpace) }
        var rest = trimmed
        var wildcard = false
        if rest.hasPrefix("*.") {
            wildcard = true
            rest = String(rest.dropFirst(2))
        }
        guard !rest.contains("*") else { return .failure(.misplacedWildcard) }
        let host = rest.contains("://") ? SiteHost.normalize(rest) : SiteHost.normalize("https://" + rest)
        guard let host else { return .failure(.noHost) }
        return .success(SiteRule(normalized: wildcard ? "*." + host : host, enabled: enabled))
    }

    /// Decodes the `siteRules` preference (an array of `{pattern, enabled}` dictionaries). Anything that
    /// is not an array yields no rules; an entry with a missing or mistyped field, or a pattern
    /// `init?` refuses, is dropped and never crashes.
    public static func decode(_ stored: Any?) -> [SiteRule] {
        guard let entries = stored as? [Any] else { return [] }
        return entries.compactMap { entry in
            guard let dict = entry as? [String: Any],
                  let pattern = dict["pattern"] as? String,
                  let enabled = dict["enabled"] as? Bool
            else { return nil }
            return SiteRule(pattern: pattern, enabled: enabled)
        }
    }

    public var isWildcard: Bool { pattern.hasPrefix("*.") }

    /// Whether this rule applies to `host` (already normalized, compared case-insensitively).
    public func matches(host: String) -> Bool {
        let host = SiteHost.stripWWW(host.lowercased())
        guard isWildcard else { return host == pattern }
        let suffix = String(pattern.dropFirst(1))   // ".example.com"
        return host.hasSuffix(suffix) && host.count > suffix.count
    }

    /// The most specific matching rule: an exact rule beats any wildcard, a longer wildcard suffix
    /// beats a shorter one, and the first of two equal patterns wins. `nil` when none matches.
    public static func mostSpecific(in rules: [SiteRule], for host: String) -> SiteRule? {
        var best: SiteRule?
        for rule in rules where rule.matches(host: host) {
            guard let current = best else { best = rule; continue }
            if rule.specificity > current.specificity { best = rule }
        }
        return best
    }

    private var specificity: Int { isWildcard ? pattern.count : Int.max }
}

/// The site of the app the user is writing in, kept where the predict path can write it and the status
/// line can read it in order. `note` runs inside the enablement decision, before the run's verdict
/// exists, so no later hop is needed to make the hold visible to that verdict.
public final class SiteMemory: @unchecked Sendable {
    private let lock = NSLock()
    private var site: SurfaceIdentity?
    private var held = false

    public init() {}

    /// Whether the last noted surface was hostless and the remembered site is the one kept from before it.
    public var heldFromHostlessField: Bool {
        lock.lock(); defer { lock.unlock() }
        return held
    }

    /// Records the surface of one enablement decision and returns the site now remembered.
    @discardableResult
    public func note(_ surface: SurfaceIdentity) -> SurfaceIdentity? {
        lock.lock(); defer { lock.unlock() }
        site = SiteHost.remembered(previous: site, surface: surface)
        held = surface.host == nil && site != nil
        return site
    }

    /// An app switch: the remembered site belongs to another app, so it goes.
    public func forget(unlessBundle bundleID: String) {
        lock.lock(); defer { lock.unlock() }
        if let site, site.bundleID != bundleID {
            self.site = nil
            held = false
        }
    }
}
