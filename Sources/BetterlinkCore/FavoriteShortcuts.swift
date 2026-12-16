import Foundation

extension Shortcut {
    /// Usable to visit a Favorite: a key with Command or Control. These are
    /// registered only while a browser window with a sidebar is in front, and
    /// only for Favorites that exist (`FavoriteShortcuts.registered`), so
    /// taking one of the browser's own Command shortcuts is the point (⌘1
    /// goes to the first Favorite instead of the first tab). A few are never
    /// taken: those every Mac app needs (quit, close, copy, paste, undo) and
    /// the browser's Control shortcuts `isBrowserShortcut` lists.
    public var canVisitFavorite: Bool {
        guard !key.isEmpty, modifiers & (Self.command | Self.control) != 0, !isBrowserShortcut else { return false }
        // Q W H M C V X A Z , with Command alone, or with Shift (⇧⌘Z redo).
        let essential: Set<UInt32> = [12, 13, 4, 46, 8, 9, 7, 0, 6, 43]
        return !(essential.contains(keyCode) && modifiers & ~Self.shift == Self.command)
    }
}

/// The shortcuts that visit the sidebar's Favorites: one for each of the
/// first nine, ⌘1 to ⌘9 unless changed, or none for a Favorite. Pressed while
/// a browser window with a sidebar is in front, the Nth one opens that
/// window's Nth Favorite, or switches to its tab. Stored per Mac, like the
/// other sidebar shortcuts.
public struct FavoriteShortcuts: Codable, Equatable, Sendable {
    public static let count = 9
    /// The key codes of 1 to 9 (kVK_ANSI_1 … kVK_ANSI_9).
    static let digitCodes: [UInt32] = [18, 19, 20, 21, 23, 22, 26, 28, 25]

    /// One for each of the first nine Favorites, nil for none.
    public private(set) var slots: [Shortcut?]

    public init(slots: [Shortcut?]) {
        var kept: [Shortcut?] = []
        for s in slots.prefix(Self.count) {
            // One no Favorite can use, or one an earlier Favorite has, is none.
            kept.append(s.flatMap { $0.canVisitFavorite && !kept.contains($0) ? $0 : nil })
        }
        self.slots = kept + Array(repeating: nil, count: Self.count - kept.count)
    }

    /// The digits 1 to 9 with `modifiers`, or none at all for 0.
    public init(modifiers: UInt32) {
        self.init(slots: Self.digitCodes.enumerated().map { i, code in
            modifiers == 0 ? nil : Shortcut(keyCode: code, modifiers: modifiers, key: String(i + 1))
        })
    }

    /// ⌘1 to ⌘9.
    public static let standard = FavoriteShortcuts(modifiers: Shortcut.command)
    public static let off = FavoriteShortcuts(modifiers: 0)

    /// The choices the Sidebar page offers, each the digits with these keys.
    public static let presets: [UInt32] = [
        Shortcut.command, Shortcut.control, Shortcut.option | Shortcut.command, Shortcut.control | Shortcut.option,
    ]

    public var isOff: Bool { slots.allSatisfy { $0 == nil } }

    /// The keys held with the digits 1 to 9 when every Favorite has its digit
    /// (a preset), else nil.
    public var digitModifiers: UInt32? {
        guard let first = slots.first, let m = first?.modifiers, self == FavoriteShortcuts(modifiers: m) else { return nil }
        return m
    }

    public subscript(_ index: Int) -> Shortcut? { slots.indices.contains(index) ? slots[index] : nil }

    /// Sets the shortcut of the Favorite at `index` (0 based); nil clears it.
    /// One no Favorite can use is refused (false), and so is one another
    /// Favorite has already: it would be registered twice.
    @discardableResult
    public mutating func set(_ index: Int, _ shortcut: Shortcut?) -> Bool {
        guard slots.indices.contains(index) else { return false }
        if let shortcut {
            guard shortcut.canVisitFavorite else { return false }
            if slots.enumerated().contains(where: { $0.offset != index && $0.element == shortcut }) { return false }
        }
        slots[index] = shortcut
        return true
    }

    /// Which Favorites get their shortcut now: those that exist in the
    /// Sidebar Profile of the window in front (`favorites` of them), and none
    /// with no such window. A shortcut with no Favorite stays the browser's
    /// (⌘5 with three Favorites still goes to the fifth tab).
    public func registered(favorites: Int?) -> [Int] {
        guard let favorites else { return [] }
        return slots.indices.filter { $0 < favorites && slots[$0] != nil }
    }

    /// Why these can't be used beside the sidebar's other shortcuts, or nil.
    public func problem(toggle: Shortcut, find: Shortcut) -> String? {
        let set = slots.compactMap { $0 }
        if Set(set.map(\.display)).count != set.count { return "Two Favorites can't have the same shortcut." }
        for (other, name) in [(toggle, "Show and hide the sidebar"), (find, "Command Bar")] where set.contains(other) {
            return "\(other.display) is the \(name) shortcut already."
        }
        return nil
    }

    /// As shown and read by the command: each shortcut's glyphs, or "none".
    public var displays: [String] { slots.map { $0?.display ?? "none" } }

    /// Reads what a person or an agent writes: "off"; the keys to hold with
    /// the digits ("cmd", "ctrl+opt", "⌥⌘"); or nine comma-separated
    /// shortcuts, each "none" or like "cmd+1" (fewer leave the rest none).
    /// Nil for anything else, a shortcut no Favorite can use, or one used twice.
    public static func parse(_ text: String) -> FavoriteShortcuts? {
        let t = text.trimmingCharacters(in: .whitespaces)
        if ["off", "none"].contains(t.lowercased()) { return .off }
        if let m = modifiers(t) {
            let s = FavoriteShortcuts(modifiers: m)
            return s.isOff ? nil : s
        }
        let parts = t.split(separator: ",", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
        guard parts.count <= count else { return nil }
        var out = FavoriteShortcuts.off
        for (i, part) in parts.enumerated() where part.lowercased() != "none" {
            guard let s = Shortcut.parseAny(part), out.set(i, s) else { return nil }
        }
        return out
    }

    /// Modifiers alone, as words joined by + or as glyphs; nil when `text`
    /// names a key too.
    static func modifiers(_ text: String) -> UInt32? {
        var mods: UInt32 = 0
        if text.contains("+") || Shortcut.modifierNames[text.lowercased()] != nil {
            for part in text.split(separator: "+").map({ $0.trimmingCharacters(in: .whitespaces).lowercased() }) {
                guard let m = Shortcut.modifierNames[part] else { return nil }
                mods |= m
            }
        } else {
            guard !text.isEmpty else { return nil }
            for c in text {
                guard let m = Shortcut.modifierGlyphs[c] else { return nil }
                mods |= m
            }
        }
        return mods
    }

    public static let defaultsKey = "sidebar.favoriteShortcuts"

    public static func load(_ defaults: UserDefaults) -> FavoriteShortcuts {
        defaults.data(forKey: defaultsKey).flatMap { try? JSONDecoder().decode(FavoriteShortcuts.self, from: $0) } ?? .standard
    }

    public func save(_ defaults: UserDefaults) {
        if let d = try? JSONEncoder().encode(self) { defaults.set(d, forKey: Self.defaultsKey) }
    }

    // Decoding goes through `init(slots:)`, so a stored shortcut no Favorite
    // can use any more is dropped and the list is always nine long.
    private enum CodingKeys: String, CodingKey { case slots }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(slots: try c.decode([Shortcut?].self, forKey: .slots))
    }
}
