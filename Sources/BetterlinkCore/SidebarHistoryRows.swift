import Foundation

// What a step of the sidebar's history holds: the rows it changed, as they
// were and became, and nothing of the rest. So a step stays small in a
// Sidebar Profile of thousands of links, and Undo puts back those rows alone,
// leaving what another Mac, sync or the app itself (a learned icon) changed
// since as it is.
extension SidebarHistory {
    /// One favorite, folder or saved link a step changed: nil before for one
    /// added, nil after for one removed.
    public struct RowChange: Codable, Equatable, Sendable {
        var id: UUID
        var before: RowState?
        var after: RowState?
        /// It went to another list, or another place in its own.
        var moved: Bool
    }

    /// A row and where it was: its list, the row above it there, and its
    /// number, for when that row is gone.
    struct RowState: Codable, Equatable, Sendable {
        /// A folder without what is in it: each of those is a row of its own.
        var item: SidebarItem
        var list: String
        var above: UUID?
        var index: Int
        /// How many rows its list had.
        var count: Int
        /// Its number among all the Sidebar Profile's rows, top to bottom.
        var order: Int
    }

    /// A Sidebar Profile's rows by list, to take apart and put together.
    struct Table {
        static let favorites = "favorites", top = "top"
        static func inside(_ folder: UUID) -> String { folder.uuidString }

        var lists: [String: [UUID]] = [Table.favorites: [], Table.top: []]
        /// Each row; a folder without what is in it.
        var items: [UUID: SidebarItem] = [:]
        /// The list each row is in.
        var list: [UUID: String] = [:]
        /// Every row, top to bottom, a folder before what is in it.
        var order: [UUID] = []

        init(_ p: SidebarProfile) {
            func add(_ rows: [SidebarItem], to key: String) {
                lists[key] = rows.map(\.id)
                for row in rows {
                    order.append(row.id)
                    list[row.id] = key
                    guard case .folder(var f) = row else { items[row.id] = row; continue }
                    let inner = f.items
                    f.items = []
                    items[row.id] = .folder(f)
                    add(inner, to: Table.inside(f.id))
                }
            }
            add(p.favorites.map { .link($0) }, to: Table.favorites)
            add(p.items, to: Table.top)
        }

        /// Where each row is, as a step keeps it.
        func states() -> [UUID: RowState] {
            var out: [UUID: RowState] = [:]
            for (n, id) in order.enumerated() {
                guard let item = items[id], let key = list[id] else { continue }
                out[id] = RowState(item: item, list: key, above: nil, index: 0, count: lists[key]?.count ?? 0, order: n)
            }
            for (_, ids) in lists {
                for (i, id) in ids.enumerated() { out[id]?.index = i; out[id]?.above = i > 0 ? ids[i - 1] : nil }
            }
            return out
        }

        mutating func take(_ id: UUID) {
            guard let key = list.removeValue(forKey: id) else { return }
            lists[key]?.removeAll { $0 == id }
        }

        mutating func insert(_ id: UUID, in key: String, below above: UUID?, index: Int) {
            var ids = lists[key] ?? []
            let at = above.map { a in ids.firstIndex(of: a).map { $0 + 1 } ?? min(index, ids.count) } ?? 0
            ids.insert(id, at: at)
            lists[key] = ids
            list[id] = key
        }

        /// Puts the rows back into `p`. Nil when some are in no list that
        /// leads to the top: two folders inside each other.
        func rebuilt(_ p: SidebarProfile) -> SidebarProfile? {
            var placed = 0
            func rows(_ key: String) -> [SidebarItem] {
                (lists[key] ?? []).compactMap { id in
                    guard let item = items[id] else { return nil }
                    placed += 1
                    guard case .folder(var f) = item else { return item }
                    f.items = rows(Table.inside(id))
                    return .folder(f)
                }
            }
            var p = p
            p.favorites = rows(Table.favorites).compactMap { if case .link(let l) = $0 { return l }; return nil }
            p.items = rows(Table.top)
            return placed == items.count ? p : nil
        }
    }

    /// The rows that differ between `b` and `a` in more than a learned icon
    /// or whether a folder is open.
    static func rowChanges(from b: SidebarProfile, to a: SidebarProfile) -> [RowChange] {
        let tb = Table(b), ta = Table(a)
        let was = tb.states(), now = ta.states()
        let moved = Set(movedIDs(tb, ta))
        let ids = tb.order + ta.order.filter { was[$0] == nil }
        return ids.compactMap { id in
            guard var x = was[id], var y = now[id] else { return RowChange(id: id, before: was[id], after: now[id], moved: false) }
            guard moved.contains(id) || bare(x.item) != bare(y.item) else { return nil }
            // The site's icon is big, and goes with the address: kept only when that changes.
            if case .link(var l) = x.item, case .link(var m) = y.item, l.url == m.url {
                l.icon = nil; m.icon = nil
                x.item = .link(l); y.item = .link(m)
            }
            return RowChange(id: id, before: x, after: y, moved: moved.contains(id))
        }
    }

