import Foundation

/// One row of the sidebar, for the keyboard.
public enum SidebarRowID: Hashable, Sendable {
    case favorite(UUID)
    case folder(UUID)
    case link(UUID)
    case tab(Int)
    /// A browser tab group's header (Chrome's tab groups), by the browser's group id.
    case group(Int)
}

/// The order the arrow keys move through the sidebar's rows. Pure, so it is
/// unit tested; the view draws the cursor and runs the actions.
public enum SidebarRows {
    /// The rows on screen, top to bottom: the Favorites, the saved items, then
    /// the window's own tabs. `active`: the saved links whose tab is the
    /// window's active tab, the only rows a closed folder still shows.
    public static func visible(_ p: SidebarProfile, active: Set<UUID>, tabs: [Int]) -> [SidebarRowID] {
        visible(p, active: active, tabRows: tabs.map { .tab($0) })
    }

    /// The same, with the window's own rows given as they show: tabs, and
    /// the headers of their tab groups (a collapsed group's tabs left out).
    public static func visible(_ p: SidebarProfile, active: Set<UUID>, tabRows: [SidebarRowID]) -> [SidebarRowID] {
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
        return p.favorites.map { .favorite($0.id) } + walk(p.items) + tabRows
    }

    /// What a closed folder still shows, as Dia does: the link, at any depth
    /// inside it, whose tab is the one you are on. Its other open links fold
    /// away with it; a folder without the active tab folds away entirely.
    public static func peek(_ f: SidebarFolder, active: Set<UUID>) -> [SavedLink] {
        f.expanded ? [] : SidebarProfile.links(in: f.items).filter { active.contains($0.id) }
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

extension SidebarRows {
    /// The open tabs of `rows` in the order the sidebar shows them: a
    /// Favorite or saved link stands for its tab when it has one in this
    /// window (`links`), a tab's row for itself; folders, group headers and
    /// closed links have none. Each tab once, at its first row.
    public static func openTabs(in rows: [SidebarRowID], links: LinkResolution) -> [Int] {
        var seen = Set<Int>()
        return rows.compactMap { row -> Int? in
            switch row {
            case .tab(let id): return id
            case .favorite(let id), .link(let id): return links.tab(for: id)
            case .folder, .group: return nil
            }
        }.filter { seen.insert($0).inserted }
    }

    /// Tab Above and Tab Below (⌘↑ and ⌘↓): the open tab `step` places from
    /// `from` in `tabs` (`openTabs`), wrapping around at the ends as the
    /// browser's own next and previous tab do. With `from` not among them
    /// (in a collapsed group, say): the first going down, the last going up.
    /// Nil when there is no other tab to go to.
    public static func stepTab(from: Int?, by step: Int, in tabs: [Int]) -> Int? {
        guard !tabs.isEmpty, step != 0 else { return nil }
        guard let from, let i = tabs.firstIndex(of: from) else { return step > 0 ? tabs.first : tabs.last }
        let n = tabs.count
        let to = tabs[((i + step) % n + n) % n]
        return to == from ? nil : to
    }
}
