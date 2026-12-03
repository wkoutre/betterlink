import Foundation

/// One row of the sidebar, for the keyboard.
public enum SidebarRowID: Hashable, Sendable {
    case favorite(UUID)
    case folder(UUID)
    case link(UUID)
    case tab(Int)
}

/// The order the arrow keys move through the sidebar's rows. Pure, so it is
/// unit tested; the view draws the cursor and runs the actions.
public enum SidebarRows {
    /// The rows on screen, top to bottom: the Favorites, the saved items, then
    /// the window's own tabs. `active`: the saved links whose tab is the
    /// window's active tab, the only rows a closed folder still shows.
    public static func visible(_ p: SidebarProfile, active: Set<UUID>, tabs: [Int]) -> [SidebarRowID] {
        func walk(_ items: [SidebarItem]) -> [SidebarRowID] {
            items.flatMap { item -> [SidebarRowID] in
                switch item {
                case .link(let l): return [.link(l.id)]
                case .folder(let f):
                    let inside = f.expanded ? walk(f.items) : peek(f, active: active).map { .link($0.id) }
                    return [.folder(f.id)] + inside
                }
            }
        }
        return p.favorites.map { .favorite($0.id) } + walk(p.items) + tabs.map { .tab($0) }
    }

    /// What a closed folder still shows, as Dia does: the link, at any depth
    /// inside it, whose tab is the one you are on. Its other open links fold
    /// away with it; a folder without the active tab folds away entirely.
    public static func peek(_ f: SidebarFolder, active: Set<UUID>) -> [SavedLink] {
        f.expanded ? [] : SidebarProfile.links(in: f.items).filter { active.contains($0.id) }
    }

    /// One entry of a folder's contents laid out flat: the item, and how deep
    /// inside the folder it is (0: directly in it).
    public struct Flat: Identifiable, Equatable, Sendable {
        public let item: SidebarItem
        public let depth: Int
        public var id: UUID { item.id }
    }

    /// Everything inside `f`, at every depth, in order, each folder before
    /// what is in it, open or closed: what an icons-only sidebar's folder
    /// shows in its popover (#51).
    public static func flattened(_ f: SidebarFolder) -> [Flat] {
        func walk(_ items: [SidebarItem], _ depth: Int) -> [Flat] {
            items.flatMap { item -> [Flat] in
                if case .folder(let inner) = item { return [Flat(item: item, depth: depth)] + walk(inner.items, depth + 1) }
                return [Flat(item: item, depth: depth)]
            }
        }
        return walk(f.items, 0)
    }

    /// The row `step` rows away, stopping at the ends. With no cursor yet:
    /// the first row going down, the last going up.
    public static func move(_ cursor: SidebarRowID?, by step: Int, in rows: [SidebarRowID]) -> SidebarRowID? {
        guard !rows.isEmpty else { return nil }
        guard let cursor, let i = rows.firstIndex(of: cursor) else { return step > 0 ? rows.first : rows.last }
        return rows[min(max(i + step, 0), rows.count - 1)]
    }

    /// The cursor after the rows changed: the same row while it is there, else
    /// the row now in its place (the next one, after a delete).
    public static func keep(_ cursor: SidebarRowID?, from old: [SidebarRowID], to new: [SidebarRowID]) -> SidebarRowID? {
        guard let cursor else { return nil }
        if new.contains(cursor) { return cursor }
        guard let i = old.firstIndex(of: cursor), !new.isEmpty else { return nil }
        return new[min(i, new.count - 1)]
    }
}
