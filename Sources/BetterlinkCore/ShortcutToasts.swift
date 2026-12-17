import Foundation

/// The small note a sidebar shows when one of its shortcuts worked: what
/// happened, and the keys pressed (Nick, 2026-12-16: "a small toast in the
/// top middle (or bottom middle) of the sidebar indicating which shortcut
/// was successfully triggered. On by default, can be turned off per-shortcut
/// or globally"). Show or hide the sidebar and the Command Bar have none:
/// what they do is on screen already. Stored per Mac, like the shortcuts.
public struct ShortcutToasts: Equatable, Sendable {
    public enum Position: String, CaseIterable, Sendable {
        case top, bottom
        public var label: String { self == .top ? "Top of the sidebar" : "Bottom of the sidebar" }
    }

    /// One kind of shortcut that can show a note.
    public struct Kind: Hashable, Sendable {
        /// The name `betterlink sidebar settings set --shortcutToastsOff` reads.
        public let name: String
        /// As the Sidebar page lists it.
        public let label: String
    }

    /// Any Favorite's shortcut, one switch for all nine.
    public static let favorites = Kind(name: "favoriteShortcuts", label: "Go to a Favorite")
    /// Each picked shortcut, by its own name, labelled as its row on the
    /// Sidebar page is.
    public static func kind(_ p: PickedShortcut) -> Kind {
        let labels: [PickedShortcut: String] = [
            .saveTab: "Add tab to Favorites", .recentBack: "Previous tab", .recentForward: "Next tab",
            .tabAbove: "Tab above", .tabBelow: "Tab below", .undo: "Undo", .redo: "Redo", .copyCleanLink: "Copy clean link",
        ]
        return Kind(name: p.name, label: labels[p] ?? p.does)
    }
    /// Every kind, in the Sidebar page's order.
    public static let kinds: [Kind] = [favorites] + PickedShortcut.all.map(kind)

    /// Shown at all; off hides every one.
    public var on: Bool
    public var position: Position
    /// The kinds turned off one by one (`Kind.name`).
    public var off: Set<String>

    public init(on: Bool = true, position: Position = .top, off: Set<String> = []) {
        self.on = on; self.position = position; self.off = off
    }

    /// Whether a shortcut of `kind` shows its note.
    public func shows(_ kind: Kind) -> Bool { on && !off.contains(kind.name) }

    /// Turns one kind on or off.
    public mutating func set(_ kind: Kind, shown: Bool) {
        if shown { off.remove(kind.name) } else { off.insert(kind.name) }
    }

    /// How long a note stays before it fades, in seconds.
    public static let duration: TimeInterval = 1.6

    static let onKey = "sidebar.shortcutToasts", positionKey = "sidebar.shortcutToastsPosition", offKey = "sidebar.shortcutToastsOff"

    /// As saved; on, at the top, for every kind until changed.
    public static func load(_ d: UserDefaults) -> ShortcutToasts {
        let names = Set(kinds.map(\.name))
        return ShortcutToasts(on: d.object(forKey: onKey) as? Bool ?? true,
                              position: d.string(forKey: positionKey).flatMap(Position.init(rawValue:)) ?? .top,
                              off: Set((d.array(forKey: offKey) as? [String] ?? []).filter(names.contains)))
    }

    public func save(_ d: UserDefaults) {
        d.set(on, forKey: Self.onKey)
        d.set(position.rawValue, forKey: Self.positionKey)
        d.set(off.sorted(), forKey: Self.offKey)
    }

    /// What a person or an agent writes for the kinds turned off: "none", or
    /// comma-separated names ("copyCleanLinkShortcut,favoriteShortcuts").
    /// Nil when a name isn't a kind.
    public static func parseOff(_ text: String) -> Set<String>? {
        let t = text.trimmingCharacters(in: .whitespaces)
        if t.lowercased() == "none" || t.isEmpty { return [] }
        let names = Set(kinds.map(\.name))
        let parts = t.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        guard parts.allSatisfy(names.contains) else { return nil }
        return Set(parts)
    }
}

/// One note: what the shortcut did, what it did it to, and its keys.
public struct ShortcutToast: Equatable, Sendable {
    /// What happened: "Clean link copied", "Added to Favorites".
    public var title: String
    /// What it happened to, when there is one: the tab's or Favorite's name.
    public var detail: String?
    /// The keys pressed, as the menus write them ("⌘C").
    public var keys: String

    public init(title: String, detail: String? = nil, keys: String) {
        self.title = title
        self.detail = detail.flatMap { $0.isEmpty ? nil : $0 }
        self.keys = keys
    }

    /// For VoiceOver: "Clean link copied, ⌘C"; without keys (a Command Bar
    /// pick of an action with no shortcut), what happened alone.
    public var spoken: String {
        let said = [title, detail].compactMap { $0 }.joined(separator: ": ")
        return keys.isEmpty ? said : said + ", " + keys
    }
}
