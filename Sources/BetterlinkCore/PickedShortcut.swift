import Foundation

/// The sidebar's shortcuts of one key each that a person can pick: add the
/// tab you are on to the Favorites (#30), step back and forward through
/// recently used tabs (#46) or, with tab previews on, through the tab
/// switcher (`TabSwitcher`), go to the tab above or below in the order
/// the sidebar shows them, and copy the tab's clean link. Like the Favorites' own shortcuts each takes
/// Command, Control or Option with a key and is registered only while a browser
/// window with a sidebar is in front. Most are none until picked, so taking
/// one of the browser's Command shortcuts (⌘D, ⌘↑, even ⌘C) is a choice a
/// person makes (`Shortcut.takeover` notes it): Tab Above and Tab Below started as ⌘↑ and ⌘↓ and took those keys
/// from every page (Nick, 2026-12-11: "intrusive"), so they are none until
/// picked too, also for a Mac that never changed them. Undo and Redo start
/// as ⌃⌥Z and ⌃⌥⇧Z, keys browsers leave free.
/// Stored per Mac.
public struct PickedShortcut: Hashable, Sendable {
    /// The UserDefaults key, also the name `betterlink sidebar settings` uses.
    public let name: String
    /// What it does, for a clash message.
    public let does: String
    /// What it is until a person picks another or none; nil: none.
    public let standard: Shortcut?

    init(name: String, does: String, standard: Shortcut? = nil) {
        self.name = name; self.does = does; self.standard = standard
    }

    public static let saveTab = PickedShortcut(name: "saveTabShortcut", does: "Add Tab to Favorites")
    public static let recentBack = PickedShortcut(name: "recentBackShortcut", does: "Previous Tab")
    public static let recentForward = PickedShortcut(name: "recentForwardShortcut", does: "Next Tab")
    /// The open tab above the one you are on, as the sidebar lists them.
    public static let tabAbove = PickedShortcut(name: "tabAboveShortcut", does: "Tab Above")
    /// The open tab below the one you are on, as the sidebar lists them.
    public static let tabBelow = PickedShortcut(name: "tabBelowShortcut", does: "Tab Below")
    /// Undo for the sidebar's last step (`SidebarHistory`) with the browser
    /// in front (⌃⌥Z): ⌘Z there is the browser's, so it is ⌘Z only while the
    /// sidebar itself has the keyboard.
    public static let undo = PickedShortcut(name: "undoShortcut", does: "Undo in the Sidebar",
                                            standard: Shortcut(keyCode: 6, modifiers: Shortcut.control | Shortcut.option, key: "Z"))
    /// Redo of the step Undo took back (⌃⌥⇧Z).
    public static let redo = PickedShortcut(name: "redoShortcut", does: "Redo in the Sidebar",
                                            standard: Shortcut(keyCode: 6, modifiers: Shortcut.control | Shortcut.option | Shortcut.shift, key: "Z"))
    /// The tab you are on's address without its tracking parameters
    /// (`CleanLink`), on the clipboard.
    public static let copyCleanLink = PickedShortcut(name: "copyCleanLinkShortcut", does: "Copy Clean Link")
    /// New ones go at the end: the order numbers their hot keys.
    public static let all: [PickedShortcut] = [.saveTab, .recentBack, .recentForward, .tabAbove, .tabBelow, .undo, .redo, .copyCleanLink]

    public static func == (a: PickedShortcut, b: PickedShortcut) -> Bool { a.name == b.name }
    public func hash(into h: inout Hasher) { h.combine(name) }

    var defaultsKey: String { "sidebar.\(name)" }
    /// Stored for one with a `standard` that a person set to none.
    static let noneMark = "none"

    /// The one picked, `standard` when none was ever picked, or nil for none
    /// (also for one stored that can no longer be used).
    public func load(_ defaults: UserDefaults) -> Shortcut? {
        guard let stored = defaults.object(forKey: defaultsKey) else { return standard }
        return (stored as? Data)
            .flatMap { try? JSONDecoder().decode(Shortcut.self, from: $0) }
            .flatMap { $0.isValid ? $0 : nil }
    }

    /// Saves `shortcut`; nil saves none, kept as none also where there is a
    /// `standard`.
    public func save(_ shortcut: Shortcut?, _ defaults: UserDefaults) {
        if let shortcut, let d = try? JSONEncoder().encode(shortcut) {
            defaults.set(d, forKey: defaultsKey)
        } else if standard != nil {
            defaults.set(Self.noneMark, forKey: defaultsKey)
        } else {
            defaults.removeObject(forKey: defaultsKey)
        }
    }

    /// What a person or an agent types: "none" or "off" for none (`.some(nil)`),
    /// else a shortcut like "cmd+d", "cmd+up" or "⌃⌥S". Nil when it can't be one.
    public static func parse(_ text: String) -> Shortcut?? {
        let t = text.trimmingCharacters(in: .whitespaces)
        if ["none", "off"].contains(t.lowercased()) { return .some(nil) }
        guard let s = Shortcut.parseAny(t), s.isValid else { return nil }
        return .some(s)
    }

    /// Why `shortcut` can't be this one beside the sidebar's other shortcuts,
    /// or nil. `picked`: what the other picked shortcuts are now.
    public func problem(_ shortcut: Shortcut?, toggle: Shortcut, find: Shortcut, favorites: FavoriteShortcuts,
                        picked: [PickedShortcut: Shortcut]) -> String? {
        guard let shortcut else { return nil }
        if shortcut == toggle { return "\(shortcut.display) is the Show and hide the sidebar shortcut already." }
        if shortcut == find { return "\(shortcut.display) is the Command Bar shortcut already." }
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
