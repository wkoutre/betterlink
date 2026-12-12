import Foundation

/// What the betterlink sidebar keeps, like Arc's and Dia's sidebars: for each
/// Sidebar Profile a grid of Favorites and a tree of folders of saved links.
/// Each Sidebar Profile is shown for the browser profiles it is linked to.
/// Saved in the settings folder as sidebar.json, so it syncs with the rules.
public struct SidebarLibrary: Codable, Equatable, Sendable {
    public var version = 1
    public var profiles: [SidebarProfile]

    public init(profiles: [SidebarProfile] = []) { self.profiles = profiles }

    /// The Sidebar Profile for a browser profile: the one linked to it. A
    /// browser profile linked to none shows none (Nick, 2026-12-12), except
    /// while the library has one Sidebar Profile linked to nothing, which is
    /// how it starts: that one shows for every browser profile, and for a
    /// window whose browser profile isn't known yet.
    public func profile(for ref: ProfileRef?) -> SidebarProfile? {
        if let ref, let linked = profiles.first(where: { $0.browserProfiles.contains(ref) }) { return linked }
        return soleUnlinked
    }

    /// The only Sidebar Profile, when it is linked to nothing: then it shows
    /// for every browser profile.
    public var soleUnlinked: SidebarProfile? {
        profiles.count == 1 && profiles[0].browserProfiles.isEmpty ? profiles[0] : nil
    }

    /// The one Sidebar Profile the sidebars of browser profiles `refs` show,
    /// nil for none or several (a browser profile showing none counts as
    /// one more). A browser profile that can't be told (nil) shows what it
    /// does on screen.
    public func shownProfile(for refs: [ProfileRef?]) -> UUID? {
        let shown = Set(refs.map { profile(for: $0)?.id })
        return shown.count == 1 ? shown.first ?? nil : nil
    }

    /// This library after a change from `before`, keeping what every browser
    /// profile showed: when `before` had one Sidebar Profile linked to
    /// nothing (shown for all of them) and the change added others (a new
    /// one, one synced in, an import), that one is linked to each of
    /// `thisMac` (this Mac's browser profiles) not linked to another. Without
    /// it, adding a second Sidebar Profile would leave every other browser
    /// profile showing none. Unchanged otherwise.
    public func keepingShown(from before: SidebarLibrary, thisMac: [ProfileRef]) -> SidebarLibrary {
        guard let sole = before.soleUnlinked, profiles.count > 1,
              let i = profiles.firstIndex(where: { $0.id == sole.id }), profiles[i].browserProfiles.isEmpty else { return self }
        var out = self
        let taken = Set(profiles.flatMap(\.browserProfiles))
        var seen = Set<ProfileRef>()
        out.profiles[i].browserProfiles = thisMac.filter { !taken.contains($0) && seen.insert($0).inserted }
        return out
    }

    /// Shows no Sidebar Profile for `ref` from now on (unless the library
    /// has one Sidebar Profile linked to nothing, which shows for everything).
    public mutating func unlink(_ ref: ProfileRef) {
        for i in profiles.indices { profiles[i].browserProfiles.removeAll { $0 == ref } }
    }

    /// The library with one profile, "Primary", for everything.
    public static let starter = SidebarLibrary(profiles: [SidebarProfile(name: "Primary")])

    /// Shows `id` for `ref` from now on (and no other profile for it).
    public mutating func link(_ ref: ProfileRef, to id: UUID) {
        for i in profiles.indices {
            profiles[i].browserProfiles.removeAll { $0 == ref }
            if profiles[i].id == id { profiles[i].browserProfiles.append(ref) }
        }
    }

    /// Why `name` can't be a Sidebar Profile's name, or nil when it can:
    /// empty, or another profile here has it (ignoring case and spaces at
    /// the ends). Two with one name can't be told apart in the sidebar's
    /// menu or in Sync settings. `except`: the profile being renamed.
    public func nameProblem(_ name: String, except: UUID? = nil) -> String? {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if n.isEmpty { return "Give the Sidebar Profile a name." }
        if let other = profiles.first(where: { $0.id != except && SyncModel.sameName($0.name, n) }) {
            return "A Sidebar Profile is already named \u{201C}\(other.name)\u{201D}."
        }
        return nil
    }

