import Foundation

/// The sidebar's shortcuts that are none until a person picks one: add the
/// tab you are on to the Favorites (#30), and step back and forward through
/// recently used tabs (#46). Like the Favorites' own shortcuts each takes
/// Command or Control with a key and is registered only while a browser
/// window with a sidebar is in front, so taking one of the browser's Command
/// shortcuts (⌘D) is a choice a person makes. Stored per Mac.
public struct PickedShortcut: Hashable, Sendable {
    /// The UserDefaults key, also the name `betterlink sidebar settings` uses.
    public let name: String
    /// What it does, for a clash message.
    public let does: String

    public static let saveTab = PickedShortcut(name: "saveTabShortcut", does: "Add Tab to Favorites")
    public static let recentBack = PickedShortcut(name: "recentBackShortcut", does: "Previous Tab")
    public static let recentForward = PickedShortcut(name: "recentForwardShortcut", does: "Next Tab")
    public static let all: [PickedShortcut] = [.saveTab, .recentBack, .recentForward]

    var defaultsKey: String { "sidebar.\(name)" }

    /// The one picked, or nil for none (also for one stored that can no
    /// longer be used).
    public func load(_ defaults: UserDefaults) -> Shortcut? {
        defaults.data(forKey: defaultsKey)
            .flatMap { try? JSONDecoder().decode(Shortcut.self, from: $0) }
            .flatMap { $0.canVisitFavorite ? $0 : nil }
    }

    public func save(_ shortcut: Shortcut?, _ defaults: UserDefaults) {
        if let shortcut, let d = try? JSONEncoder().encode(shortcut) {
            defaults.set(d, forKey: defaultsKey)
        } else {
            defaults.removeObject(forKey: defaultsKey)
        }
    }

    /// What a person or an agent types: "none" or "off" for none (`.some(nil)`),
    /// else a shortcut like "cmd+d" or "⌃⌥S". Nil when it can't be one.
    public static func parse(_ text: String) -> Shortcut?? {
        let t = text.trimmingCharacters(in: .whitespaces)
        if ["none", "off"].contains(t.lowercased()) { return .some(nil) }
        guard let s = Shortcut.parseAny(t), s.canVisitFavorite else { return nil }
        return .some(s)
    }

    /// Why `shortcut` can't be this one beside the sidebar's other shortcuts,
    /// or nil. `picked`: what the other picked shortcuts are now.
    public func problem(_ shortcut: Shortcut?, toggle: Shortcut, find: Shortcut, favorites: FavoriteShortcuts,
                        picked: [PickedShortcut: Shortcut]) -> String? {
        guard let shortcut else { return nil }
        if shortcut == toggle { return "\(shortcut.display) is the Show and hide the sidebar shortcut already." }
        if shortcut == find { return "\(shortcut.display) is the Find a Tab shortcut already." }
        if let n = favorites.slots.firstIndex(of: shortcut) { return "\(shortcut.display) visits Favorite \(n + 1) already." }
        if let other = Self.all.first(where: { $0 != self && picked[$0] == shortcut }) {
            return "\(shortcut.display) is the \(other.does) shortcut already."
        }
        return nil
    }

    /// Every picked shortcut as stored.
    public static func loadAll(_ defaults: UserDefaults) -> [PickedShortcut: Shortcut] {
        all.reduce(into: [:]) { $0[$1] = $1.load(defaults) }
    }
}
