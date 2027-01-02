import Foundation

/// One row of the Link Rules editor: "Open <kind> <pattern> in <profile>",
/// optionally "or in <profile>" more times: the profiles to use, in order,
/// on a Mac that doesn't have the ones before (another browser on a work
/// laptop, say). The link opens in the first one this Mac has.
public struct Rule: Codable, Equatable, Identifiable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Sendable {
        case contains     // "URLs containing"
        case startsWith   // "URLs starting with"
        case domain       // "domains matching"
    }

    public var id: UUID
    public var kind: Kind
    public var pattern: String
    /// Bundle id of the browser the rule opens links in.
    public var browser: String
    /// The profile within that browser (`BrowserProfile.directory`).
    public var profile: String
    /// Where the link opens when this Mac has neither the first profile nor
    /// any backup before this one. Empty for most rules.
    public var backups: [ProfileRef]
    /// The first choice: the profile the rule was written for.
    public var target: ProfileRef { ProfileRef(browser: browser, directory: profile) }
    /// Every profile the rule names, first choice first.
    public var targets: [ProfileRef] { [target] + backups }

    public init(id: UUID = UUID(), kind: Kind, pattern: String, browser: String = Browser.brave.bundleId, profile: String,
                backups: [ProfileRef] = []) {
        self.id = id; self.kind = kind; self.pattern = pattern; self.browser = browser; self.profile = profile
        self.backups = backups
    }

    /// The first of the rule's profiles that `available` accepts, or nil
    /// when this Mac has none of them.
    public func opensIn(_ available: (ProfileRef) -> Bool) -> ProfileRef? { targets.first(where: available) }

    /// Replaces every profile the rule names, first choice first. A profile
    /// named twice keeps only its first place. Does nothing for an empty list.
    public mutating func setTargets(_ list: [ProfileRef]) {
        var seen = Set<ProfileRef>()
        let unique = list.filter { seen.insert($0).inserted }
        guard let first = unique.first else { return }
        browser = first.browser; profile = first.directory
        backups = Array(unique.dropFirst())
    }

    private enum CodingKeys: String, CodingKey { case id, kind, pattern, browser, profile, backups }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        kind = try c.decode(Kind.self, forKey: .kind)
        pattern = try c.decode(String.self, forKey: .pattern)
        // Before 0.2 betterlink only knew Brave, so a rule without a browser is Brave's.
        browser = try c.decodeIfPresent(String.self, forKey: .browser) ?? Browser.brave.bundleId
        profile = try c.decode(String.self, forKey: .profile)
        // Rules written before backups had one profile.
        backups = try c.decodeIfPresent([ProfileRef].self, forKey: .backups) ?? []
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(kind, forKey: .kind)
        try c.encode(pattern, forKey: .pattern)
        try c.encode(browser, forKey: .browser)
        try c.encode(profile, forKey: .profile)
        // Left out when empty, so a rules.json without backups reads the same to an older betterlink.
        if !backups.isEmpty { try c.encode(backups, forKey: .backups) }
    }


    /// Why the pattern can never match, or nil when it is usable.
    public var problem: String? {
        switch kind {
        case .contains:
            return pattern.trimmingCharacters(in: .whitespaces).isEmpty ? "Enter some text to look for." : nil
        case .domain:
            return Self.domain(from: pattern) == nil ? "Enter a domain such as acme.com." : nil
        case .startsWith:
            return Self.prefixLink(from: pattern) == nil ? "Enter the start of a link, such as https://app.acme.com/swap." : nil
        }
    }

    /// Why this rule isn't accepted when someone writes it, or nil. Stricter
    /// than `problem`: a saved rule like these keeps working as it does, but
    /// does something other than it reads, so a new one is refused with what to write.
    public var refusal: String? {
        let p = pattern.trimmingCharacters(in: .whitespaces)
        if kind != .contains, Self.isInternational(p) {
            return "Links to a domain with letters outside a to z (or one starting with xn--) always open in the fallback profile, so a rule for one never applies."
        }
        if kind == .startsWith {
            let lower = p.lowercased()
            if !lower.hasPrefix("http://"), !lower.hasPrefix("https://"),
               lower.hasPrefix("http:") || lower.hasPrefix("https:") || lower.range(of: "^[a-z][a-z0-9+.-]*://", options: .regularExpression) != nil {
                return "Begin with http:// or https://, such as https://app.acme.com/swap, or with the domain."
            }
        }
        if let problem { return problem }
        if kind == .domain, let link = Self.domainLink(from: pattern),
           link.port != nil || link.path != "/" || link.query != nil || link.fragment != nil {
            return "A domain rule covers every page and port of \(link.host). Enter \(link.host), or make it a rule for URLs starting with \(p)."
        }
        return nil
    }

    /// What the rule covers, for the reason a link went where it did: the
    /// domain a domain rule compares, which may be less than it was given.
    var covers: String { kind == .domain ? Self.domain(from: pattern) ?? pattern : pattern }

    /// Whether the pattern's host is one `LinkParser` leaves to the browser.
    private static func isInternational(_ pattern: String) -> Bool {
        var s = pattern[...]
        if let r = s.range(of: "://") { s = s[r.upperBound...] }
        let host = s.prefix { !"/\\?#".contains($0) }
        return !host.allSatisfy(\.isASCII) || host.lowercased().split(separator: ".").contains { $0.hasPrefix("xn--") }
    }

    /// "%c3" and "%C3" are the same byte.
    private static func uppercasingEscapes(_ s: String) -> String {
        guard s.contains("%") else { return s }
        var left = 0
        return String(s.map { c -> Character in
            if c == "%" { left = 2; return c }
            guard left > 0 else { return c }
            left -= 1
            return c.isHexDigit ? Character(c.uppercased()) : c
        })
    }

    public func matches(_ link: Link) -> Bool {
        switch kind {
        case .contains:
            // The link as handed to the browser, or as people read it: a
            // pattern such as "café" or "tab[]=" matches whether the link
            // spells it out or percent-encodes it.
            let needle = pattern.trimmingCharacters(in: .whitespaces).lowercased()
            guard !needle.isEmpty else { return false }
            return link.href.lowercased().contains(needle) || Self.decodingEscapes(link.href).lowercased().contains(needle)
        case .domain:
            // acme.com matches acme.com and any subdomain, never
            // evil-acme.com or acme.com.evil.com.
            guard let d = Self.domain(from: pattern) else { return false }
            return link.host == d || link.host.hasSuffix("." + d)
        case .startsWith:
            // The host must be equal, so app.acme.com.evil.com never
            // matches a rule for https://app.acme.com.
            guard let p = Self.prefixLink(from: pattern) else { return false }
            if let scheme = p.scheme, scheme != link.scheme { return false }
            guard p.link.host == link.host, p.link.port == link.port else { return false }
            // A "#" with something after it is part of what the link starts
            // with (app.acme.com/#/billing); a bare one names no place.
            let place = p.link.fragment.flatMap { $0.isEmpty ? nil : "#" + $0 }
            let rest = Self.uppercasingEscapes(link.path + (link.query.map { "?" + $0 } ?? "")
                                               + (place == nil ? "" : link.fragment.map { "#" + $0 } ?? ""))
            let want = Self.uppercasingEscapes(p.link.path + (p.link.query.map { "?" + $0 } ?? "") + (place ?? ""))
            // In the path, the prefix must end at a boundary: .../billing
            // matches /billing, /billing/x, /billing?x and /billing#x, not
            // /billingx. A prefix that reaches into the query or past the
            // "#", or ends in "/", is a plain prefix.
            guard rest.hasPrefix(want) else { return false }
            if rest.count == want.count || want.hasSuffix("/") || p.link.query != nil || place != nil { return true }
            let next = rest[rest.index(rest.startIndex, offsetBy: want.count)]
            return next == "/" || next == "?" || next == "#"
        }
    }

    /// Decodes each valid "%XX" escape on its own and leaves the rest as it
    /// is, so one stray "%" (as in "?d=100%") doesn't stop the others from
    /// decoding. Bytes that aren't UTF-8 become U+FFFD.
    static func decodingEscapes(_ s: String) -> String {
        func hex(_ b: UInt8) -> UInt8? {
            switch b {
            case UInt8(ascii: "0")...UInt8(ascii: "9"): return b - UInt8(ascii: "0")
            case UInt8(ascii: "a")...UInt8(ascii: "f"): return b - UInt8(ascii: "a") + 10
            case UInt8(ascii: "A")...UInt8(ascii: "F"): return b - UInt8(ascii: "A") + 10
            default: return nil
            }
        }
        let bytes = Array(s.utf8)
        var out: [UInt8] = []
        out.reserveCapacity(bytes.count)
        var i = 0
        while i < bytes.count {
            if bytes[i] == UInt8(ascii: "%"), i + 2 < bytes.count, let h = hex(bytes[i + 1]), let l = hex(bytes[i + 2]) {
                out.append(h << 4 | l); i += 3
            } else {
                out.append(bytes[i]); i += 1
            }
        }
        return String(decoding: out, as: UTF8.self)
    }

    /// "acme.com", "*.acme.com", "https://acme.com/x" -> "acme.com".
    static func domain(from pattern: String) -> String? { domainLink(from: pattern)?.host }

    private static func domainLink(from pattern: String) -> Link? {
        var p = pattern.trimmingCharacters(in: .whitespaces)
        if p.hasPrefix("*.") { p.removeFirst(2) } else if p.hasPrefix(".") { p.removeFirst() }
        guard !p.isEmpty else { return nil }
        if !p.contains("://") { p = "https://" + p }
        guard case .web(let link) = LinkParser.parse(p), !link.host.hasPrefix("[") else { return nil }
        return link
    }

    /// The parsed prefix. `scheme` is nil when the pattern did not name one,
    /// so "app.acme.com/swap" matches both http and https.
    static func prefixLink(from pattern: String) -> (scheme: String?, link: Link)? {
        let p = pattern.trimmingCharacters(in: .whitespaces)
        guard !p.isEmpty else { return nil }
        let lower = p.lowercased()
        let named = lower.hasPrefix("http://") || lower.hasPrefix("https://")
        guard case .web(let link) = LinkParser.parse(named ? p : "https://" + p) else { return nil }
        return (named ? link.scheme : nil, link)
    }
}