    /// Adds a Sidebar Profile named `name` and, given `ref`, shows it for that
    /// browser profile. Nil when the name can't be used (`nameProblem`).
    @discardableResult
    public mutating func addProfile(named name: String, showingFor ref: ProfileRef? = nil) -> SidebarProfile? {
        guard nameProblem(name) == nil else { return nil }
        let p = SidebarProfile(name: name.trimmingCharacters(in: .whitespacesAndNewlines))
        profiles.append(p)
        if let ref { link(ref, to: p.id) }
        return p
    }

    /// Removes a Sidebar Profile; the last one is kept.
    public mutating func removeProfile(_ id: UUID) {
        guard profiles.count > 1 else { return }
        profiles.removeAll { $0.id == id }
    }

    public mutating func update(_ id: UUID, _ change: (inout SidebarProfile) -> Void) {
        guard let i = profiles.firstIndex(where: { $0.id == id }) else { return }
        change(&profiles[i])
    }

    /// The id of every saved link in every Sidebar Profile.
    public var allLinkIDs: Set<UUID> {
        Set(profiles.flatMap { $0.allLinks.map(\.id) })
    }
}

public struct SidebarProfile: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    /// The browser profiles that show this Sidebar Profile. Empty: none,
    /// unless it is the library's only one (`SidebarLibrary.profile(for:)`).
    public var browserProfiles: [ProfileRef]
    /// The grid of icons at the top.
    public var favorites: [SavedLink]
    /// Folders and links, in order.
    public var items: [SidebarItem]
    /// How its sidebar is drawn. Nil until a theme is set on some Mac (a
    /// reset sets the standard one), and left out of sidebar.json until then,
    /// so a file from before themes reads the same. Use `look` to read it.
    public var theme: SidebarTheme?
    /// The Arc Space it was imported from ("arc:" and the Space's id), so a
    /// second import can refill it instead of adding a copy. Kept on this
    /// Mac only (not synced), and left out of sidebar.json when there is none.
    public var source: String?

    public init(id: UUID = UUID(), name: String, browserProfiles: [ProfileRef] = [],
                favorites: [SavedLink] = [], items: [SidebarItem] = [], theme: SidebarTheme? = nil) {
        self.id = id; self.name = name; self.browserProfiles = browserProfiles
        self.favorites = favorites; self.items = items; self.theme = theme
    }

    /// What a sidebar shows for a browser profile linked to no Sidebar
    /// Profile: nothing saved, only the window's tabs. Never in a library,
    /// so a change made to it changes nothing (`SidebarLibrary.update`);
    /// the sidebar offers none.
    public static let noProfile = SidebarProfile(id: UUID(uuidString: "00000000-0000-0000-0000-000000000000")!, name: "No Sidebar Profile")

    /// Whether this is `noProfile`.
    public var isNoProfile: Bool { id == Self.noProfile.id }

    /// Its theme: the standard one unless it has its own.
    public var look: SidebarTheme {
        get { theme ?? .standard }
        set { theme = newValue }
    }

    // MARK: - Editing

    /// Adds a folder at the end of `parent` (nil: the top level).
    @discardableResult
    public mutating func addFolder(_ name: String, in parent: UUID? = nil) -> UUID {
        let f = SidebarFolder(name: name)
        insert(.folder(f), into: parent)
        return f.id
    }

    /// Saves a link at the end of `parent` (nil: the top level).
    public mutating func addLink(_ link: SavedLink, in parent: UUID? = nil) {
        insert(.link(link), into: parent)
    }

    /// The most Favorites a Sidebar Profile holds (Nick, 2026-12-09): the
    /// grid stays a few rows held at the top of the sidebar, and the list
    /// scrolls under it. Past it, a link is saved in a folder or the list.
    public static let maxFavorites = 16

    /// No room for another Favorite (`maxFavorites`).
    public var favoritesFull: Bool { favorites.count >= Self.maxFavorites }

    /// What a refusal says when the Favorites are full.
    public static let favoritesFullMessage = "Favorites hold \(maxFavorites) at most. Remove one first, or save the link in a folder."

    /// Adds a Favorite at the end. Nothing when one already has its address
    /// or the Favorites are full.
    public mutating func addFavorite(_ link: SavedLink) {
        guard !favoritesFull, !favorites.contains(where: { SavedLink.same($0.url, link.url) }) else { return }
        favorites.append(link)
    }

    /// Adds Favorites from an import, as `addFavorite` does, and answers with
    /// those that didn't fit because the Favorites are full: the caller saves
    /// them in the list, so an import never loses a link.
    mutating func addFavorites(_ links: [SavedLink]) -> [SavedLink] {
        var left: [SavedLink] = []
        for l in links where !favorites.contains(where: { SavedLink.same($0.url, l.url) }) {
            if favoritesFull { left.append(l) } else { favorites.append(l) }
        }
        return left
    }

    /// Removes a folder (with everything in it), a link or a favorite.
    public mutating func remove(_ id: UUID) {
        favorites.removeAll { $0.id == id }
        items = Self.removing(id, from: items)
    }

    public mutating func rename(_ id: UUID, to name: String) {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !n.isEmpty else { return }
        if let i = favorites.firstIndex(where: { $0.id == id }) { favorites[i].title = n }
        items = Self.mapping(items) { item in
            switch item {
            case .folder(var f) where f.id == id: f.name = n; return .folder(f)
            case .link(var l) where l.id == id: l.title = n; return .link(l)
            default: return item
            }
        }
    }

    /// A saved link (a Favorite or one in a folder) by id.
    public func savedLink(_ id: UUID) -> SavedLink? {
        allLinks.first { $0.id == id }
    }

    /// Points a saved link at another page: "save the page this tab is on
    /// here". The name follows when one is given; the icon is replaced, since
    /// the old one belongs to the old page.
    public mutating func repoint(_ id: UUID, to url: String, title: String? = nil, icon: String? = nil) {
        guard !url.isEmpty else { return }
        func moved(_ l: SavedLink) -> SavedLink {
            var l = l
            l.url = url
            if let t = title?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty { l.title = t }
            l.icon = icon
            return l
        }
        if let i = favorites.firstIndex(where: { $0.id == id }) { favorites[i] = moved(favorites[i]) }
        items = Self.mapping(items) { item in
            if case .link(let l) = item, l.id == id { return .link(moved(l)) }
            return item
        }
    }

    /// Gives saved links that have no icon the one their open tab shows (an
    /// imported link has none until its page has been open once). Links that
    /// already have an icon keep it. True when anything changed.
    @discardableResult
    public mutating func learnIcons(_ icons: [UUID: String]) -> Bool {
        guard !icons.isEmpty else { return false }
        var changed = false
        for i in favorites.indices where favorites[i].icon == nil {
            if let icon = icons[favorites[i].id] { favorites[i].icon = icon; changed = true }
        }
        items = Self.mapping(items) { item in
            if case .link(var l) = item, l.icon == nil, let icon = icons[l.id] { l.icon = icon; changed = true; return .link(l) }
            return item
        }
        return changed
    }

    /// The saved links with no icon yet whose tab has one to give, for `learnIcons`.
    public func iconsToLearn(from tabIcons: [UUID: String]) -> [UUID: String] {
        guard !tabIcons.isEmpty else { return [:] }
        var out: [UUID: String] = [:]
        for l in allLinks where l.icon == nil {
            if let icon = tabIcons[l.id], icon.hasPrefix("data:image/") { out[l.id] = icon }
        }
        return out
    }

    /// A folder by id, at any depth.
    public func folder(_ id: UUID) -> SidebarFolder? {
        if case .folder(let f)? = Self.find(id, in: items) { return f }
        return nil
    }

    /// Gives a folder a color (a `FolderColor` name), or takes it away (nil).
    /// False when `id` isn't a folder.
    @discardableResult
    public mutating func setColor(_ id: UUID, to color: String?) -> Bool {
        guard folder(id) != nil else { return false }
        items = Self.mapping(items) { item in
            if case .folder(var f) = item, f.id == id {
                f.color = color
                f.colorRemoved = color == nil ? true : nil
                return .folder(f)
            }
            return item
        }
        return true
    }

    /// Gives a folder or a saved link an icon, or takes it away (nil). A
    /// link's is its `mark`, drawn in place of the site's icon. False when
    /// `id` is neither.
    @discardableResult
    public mutating func setIcon(_ id: UUID, to icon: FolderIcon?) -> Bool {
        func marked(_ l: SavedLink) -> SavedLink {
            var l = l
            l.mark = icon
            l.markRemoved = icon == nil ? true : nil
            return l
        }
        guard folder(id) != nil || savedLink(id) != nil else { return false }
        if let i = favorites.firstIndex(where: { $0.id == id }) { favorites[i] = marked(favorites[i]) }
        items = Self.mapping(items) { item in
            switch item {
            case .folder(var f) where f.id == id:
                f.icon = icon
                f.iconRemoved = icon == nil ? true : nil
                return .folder(f)
            case .link(let l) where l.id == id: return .link(marked(l))
            default: return item
            }
        }
        return true
    }

    public mutating func toggleExpanded(_ id: UUID) {
        items = Self.mapping(items) { item in
            if case .folder(var f) = item, f.id == id { f.expanded.toggle(); return .folder(f) }
            return item
        }
    }

    /// Opens (true) or closes every folder, at every depth: what Option-click
    /// on a folder does, by where that folder ends up.
    public mutating func setAllExpanded(_ open: Bool) {
        items = Self.mapping(items) { item in
            if case .folder(var f) = item, f.expanded != open { f.expanded = open; return .folder(f) }
            return item
        }
    }

    /// Moves an item into `parent` (nil: the top level), at the end. A folder
    /// can't move into itself or into one of its own folders.
    public mutating func move(_ id: UUID, into parent: UUID?) {
        guard let item = Self.find(id, in: items), id != parent else { return }
        // Only into a folder that exists: anything else would drop the item (review F1).
        if let parent, !isFolder(parent) { return }
        if let parent, case .folder(let f) = item, Self.find(parent, in: f.items) != nil { return }
        items = Self.removing(id, from: items)
        insert(item, into: parent)
    }

    /// Where an item can go: a position in the Favorites grid, or a position
    /// among a folder's items (`parent` nil: the top level). Indexes count the
    /// list as it is before the move and are clamped to its ends.
    public enum Spot: Equatable, Sendable {
        case favorites(Int)
        case items(parent: UUID?, index: Int)
    }

    /// Moves a favorite, a saved link or a folder to `spot`: reorders it, moves it
    /// into or out of a folder, or between the Favorites grid and the folders (a
    /// link becomes a favorite and back). Does nothing when the move can't be
    /// made: a folder into the grid or into itself, a folder that doesn't exist,
    /// or a link to the grid when a favorite already has its address or the
    /// grid is full (`maxFavorites`).
    public mutating func place(_ id: UUID, at spot: Spot) {
        let fromFavorites = favorites.firstIndex { $0.id == id }
        guard fromFavorites != nil || Self.find(id, in: items) != nil else { return }
        let item: SidebarItem = fromFavorites.map { .link(favorites[$0]) } ?? Self.find(id, in: items)!
        switch spot {
        case .favorites(let index):
            guard case .link(let l) = item else { return }
            if fromFavorites == nil, favoritesFull || favorites.contains(where: { SavedLink.same($0.url, l.url) }) { return }
            var i = min(max(index, 0), favorites.count)
            if let from = fromFavorites {
                if from < i { i -= 1 }
                favorites.remove(at: from)
            } else {
                items = Self.removing(id, from: items)
            }
            favorites.insert(l, at: min(i, favorites.count))
        case .items(let parent, let index):
            if let parent {
                guard isFolder(parent), parent != id else { return }
                if case .folder(let f) = item, Self.find(parent, in: f.items) != nil { return }
            }
            // The index counts the target list before this item leaves it.
            var i = max(index, 0)
            if fromFavorites == nil, let from = children(of: parent).firstIndex(where: { $0.id == id }), from < i { i -= 1 }
            if let from = fromFavorites { favorites.remove(at: from) } else { items = Self.removing(id, from: items) }
            insert(item, into: parent, at: i)
        }
    }

    /// What `remove(_:)` took out and where it was, so Undo can put back just
    /// that, leaving everything changed since alone.
    public struct Removed: Equatable, Sendable {
        public var item: SidebarItem
        public var spot: Spot
    }

    /// Removes a favorite, saved link or folder (with everything in it) and
    /// says where it was.
    @discardableResult
    public mutating func take(_ id: UUID) -> Removed? {
        if let i = favorites.firstIndex(where: { $0.id == id }) {
            return Removed(item: .link(favorites.remove(at: i)), spot: .favorites(i))
        }
        guard let item = Self.find(id, in: items) else { return nil }
        let parent = parent(of: id)
        let index = children(of: parent).firstIndex { $0.id == id } ?? 0
        items = Self.removing(id, from: items)
        return Removed(item: item, spot: .items(parent: parent, index: index))
    }

    /// Puts back what `take(_:)` removed: where it was, or at the top level
    /// when its folder is gone meanwhile. Nothing when it is back already.
    public mutating func restore(_ r: Removed) {
        guard favorites.first(where: { $0.id == r.item.id }) == nil, Self.find(r.item.id, in: items) == nil else { return }
        switch (r.spot, r.item) {
        case (.favorites(let i), .link(let l)):
            if favoritesFull || favorites.contains(where: { SavedLink.same($0.url, l.url) }) { insert(r.item, into: nil, at: .max) }
            else { favorites.insert(l, at: min(i, favorites.count)) }
        case (.items(let parent, let i), _):
            if let parent, !isFolder(parent) { insert(r.item, into: nil, at: .max) } // its folder is gone
            else { insert(r.item, into: parent, at: i) }
        default:
            insert(r.item, into: nil, at: .max)
        }
    }

    /// Whether `place(id, at: spot)` would change anything: drop targets
    /// refuse what it would refuse.
    public func canPlace(_ id: UUID, at spot: Spot) -> Bool {
        var copy = self
        copy.place(id, at: spot)
        return copy != self || isAt(id, spot)
    }

    /// True when `id` already sits exactly at `spot` (a drop on itself).
    private func isAt(_ id: UUID, _ spot: Spot) -> Bool {
        switch spot {
        case .favorites(let i): return favorites.indices.contains(i) && favorites[i].id == id || (i > 0 && favorites.indices.contains(i - 1) && favorites[i - 1].id == id)
        case .items(let parent, let i):
            let list = children(of: parent)
            return list.indices.contains(i) && list[i].id == id || (i > 0 && list.indices.contains(i - 1) && list[i - 1].id == id)
        }
    }

    /// Saves a new link (a tab dragged in) at `spot`.
    public mutating func insert(_ link: SavedLink, at spot: Spot) {
        switch spot {
        case .favorites(let index):
            guard !favoritesFull, !favorites.contains(where: { SavedLink.same($0.url, link.url) }) else { return }
            favorites.insert(link, at: min(max(index, 0), favorites.count))
        case .items(let parent, let index):
            insert(.link(link), into: parent, at: max(index, 0))
        }
    }

    // MARK: - Several at once

    /// Of `ids`, in the order given, those that are here and not inside a
    /// folder that is also among them (that folder carries them), each once.
    public func roots(of ids: [UUID]) -> [UUID] {
        let all = Set(ids)
        var seen = Set<UUID>()
        return ids.filter { id in
            guard seen.insert(id).inserted else { return false }
            guard favorites.contains(where: { $0.id == id }) || Self.find(id, in: items) != nil else { return false }
            var up = parent(of: id)
            while let u = up {
                if all.contains(u) { return false }
                up = parent(of: u)
            }
            return true
        }
    }

    /// Moves several favorites, saved links and folders to `spot` as one
    /// move, and saves `links` (tabs dropped with them) right after them:
    /// they land together, in the order given, where one of them dropped
    /// there would (`place(_:at:)`). Each one that can't make the move stays
    /// where it is: a folder in the Favorites grid or inside itself, a link
    /// in the grid when a favorite there already has its address, and those
    /// coming into the grid past `maxFavorites` (the first ones in take the room).
    /// Answers with the ids that moved or were saved.
    @discardableResult
    public mutating func place(_ ids: [UUID], adding links: [SavedLink] = [], at spot: Spot) -> [UUID] {
        var moving: [SidebarItem] = roots(of: ids).compactMap { id in
            favorites.first { $0.id == id }.map { SidebarItem.link($0) } ?? Self.find(id, in: items)
        }
        var adding = links
        switch spot {
        case .favorites(let index):
            // One favorite for an address: the ones staying in the grid first.
            let leaving = Set(moving.map(\.id))
            var taken = Set(favorites.filter { !leaving.contains($0.id) }.map { SavedLink.key($0.url) })
            moving = moving.filter { item in
                guard case .link(let l) = item else { return false }
                return taken.insert(SavedLink.key(l.url)).inserted
            }
            adding = adding.filter { taken.insert(SavedLink.key($0.url)).inserted }
            // Favorites moving within the grid always fit; the rest, in order, while there is room.
            let inGrid = Set(favorites.map(\.id))
            var room = Self.maxFavorites - favorites.count
            moving = moving.filter { item in
                if inGrid.contains(item.id) { return true }
                room -= 1
                return room >= 0
            }
            adding = Array(adding.prefix(max(0, room)))
            guard !moving.isEmpty || !adding.isEmpty else { return [] }
            let gone = Set(moving.map(\.id))
            // The index counts the grid before anything leaves it.
            let i = min(max(index, 0), favorites.count)
            let at = i - favorites[..<i].filter { gone.contains($0.id) }.count
            favorites.removeAll { gone.contains($0.id) }
            for id in gone { items = Self.removing(id, from: items) }
            let moved = moving.compactMap { item -> SavedLink? in
                if case .link(let l) = item { return l }
                return nil
            }
            favorites.insert(contentsOf: moved + adding, at: min(at, favorites.count))
        case .items(let parent, let index):
            if let parent {
                guard isFolder(parent) else { return [] }
                moving = moving.filter { item in
                    if item.id == parent { return false }
                    if case .folder(let f) = item, Self.find(parent, in: f.items) != nil { return false }
                    return true
                }
            }
            guard !moving.isEmpty || !adding.isEmpty else { return [] }
            let gone = Set(moving.map(\.id))
            let list = children(of: parent)
            let i = min(max(index, 0), list.count)
            let at = i - list[..<i].filter { gone.contains($0.id) }.count
            favorites.removeAll { gone.contains($0.id) }
            for id in gone { items = Self.removing(id, from: items) }
            for (n, item) in (moving + adding.map { SidebarItem.link($0) }).enumerated() { insert(item, into: parent, at: at + n) }
        }
        return moving.map(\.id) + adding.map(\.id)
    }

    /// A new folder holding these, like Finder's New Folder with Selection:
    /// it stands where the first of them stood among the folders (at the end
    /// of the top level when they are all Favorites or tabs), and `links`
    /// (tabs picked with them) are saved into it after them.
    @discardableResult
    public mutating func addFolder(_ name: String, holding ids: [UUID], and links: [SavedLink] = []) -> UUID {
        let moving = roots(of: ids)
        let first = moving.first { Self.find($0, in: items) != nil }
        let home = first.flatMap { self.parent(of: $0) }
        let index = first.flatMap { id in children(of: home).firstIndex { $0.id == id } } ?? .max
        let folder = SidebarFolder(name: name)
        insert(.folder(folder), into: home, at: index)
        place(moving, adding: links, at: .items(parent: folder.id, index: 0))
        return folder.id
    }

    /// Removes several favorites, saved links and folders (with everything
    /// in them) for one Undo, and says where each was.
    @discardableResult
    public mutating func take(_ ids: [UUID]) -> [Removed] {
        var out: [Removed] = []
        for id in roots(of: ids) {
            if let r = take(id) { out.append(r) }
        }
        return out
    }

    /// Unsaves favorites, saved links and folders dragged among the window's
    /// tabs: they go as `take(_:)` takes them (for Undo), and the links they
    /// held, folders' included, come back in order, to stay or open as tabs.
    @discardableResult
    public mutating func unsave(_ ids: [UUID]) -> (removed: [Removed], links: [SavedLink]) {
        let removed = take(ids)
        return (removed, Self.links(in: removed.map(\.item)))
    }

    /// Puts back what `take(_:)` removed of several: the last taken first, so
    /// each lands where it was.
    public mutating func restore(_ removed: [Removed]) {
        for r in removed.reversed() { restore(r) }
    }

    /// The items directly in `parent` (nil: the top level), in order.
    public func children(of parent: UUID?) -> [SidebarItem] {
        guard let parent else { return items }
        if case .folder(let f) = Self.find(parent, in: items) { return f.items }
        return []
    }

    /// The folder directly holding `id` (nil: the top level, or not found).
    public func parent(of id: UUID) -> UUID? {
        func search(_ list: [SidebarItem], _ owner: UUID?) -> UUID?? {
            for item in list {
                if item.id == id { return .some(owner) }
                if case .folder(let f) = item, let hit = search(f.items, f.id) { return hit }
            }
            return nil
        }
        return search(items, nil) ?? nil
    }

    /// Every saved link, folders included, depth first.
    public var allLinks: [SavedLink] { favorites + Self.links(in: items) }

    private func isFolder(_ id: UUID) -> Bool {
        if case .folder = Self.find(id, in: items) { return true }
        return false
    }

    /// Into `parent` when it is a folder, else at the top level: a folder deleted
    /// meanwhile (by a sync, say) must not swallow what is being saved.
    private mutating func insert(_ item: SidebarItem, into parent: UUID?, at index: Int = .max) {
        guard let parent, isFolder(parent) else { items.insert(item, at: min(index, items.count)); return }
        items = Self.mapping(items) { node in
            if case .folder(var f) = node, f.id == parent {
                f.items.insert(item, at: min(index, f.items.count)); f.expanded = true; return .folder(f)
            }
            return node
        }
    }

    public static func links(in items: [SidebarItem]) -> [SavedLink] {
        items.flatMap { item -> [SavedLink] in
            switch item {
            case .link(let l): return [l]
            case .folder(let f): return links(in: f.items)
            }
        }
    }

    public static func find(_ id: UUID, in items: [SidebarItem]) -> SidebarItem? {
        for item in items {
            if item.id == id { return item }
            if case .folder(let f) = item, let hit = find(id, in: f.items) { return hit }
        }
        return nil
    }

    static func removing(_ id: UUID, from items: [SidebarItem]) -> [SidebarItem] {
        items.compactMap { item in
            if item.id == id { return nil }
            if case .folder(var f) = item { f.items = removing(id, from: f.items); return .folder(f) }
            return item
        }
    }

    /// Applies `change` to every item, depth first, children before parents.
    static func mapping(_ items: [SidebarItem], _ change: (SidebarItem) -> SidebarItem) -> [SidebarItem] {
        items.map { item in
            if case .folder(var f) = item { f.items = mapping(f.items, change); return change(.folder(f)) }
            return change(item)
        }
    }
}

