import Foundation

/// The keys that do what a Command Bar row does, shown in the row as a menu
/// shows an item's shortcut (Nick, 2026-12-16: "If there's a shortcut assigned
/// to one of the actions or anything else, it should show in the list of
/// results. If there's no keyboard shortcut assigned, then don't show
/// anything."). Read from the sidebar's shortcut settings each time the bar
/// opens and whenever they change while it is open, so a row never shows keys
/// that no longer do its thing.
extension CommandBar {
    /// The sidebar's shortcuts that work, as the bar matches them to its rows.
    public struct Keys: Equatable, Sendable {
        /// Show and hide the sidebar.
        public var toggle: Shortcut?
        /// Open the Command Bar.
        public var find: Shortcut?
        /// Copy Clean Link, Add Tab to Favorites and the other picked ones.
        public var picked: [PickedShortcut: Shortcut]
        /// The Nth Favorite's, nil for none.
        public var favorites: [Shortcut?]

        public init(toggle: Shortcut? = nil, find: Shortcut? = nil, picked: [PickedShortcut: Shortcut] = [:], favorites: [Shortcut?] = []) {
            self.toggle = toggle; self.find = find; self.picked = picked; self.favorites = favorites
        }

        public static let none = Keys()

        /// The ones that do something, from the settings as saved. None while
        /// the sidebar is off: no sidebar shortcut is registered then. A
        /// picked shortcut another sidebar shortcut has is never registered
        /// (`PickedShortcut.problem`), and a Favorite's whose keys show and
        /// hide the sidebar or open the bar leaves them to those, as
        /// `SidebarController` registers them. Favorites' shortcuts are Pro.
        public static func working(enabled: Bool, toggle: Shortcut, find: Shortcut, favorites: FavoriteShortcuts,
                                   picked: [PickedShortcut: Shortcut], pro: Bool) -> Keys {
            guard enabled else { return .none }
            let kept = picked.filter { p, s in p.problem(s, toggle: toggle, find: find, favorites: favorites, picked: picked) == nil }
            let favs: [Shortcut?] = pro ? favorites.slots.map { $0 == toggle || $0 == find ? nil : $0 } : []
            return Keys(toggle: toggle, find: find == toggle ? nil : find, picked: kept, favorites: favs)
        }
    }

    /// The actions a picked shortcut does.
    static let pickedActions: [String: PickedShortcut] = [
        "tab.copyCleanLink": .copyCleanLink, "tab.favorite": .saveTab,
        "sidebar.undo": .undo, "sidebar.redo": .redo,
        "tab.recentBack": .recentBack, "tab.recentForward": .recentForward,
        "tab.above": .tabAbove, "tab.below": .tabBelow,
    ]

    /// The keys that do what `e` does, or nil when none do. `favorites`: the
    /// position of each Favorite among its Sidebar Profile's, by entry id
    /// ("saved:<id>"); a saved link that isn't a Favorite has no keys.
    public static func shortcut(for e: Entry, _ keys: Keys, favorites: [String: Int] = [:]) -> Shortcut? {
        switch e.kind {
        case .action:
            if let p = pickedActions[e.id] { return keys.picked[p] }
            switch e.id {
            case "sidebar.show", "sidebar.hide": return keys.toggle
            // "Change the Command Bar Shortcut" says what it is now.
            case "bar.shortcut": return keys.find
            default: return nil
            }
        case .saved:
            guard let n = favorites[e.id], keys.favorites.indices.contains(n) else { return nil }
            return keys.favorites[n]
        default:
            return nil
        }
    }

    /// Each Favorite's position in `profile`, by the id its row has.
    public static func favoritePositions(_ profile: SidebarProfile) -> [String: Int] {
        Dictionary(profile.favorites.enumerated().map { ("saved:" + $0.element.id.uuidString, $0.offset) }, uniquingKeysWith: { a, _ in a })
    }
}

extension Shortcut {
    /// The keys one by one, as key caps show them: each modifier, then the
    /// key ("⌃", "⌥", "Space").
    public var caps: [String] {
        var out: [String] = []
        if modifiers & Self.control != 0 { out.append("⌃") }
        if modifiers & Self.option != 0 { out.append("⌥") }
        if modifiers & Self.shift != 0 { out.append("⇧") }
        if modifiers & Self.command != 0 { out.append("⌘") }
        return out + [key]
    }
}