    /// The rows that moved: those in another list now, and in each list the
    /// fewest rows whose moving explains the new order (those outside the
    /// longest run kept in order).
    static func movedIDs(_ was: Table, _ now: Table) -> [UUID] {
        var moved = Set(now.order.filter { was.list[$0] != now.list[$0] })
        for (key, after) in now.lists {
            let before = (was.lists[key] ?? []).filter { !moved.contains($0) && now.list[$0] != nil }
            let stayed = after.filter { !moved.contains($0) }
            guard before != stayed else { continue }
            let kept = Set(longestCommon(before, stayed))
            for id in stayed where !kept.contains(id) { moved.insert(id) }
        }
        return now.order.filter { moved.contains($0) && was.list[$0] != nil }
    }

    /// A row as a person sees it, to tell an edit: without what is inside it,
    /// whether it is open, its site's icon, and the notes for sync.
    static func bare(_ item: SidebarItem) -> SidebarItem {
        switch item {
        case .folder(var f):
            f.items = []; f.expanded = true; f.iconRemoved = nil; f.colorRemoved = nil
            return .folder(f)
        case .link(var l):
            l.icon = nil; l.markRemoved = nil
            return .link(l)
        }
    }

    /// `p` with `rows` as they were before the step (`forward`: as it left
    /// them). Nil when a row is no longer as the step left it, or can't go back.
    static func put(_ rows: [RowChange], forward: Bool, in p: SidebarProfile) -> SidebarProfile? {
        var t = Table(p)
        struct Move { var id: UUID; var to: RowState; var isNew: Bool }
        var moves: [Move] = [], gone: [UUID] = [], edited: [UUID] = []
        for row in rows {
            let expect = forward ? row.before : row.after, put = forward ? row.after : row.before
            guard let expect else {
                guard let put, t.items[row.id] == nil else { return nil }
                moves.append(Move(id: row.id, to: put, isNew: true))
                continue
            }
            guard let now = t.items[row.id] else { return nil }
            let same = put.map { bare($0.item) == bare(expect.item) } ?? false
            if !same, bare(now) != bare(expect.item) { return nil }
            if put == nil || row.moved, t.list[row.id] != expect.list { return nil }
            guard let put else { gone.append(row.id); continue }
            if !same { t.items[row.id] = Self.put(put.item, over: now); edited.append(row.id) }
            if row.moved { moves.append(Move(id: row.id, to: put, isNew: false)) }
        }
        for id in gone + moves.map(\.id) { t.take(id) }
        func hasFavorite(at url: String, except id: UUID) -> Bool {
            (t.lists[Table.favorites] ?? []).contains { other in
                guard other != id, case .link(let l)? = t.items[other] else { return false }
                return SavedLink.same(l.url, url)
            }
        }
        // Top to bottom, so the row above each and the folder around it are there first.
        for m in moves.sorted(by: { $0.to.order < $1.to.order }) {
            if m.isNew { t.items[m.id] = m.to.item }
            var fits = true
            if m.to.list == Table.favorites {
                guard case .link(let l)? = t.items[m.id] else { return nil }
                fits = (t.lists[Table.favorites]?.count ?? 0) < max(SidebarProfile.maxFavorites, m.to.count) && !hasFavorite(at: l.url, except: m.id)
            } else if let folder = UUID(uuidString: m.to.list) {
                fits = t.items[folder]?.isFolder == true
            }
            if fits { t.insert(m.id, in: m.to.list, below: m.to.above, index: m.to.index) }
            // What a step removed always comes back, at the end of the list when its place is gone.
            else if m.isNew { t.insert(m.id, in: Table.top, below: t.lists[Table.top]?.last, index: 0) }
            else { return nil }
        }
        for id in gone {
            // Something was put in the folder since: taking the folder away would take that too.
            guard t.lists[Table.inside(id)]?.isEmpty ?? true else { return nil }
            t.items[id] = nil
        }
        for id in edited where t.list[id] == Table.favorites {
            if case .link(let l)? = t.items[id], hasFavorite(at: l.url, except: id) { return nil }
        }
        return t.rebuilt(p)
    }

    /// `put` in the place of `now`, the same row: open as it is, with its
    /// site's icon while the address stays, and noting for sync each icon or
    /// color that goes (an Undo that takes one away is a removal like any other).
    private static func put(_ put: SidebarItem, over now: SidebarItem) -> SidebarItem {
        switch (put, now) {
        case (.folder(var f), .folder(let n)):
            f.expanded = n.expanded
            f.iconRemoved = f.icon != nil ? nil : n.icon != nil ? true : n.iconRemoved
            f.colorRemoved = f.color != nil ? nil : n.color != nil ? true : n.colorRemoved
            return .folder(f)
        case (.link(var l), .link(let n)):
            if l.url == n.url { l.icon = l.icon ?? n.icon }
            l.markRemoved = l.mark != nil ? nil : n.mark != nil ? true : n.markRemoved
            return .link(l)
        default: return put
        }
    }
}