public enum SidebarItem: Codable, Equatable, Identifiable, Sendable {
    case folder(SidebarFolder)
    case link(SavedLink)

    public var id: UUID {
        switch self {
        case .folder(let f): return f.id
        case .link(let l): return l.id
        }
    }

    public var isFolder: Bool {
        if case .folder = self { return true }
        return false
    }

    private enum CodingKeys: String, CodingKey { case folder, link }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if let f = try c.decodeIfPresent(SidebarFolder.self, forKey: .folder) { self = .folder(f); return }
        self = .link(try c.decode(SavedLink.self, forKey: .link))
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .folder(let f): try c.encode(f, forKey: .folder)
        case .link(let l): try c.encode(l, forKey: .link)
        }
    }
}

public struct SidebarFolder: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var expanded: Bool
    public var items: [SidebarItem]
    /// Shown in place of the folder glyph. Left out of sidebar.json when
    /// there is none, so a file from before folder icons reads the same.
    public var icon: FolderIcon?
    /// True once the icon was removed on this Mac, until sync has sent that.
    /// A folder with no icon is not a removal by itself: a betterlink from
    /// before folder icons writes every folder without one, and sending "no
    /// icon" for those would undo icons set on other Macs. Left out of
    /// sidebar.json when not set.
    public var iconRemoved: Bool?
    /// Its glyph's color: a Chrome tab group color's name (`FolderColor`).
    /// Left out of sidebar.json when there is none.
    public var color: String?
    /// True once the color was removed on this Mac, until sync has sent
    /// that, as `iconRemoved`. Left out of sidebar.json when not set.
    public var colorRemoved: Bool?

    public init(id: UUID = UUID(), name: String, expanded: Bool = true, items: [SidebarItem] = [], icon: FolderIcon? = nil,
                iconRemoved: Bool? = nil, color: String? = nil, colorRemoved: Bool? = nil) {
        self.id = id; self.name = name; self.expanded = expanded; self.items = items; self.icon = icon
        self.iconRemoved = iconRemoved; self.color = color; self.colorRemoved = colorRemoved
    }
}

