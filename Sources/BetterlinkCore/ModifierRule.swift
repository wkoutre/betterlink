import Foundation

/// The modifier keys held down when a link was clicked. Caps Lock and fn are
/// never part of it, so they can't stop a rule from matching.
///
/// Stored and shown to agents as names ("control", "option", "shift",
/// "command"), and to people as symbols in Apple's order: ⌃⌥⇧⌘.
public struct ModifierKeys: OptionSet, Hashable, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }

    public static let control = ModifierKeys(rawValue: 1 << 0)
    public static let option = ModifierKeys(rawValue: 1 << 1)
    public static let shift = ModifierKeys(rawValue: 1 << 2)
    public static let command = ModifierKeys(rawValue: 1 << 3)

    /// Every key, in the order macOS menus show them.
    public static let ordered: [(key: ModifierKeys, name: String, symbol: String, label: String)] = [
        (.control, "control", "⌃", "Control"),
        (.option, "option", "⌥", "Option"),
        (.shift, "shift", "⇧", "Shift"),
        (.command, "command", "⌘", "Command"),
    ]

    /// "⌃⌘", or "" when no key is held.
    public var symbols: String { Self.ordered.filter { contains($0.key) }.map(\.symbol).joined() }

    /// ["control", "command"].
    public var names: [String] { Self.ordered.filter { contains($0.key) }.map(\.name) }

    /// "Control-Command", for VoiceOver and sentences.
    public var spoken: String { Self.ordered.filter { contains($0.key) }.map(\.label).joined(separator: "-") }

    /// Keys from their names; also accepts "ctrl", "alt", "opt" and "cmd".
    /// Nil when any name is unknown, so a typo is refused instead of
    /// quietly making a different combination.
    public init?(names: [String]) {
        var keys: ModifierKeys = []
        for raw in names {
            switch raw.trimmingCharacters(in: .whitespaces).lowercased() {
            case "control", "ctrl", "⌃": keys.insert(.control)
            case "option", "opt", "alt", "⌥": keys.insert(.option)
            case "shift", "⇧": keys.insert(.shift)
            case "command", "cmd", "⌘": keys.insert(.command)
            default: return nil
            }
        }
        self = keys
    }
}

extension ModifierKeys {
    /// Keys as commands take them: "control,command", "ctrl+cmd", "⌃⌘", or a
    /// list of those. Nil when any name is unknown.
    public init?(parsing value: Any) {
        let parts: [String]
        switch value {
        case let list as [String]: parts = list
        case let s as String: parts = [s]
        default: return nil
        }
        // Names split on , + - and spaces; symbols may also run together ("⌃⌘").
        let symbols: Set<Character> = ["⌃", "⌥", "⇧", "⌘"]
        self.init(names: parts.flatMap { $0.split(whereSeparator: { ",+- ".contains($0) }) }.flatMap { part -> [String] in
            part.allSatisfy { symbols.contains($0) } ? part.map { String($0) } : [String(part)]
        })
    }
}

extension ModifierKeys: Codable {
    public init(from decoder: Decoder) throws {
        let names = try decoder.singleValueContainer().decode([String].self)
        guard let keys = ModifierKeys(names: names) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath,
                                                    debugDescription: "Unknown modifier key in \(names)."))
        }
        self = keys
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(names)
    }
}

/// "Holding ⌃⌘ opens links in <profile>": one row of the Modifier Keys
/// editor. Checked before config.ts and the Link Rules, because holding the
/// keys is a choice made for this one click.
public struct ModifierRule: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var keys: ModifierKeys
    /// Bundle id of the browser.
    public var browser: String
    /// The profile within that browser (`BrowserProfile.directory`).
    public var profile: String
    public var target: ProfileRef { ProfileRef(browser: browser, directory: profile) }

    public init(id: UUID = UUID(), keys: ModifierKeys, browser: String = Browser.brave.bundleId, profile: String) {
        self.id = id; self.keys = keys; self.browser = browser; self.profile = profile
    }

    /// Why the rule can never match, or nil when it is usable.
    public var problem: String? {
        keys.isEmpty ? "Choose at least one key." : nil
    }

    /// What Add Keys offers, in order: each could open a link in every app,
    /// so none has Control (`note`), and the first is the one betterlink's
    /// words teach. Two keys at least, since one alone is held for other
    /// reasons when a link is clicked.
    public static let starters: [ModifierKeys] = [
        [.option, .command], [.shift, .command], [.option, .shift], [.option, .shift, .command],
    ]

    /// The keys a new row starts with: the first starter neither another
    /// rule nor Ask Where has, or none.
    public static func starter(used: Set<ModifierKeys>, ask: ModifierKeys) -> ModifierKeys {
        starters.first { !used.contains($0) && $0 != ask } ?? []
    }

    /// What to know about keys that are allowed but may not do anything:
    /// Control, which Ask Where refuses for the same reason. A rule that has
    /// it is kept, for it still works where an app hands the link on.
    public var note: String? {
        keys.contains(.control) ? "In most apps a Control-click opens a menu instead of the link. Keys without ⌃ work everywhere." : nil
    }

    /// Exactly these keys, no more and no fewer: ⌃⌘ doesn't match ⌃⌥⌘, so
    /// each combination can have its own profile, and a plain ⌘-click (how
    /// Terminal opens links) never matches a ⌃⌘ rule.
    public func matches(_ held: ModifierKeys) -> Bool {
        problem == nil && held == keys
    }

    /// Problems with a whole list: each rule's own, and two rules with the
    /// same keys (only the first could ever match). Indexed like the list.
    /// `applies` says whether this Mac has a rule's profile: a rule for a
    /// profile it doesn't have (synced from another Mac) is passed over when
    /// links are routed, so it never takes keys from a rule that applies, and
    /// two such rules with the same keys are each another Mac's business.
    public static func problems(in rules: [ModifierRule], applies: (ModifierRule) -> Bool = { _ in true }) -> [Int: String] {
        var out: [Int: String] = [:]
        let here = rules.map(applies)
        for (i, r) in rules.enumerated() {
            if let p = r.problem { out[i] = p; continue }
            guard here[i] else { continue }
            if let j = rules.indices.first(where: { $0 < i && here[$0] && rules[$0].keys == r.keys }) {
                out[i] = "\(r.keys.symbols) is already used by rule \(j + 1)."
            }
        }
        return out
    }

    /// Why the rule at `i`, just written, can't be: its own problem, or
    /// another rule anywhere in the list with its keys, which the message names.
    public static func problem(at i: Int, in rules: [ModifierRule], applies: (ModifierRule) -> Bool) -> String? {
        let r = rules[i]
        if let p = r.problem { return p }
        guard applies(r), let j = rules.indices.first(where: { $0 != i && rules[$0].keys == r.keys && applies(rules[$0]) }) else { return nil }
        return "\(r.keys.symbols) is already used by rule \(j + 1)."
    }
}