/// A saved link, like an Arc pinned tab: it shows as open while a tab with
/// its address is open, and clicking it switches to that tab or opens it.
public struct SavedLink: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var title: String
    public var url: String
    /// The site's icon as a data: URL, captured when the link was saved.
    public var icon: String?
    /// An icon you chose (an emoji or a symbol, as a folder has), drawn in
    /// place of the site's: for sites whose own icon is generic. Left out of
    /// sidebar.json when there is none.
    public var mark: FolderIcon?
    /// True once `mark` was removed on this Mac, until sync has sent that,
    /// as `SidebarFolder.iconRemoved`. Left out of sidebar.json when not set.
    public var markRemoved: Bool?

    public init(id: UUID = UUID(), title: String, url: String, icon: String? = nil, mark: FolderIcon? = nil, markRemoved: Bool? = nil) {
        self.id = id; self.title = title; self.url = url; self.icon = icon; self.mark = mark; self.markRemoved = markRemoved
    }

    /// Whether two addresses are the same page for "is it open": ignores the
    /// #fragment, a trailing slash, and the case of the scheme and host.
    public static func same(_ a: String, _ b: String) -> Bool { key(a) == key(b) }

    /// What two addresses of the same page share. Remembered per address
    /// (PageKeys), so asking again costs a lookup, not a parse.
    public static func key(_ s: String) -> String { PageKeys.key(s, compute: computeKey) }

    static func computeKey(_ s: String) -> String {
        guard var c = URLComponents(string: s) else { return s }
        c.fragment = nil
        c.scheme = c.scheme?.lowercased()
        c.host = c.host?.lowercased()
        if c.path.count > 1, c.path.hasSuffix("/") { c.path.removeLast() }
        if c.path.isEmpty { c.path = "/" }
        return c.string ?? s
    }
}

/// sidebar.json in the settings folder.
public struct SidebarStore: Sendable {
    public let file: URL

    public init(folder: SettingsFolder) { file = folder.directory.appendingPathComponent("sidebar.json") }
    public init(file: URL) { self.file = file }

    /// The saved library, or the starter one when there is no file. Throws
    /// when the file exists but is unsafe or unreadable.
    public func load() throws -> SidebarLibrary {
        guard FileManager.default.fileExists(atPath: file.path) else { return .starter }
        if let problem = FileSafety.problem(with: file) { throw ConfigError.unsafeFile("Refused sidebar.json: \(problem).") }
        let lib = try JSONDecoder().decode(SidebarLibrary.self, from: Data(contentsOf: file))
        return lib.profiles.isEmpty ? .starter : lib
    }

    /// Changes the library starting from what is on disk now.
    @discardableResult
    public func update(_ change: (inout SidebarLibrary) throws -> Void) throws -> SidebarLibrary {
        try SettingsFile.withLock(beside: file, name: ".sidebar.lock", what: "sidebar.json") {
            var lib = try load()
            try change(&lib)
            try SettingsFile.write(lib, to: file, what: "sidebar.json")
            return lib
        }
    }
}
