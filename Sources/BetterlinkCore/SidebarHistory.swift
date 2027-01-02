import Foundation

/// Undo and Redo for the sidebar: the last things done to the saved rows
/// (Favorites, folders, saved links, Sidebar Profiles) and the tabs the
/// sidebar closed, newest last. The app's sidebar and `betterlink sidebar`
/// commands record their changes here, so either can undo the other's, and
/// `betterlink sidebar undo` does what ⌘Z in the sidebar does.
///
/// Kept in sidebar-history.json beside sidebar.json, under sidebar.json's
/// lock, and never synced: another Mac's changes arrive by sync, which records
/// nothing, and a step whose rows have changed since is refused rather than
/// undoing someone else's edit (`Conflict`). Opening and closing folders is
/// not a step, and an undo leaves folders open or closed as they are.
public struct SidebarHistory: Codable, Equatable, Sendable {
    /// Oldest first; the last is what Undo undoes.
    public var undo: [Step] = []
    /// What Undo undid, oldest first; the last is what Redo does again. Any
    /// new step clears it, as in a text editor.
    public var redo: [Step] = []

    /// How many steps are kept back.
    public static let limit = 30

    public init(undo: [Step] = [], redo: [Step] = []) { self.undo = undo; self.redo = redo }

    /// One thing done: a change to the saved rows, or tabs closed.
    public struct Step: Codable, Equatable, Sendable, Identifiable {
        public var id = UUID()
        /// What was done, as a menu names it after "Undo": Move “Docs”.
        public var label: String
        public var at: Date
        /// The Sidebar Profiles the change touched, as they were and became.
        public var profiles: [ProfileChange]?
        /// The tabs the sidebar closed.
        public var tabs: ClosedTabs?

        public init(label: String, at: Date = Date(), profiles: [ProfileChange]? = nil, tabs: ClosedTabs? = nil) {
            self.label = label; self.at = at; self.profiles = profiles; self.tabs = tabs
        }
    }

    /// One Sidebar Profile before and after a change: nil before for one
    /// added, nil after for one removed, with where it stood in the list.
    public struct ProfileChange: Codable, Equatable, Sendable {
        public var id: UUID
        public var before: SidebarProfile?
        public var beforeIndex: Int?
        public var after: SidebarProfile?
        public var afterIndex: Int?
    }

    /// Tabs the sidebar closed, to open again on Undo and close again on Redo.
    public struct ClosedTabs: Codable, Equatable, Sendable {
        /// The browser profile (the Tabs extension's id for it, which stays
        /// the same across restarts, else its connection).
        public var browser: String
        public var windowId: Int?
        public var tabs: [ClosedTab]
        /// The tabs Undo opened, for Redo to close again.
        public var reopened: [Int]?

        public init(browser: String, windowId: Int?, tabs: [ClosedTab], reopened: [Int]? = nil) {
            self.browser = browser; self.windowId = windowId; self.tabs = tabs; self.reopened = reopened
        }
    }

    public struct ClosedTab: Codable, Equatable, Sendable {
        public var url: String
        public var title: String
        /// Where it was in its window, left to right.
        public var index: Int
        public init(url: String, title: String, index: Int) { self.url = url; self.title = title; self.index = index }
    }

    /// Why a step can't be undone or done again: its rows changed since, on
    /// another Mac or by hand in sidebar.json.
    public struct Conflict: Error, LocalizedError, Equatable {
        public var label: String
        public var errorDescription: String? {
            "Can't undo \(label): the sidebar changed since, on another Mac or in sidebar.json. Nothing else is left to undo."
        }
    }

    // MARK: Recording

    /// Adds a step: one that came after Undo leaves nothing to Redo.
    public mutating func push(_ step: Step) {
        undo.append(step)
        if undo.count > Self.limit { undo.removeFirst(undo.count - Self.limit) }
        redo = []
    }

    /// Records the change from `before` to `after`, named `label` or as
    /// `describe` names it. Nothing when they differ only in which folders are open.
    public mutating func record(from before: SidebarLibrary, to after: SidebarLibrary, label: String? = nil, at: Date = Date()) {
        let changes = Self.changes(from: before, to: after)
        guard !changes.isEmpty else { return }
        push(Step(label: label ?? Self.describe(changes), at: at, profiles: changes))
    }

    /// The Sidebar Profiles that differ in more than which folders are open.
    static func changes(from before: SidebarLibrary, to after: SidebarLibrary) -> [ProfileChange] {
        let ids = before.profiles.map(\.id) + after.profiles.map(\.id).filter { id in !before.profiles.contains { $0.id == id } }
        return ids.compactMap { id in
            let bi = before.profiles.firstIndex { $0.id == id }, ai = after.profiles.firstIndex { $0.id == id }
            let b = bi.map { before.profiles[$0] }, a = ai.map { after.profiles[$0] }
            if let b, let a, b.sameRows(as: a) { return nil }
            return ProfileChange(id: id, before: b, beforeIndex: bi, after: a, afterIndex: ai)
        }
    }

    // MARK: Undo and Redo

    /// The library with `step` undone (or done again, `forward`). Throws
    /// `Conflict` when a profile it touched is no longer as the step left it
    /// (or found it). Folders stay open or closed as they are now.
    public static func apply(_ step: Step, forward: Bool, to library: SidebarLibrary) throws -> SidebarLibrary {
        var lib = library
        for c in step.profiles ?? [] {
            let expect = forward ? c.before : c.after, put = forward ? c.after : c.before
            let putIndex = forward ? c.afterIndex : c.beforeIndex
            let i = lib.profiles.firstIndex { $0.id == c.id }
            switch (i.map { lib.profiles[$0] }, expect) {
            case (nil, nil): break
            case (let now?, let was?) where now.sameRows(as: was): break
            default: throw Conflict(label: step.label)
            }
            if let i {
                if var p = put {
                    p.keepOpenFolders(of: lib.profiles[i])
                    p.markRemovals(from: lib.profiles[i])
                    lib.profiles[i] = p
                } else {
                    lib.profiles.remove(at: i)
                }
            } else if let p = put {
                lib.profiles.insert(p, at: min(putIndex ?? lib.profiles.count, lib.profiles.count))
            }
        }
        return lib
    }

    // MARK: Names

    /// What a change did, for "Undo …": Move “Docs”, Remove 3 Items, Rename “Work”.
    static func describe(_ changes: [ProfileChange]) -> String {
        guard changes.count == 1, let c = changes.first else { return "Sidebar Changes" }
        switch (c.before, c.after) {
        case (nil, let a?): return "Add Sidebar Profile \(quoted(a.name))"
        case (let b?, nil): return "Remove Sidebar Profile \(quoted(b.name))"
        case (let b?, let a?): return describe(b, a)
        default: return "Sidebar Changes"
        }
    }

    private static func quoted(_ s: String) -> String { "\u{201C}\(s)\u{201D}" }

    /// Where each row is: in the Favorites or which folder, and its place there.
    private struct Place: Equatable { var parent: UUID?; var favorites: Bool }

    private static func rows(_ p: SidebarProfile) -> [UUID: (item: SidebarItem, place: Place)] {
        var out: [UUID: (SidebarItem, Place)] = [:]
        for l in p.favorites { out[l.id] = (.link(l), Place(parent: nil, favorites: true)) }
        func walk(_ items: [SidebarItem], _ parent: UUID?) {
            for item in items {
                out[item.id] = (item, Place(parent: parent, favorites: false))
                if case .folder(let f) = item { walk(f.items, f.id) }
            }
        }
        walk(p.items, nil)
        return out
    }

    private static func name(_ item: SidebarItem) -> String {
        switch item {
        case .folder(let f): return f.name
        case .link(let l): return l.title
        }
    }

    /// A row without what is inside it, for telling an edit of the row from a
    /// change among its contents.
    private static func shallow(_ item: SidebarItem) -> SidebarItem {
        guard case .folder(var f) = item else { return item }
        f.items = []
        f.expanded = true
        return .folder(f)
    }

    private static func describe(_ b: SidebarProfile, _ a: SidebarProfile) -> String {
        let was = rows(b), now = rows(a)
        let added = a.allIDs.filter { was[$0] == nil }, removed = b.allIDs.filter { now[$0] == nil }
        func one(_ verb: String, _ ids: [UUID], _ in: [UUID: (item: SidebarItem, place: Place)], items: String = "Items") -> String {
            ids.count == 1 ? "\(verb) \(quoted(name(`in`[ids[0]]!.item)))" : "\(verb) \(ids.count) \(items)"
        }
        if !added.isEmpty, removed.isEmpty {
            if added.count == 1, case .folder? = now[added[0]]?.item { return one("New Folder", added, now) }
            // Inside a new folder, the rows it was made with moved in.
            return one("Save", added, now)
        }
        if !removed.isEmpty, added.isEmpty {
            // What was inside a removed folder went with it.
            let roots = removed.filter { id in
                var up = was[id]?.place.parent
                while let u = up { if removed.contains(u) { return false }; up = was[u]?.place.parent }
                return true
            }
            return one("Remove", roots, was)
        }
        if !added.isEmpty { return "Sidebar Changes" }
        // The same rows: moved, or edited in place.
        let edited = a.allIDs.filter { id in shallow(was[id]!.item) != shallow(now[id]!.item) }
        let moved = movedIDs(b, a, was, now)
        if !moved.isEmpty, edited.isEmpty { return one("Move", moved, now) }
        if !edited.isEmpty, moved.isEmpty {
            if edited.count == 1, name(was[edited[0]]!.item) != name(now[edited[0]]!.item) { return one("Rename", edited, now) }
            return one("Change", edited, now)
        }
        if moved.isEmpty, edited.isEmpty {
            if b.name != a.name { return "Rename Sidebar Profile \(quoted(a.name))" }
            return "Change Sidebar Profile \(quoted(a.name))"
        }
        return "Sidebar Changes"
    }

    /// The rows that moved: those in another folder (or in or out of the
    /// Favorites) now, and in each list the fewest rows whose moving explains
    /// the new order (those outside the longest run kept in order).
    private static func movedIDs(_ b: SidebarProfile, _ a: SidebarProfile,
                                 _ was: [UUID: (item: SidebarItem, place: Place)], _ now: [UUID: (item: SidebarItem, place: Place)]) -> [UUID] {
        var moved = Set(a.allIDs.filter { was[$0]?.place != now[$0]?.place })
        func lists(_ p: SidebarProfile) -> [String: [UUID]] {
            var out: [String: [UUID]] = ["favorites": p.favorites.map(\.id)]
            func walk(_ items: [SidebarItem], _ key: String) {
                out[key] = items.map(\.id)
                for case .folder(let f) in items { walk(f.items, f.id.uuidString) }
            }
            walk(p.items, "top")
            return out
        }
        let lb = lists(b), la = lists(a)
        for (key, after) in la {
            let before = (lb[key] ?? []).filter { !moved.contains($0) }
            let stayed = after.filter { !moved.contains($0) }
            let kept = Set(longestCommon(before, stayed))
            for id in stayed where !kept.contains(id) { moved.insert(id) }
        }
        return a.allIDs.filter { moved.contains($0) }
    }

    /// The longest subsequence of both lists (each id is in each list once).
    static func longestCommon(_ x: [UUID], _ y: [UUID]) -> [UUID] {
        guard !x.isEmpty, !y.isEmpty else { return [] }
        var t = Array(repeating: Array(repeating: 0, count: y.count + 1), count: x.count + 1)
        for i in stride(from: x.count - 1, through: 0, by: -1) {
            for j in stride(from: y.count - 1, through: 0, by: -1) {
                t[i][j] = x[i] == y[j] ? t[i + 1][j + 1] + 1 : max(t[i + 1][j], t[i][j + 1])
            }
        }
        var out: [UUID] = [], i = 0, j = 0
        while i < x.count, j < y.count {
            if x[i] == y[j] { out.append(x[i]); i += 1; j += 1 } else if t[i + 1][j] >= t[i][j + 1] { i += 1 } else { j += 1 }
        }
        return out
    }
}

extension SidebarProfile {
    /// Every row's id, the Favorites first, then the folders and links top to
    /// bottom with what is inside each folder after it.
    var allIDs: [UUID] {
        var out = favorites.map(\.id)
        func walk(_ items: [SidebarItem]) {
            for item in items {
                out.append(item.id)
                if case .folder(let f) = item { walk(f.items) }
            }
        }
        walk(items)
        return out
    }

    /// Each folder also in `other` opens or closes as it is there.
    mutating func keepOpenFolders(of other: SidebarProfile) {
        var open: [UUID: Bool] = [:]
        func collect(_ items: [SidebarItem]) {
            for case .folder(let f) in items { open[f.id] = f.expanded; collect(f.items) }
        }
        collect(other.items)
        func apply(_ items: [SidebarItem]) -> [SidebarItem] {
            items.map { item in
                guard case .folder(var f) = item else { return item }
                if let o = open[f.id] { f.expanded = o }
                f.items = apply(f.items)
                return .folder(f)
            }
        }
        items = apply(items)
    }
}

// MARK: - On disk

extension SidebarStore {
    /// sidebar-history.json, beside sidebar.json.
    public var historyFile: URL { file.deletingLastPathComponent().appendingPathComponent("sidebar-history.json") }

    /// The history as saved; none when there is no file or it can't be read
    /// (a history is worth less than refusing every edit for it). Decoded
    /// only when the file changed since this process last read or wrote it
    /// (`HistoryCache`): with every step holding its Sidebar Profiles before
    /// and after, the file runs to megabytes, and each undoable edit used to
    /// decode it twice, once to add the step and once more when the folder
    /// watcher saw the write.
    public func history() -> SidebarHistory {
        guard FileSafety.problem(with: historyFile) == nil, let seen = FileSignature.of(historyFile) else { return SidebarHistory() }
        if let h = HistoryCache.shared.history(for: historyFile, at: seen) { return h }
        guard let data = try? Data(contentsOf: historyFile) else { return SidebarHistory() }
        let h = (try? JSONDecoder().decode(SidebarHistory.self, from: data)) ?? SidebarHistory()
        HistoryCache.shared.decoded(historyFile)
        // Kept only when the file is still the one read: one replaced mid-read is read again next time.
        if FileSignature.of(historyFile) == seen { HistoryCache.shared.keep(h, for: historyFile, at: seen) }
        return h
    }

    /// Written without indents or sorted keys: nobody edits this file by
    /// hand, and at megabytes those cost a good part of each write.
    private func writeHistory(_ h: SidebarHistory) throws {
        try SettingsFile.write(h, to: historyFile, what: "sidebar-history.json", compact: true)
        if let now = FileSignature.of(historyFile) { HistoryCache.shared.keep(h, for: historyFile, at: now) }
    }

    private func locked<T>(_ body: () throws -> T) throws -> T {
        try SettingsFile.withLock(beside: file, name: ".sidebar.lock", what: "sidebar.json", body)
    }

    /// `update` that is a step to undo: what it changed (beyond which folders
    /// are open) is recorded, named `label` or after what changed.
    @discardableResult
    public func update(recording label: String?, _ change: (inout SidebarLibrary) throws -> Void) throws -> SidebarLibrary {
        try locked {
            let before = try load()
            var lib = before
            try change(&lib)
            try SettingsFile.write(lib, to: file, what: "sidebar.json", versioned: true)
            var h = history()
            let had = h
            h.record(from: before, to: lib, label: label)
            if h != had { try? writeHistory(h) }
            return lib
        }
    }

    /// `change` (the app's save) that is a step to undo, as `update(recording:)`.
    public func change(recording label: String?, _ change: (inout SidebarLibrary) throws -> Void) throws -> Saved {
        try locked {
            let was = FileSignature.of(file)
            let before = try load()
            var lib = before
            try change(&lib)
            try SettingsFile.write(lib, to: file, what: "sidebar.json", versioned: true)
            var h = history()
            let had = h
            h.record(from: before, to: lib, label: label)
            if h != had { try? writeHistory(h) }
            return Saved(library: lib, before: was, after: FileSignature.of(file), wrote: true, onlyOpenFolders: false)
        }
    }

    /// Records tabs the sidebar closed, as a step.
    public func record(closed: SidebarHistory.ClosedTabs, label: String) throws {
        guard !closed.tabs.isEmpty else { return }
        try locked {
            var h = history()
            h.push(SidebarHistory.Step(label: label, tabs: closed))
            try writeHistory(h)
        }
    }

    /// What Undo or Redo did.
    public enum Turn: Sendable {
        /// Nothing left to undo (or redo).
        case none
        /// The saved rows changed back (or again): the library now.
        case library(SidebarHistory.Step, SidebarLibrary, Saved)
        /// Tabs to open again (or close again): the caller does that, then
        /// `reopened(_:in:)` after an undo.
        case tabs(SidebarHistory.Step)
    }

    /// Undoes the last step (`forward`: does again the last undone). A step
    /// that can no longer be undone throws `Conflict` and the history is
    /// cleared. `allowed` may refuse the library it would leave (Pro).
    public func turn(forward: Bool, allowed: (SidebarLibrary, SidebarLibrary) throws -> Void = { _, _ in }) throws -> Turn {
        try locked {
            var h = history()
            guard let step = forward ? h.redo.last : h.undo.last else { return .none }
            if forward { h.redo.removeLast(); h.undo.append(step) } else { h.undo.removeLast(); h.redo.append(step) }
            guard step.profiles != nil else {
                try writeHistory(h)
                return .tabs(step)
            }
            let was = FileSignature.of(file)
            let now = try load()
            let next: SidebarLibrary
            do {
                next = try SidebarHistory.apply(step, forward: forward, to: now)
            } catch let c as SidebarHistory.Conflict {
                try writeHistory(SidebarHistory())
                throw c
            }
            try allowed(now, next)
            try SettingsFile.write(next, to: file, what: "sidebar.json", versioned: true)
            try writeHistory(h)
            return .library(step, next, Saved(library: next, before: was, after: FileSignature.of(file), wrote: true, onlyOpenFolders: false))
        }
    }

    /// The tabs an undo opened again for `step`, for its redo to close.
    public func reopened(_ tabs: [Int], in step: UUID) throws {
        try locked {
            var h = history()
            guard let i = h.redo.lastIndex(where: { $0.id == step }), h.redo[i].tabs != nil else { return }
            h.redo[i].tabs?.reopened = tabs
            try writeHistory(h)
        }
    }
}

extension SidebarProfile {
    /// Every folder's and saved link's icon and color as `change` leaves them.
    private mutating func mapLooks(_ folder: (inout SidebarFolder) -> Void, _ link: (inout SavedLink) -> Void) {
        for i in favorites.indices { link(&favorites[i]) }
        items = Self.mapping(items) { item in
            switch item {
            case .folder(var f): folder(&f); return .folder(f)
            case .link(var l): link(&l); return .link(l)
            }
        }
    }

    /// Whether the two show the same rows: they may differ in which folders
    /// are open and in the notes for sync that an icon or color was taken
    /// away here (`iconRemoved` and its like), which sync leaves out of the
    /// library it writes back.
    func sameRows(as other: SidebarProfile) -> Bool {
        func bare(_ p: SidebarProfile) -> SidebarProfile {
            var p = p
            p.mapLooks({ $0.iconRemoved = nil; $0.colorRemoved = nil }, { $0.markRemoved = nil })
            return p
        }
        return bare(self).sameApartFromOpenFolders(as: bare(other))
    }

    /// Notes, for sync, each icon or color `now` has that this doesn't: an
    /// Undo that takes one away is a removal like any other.
    mutating func markRemovals(from now: SidebarProfile) {
        var icons: Set<UUID> = [], colors: Set<UUID> = []
        var now = now
        now.mapLooks({
            if $0.icon != nil { icons.insert($0.id) }
            if $0.color != nil { colors.insert($0.id) }
        }, { if $0.mark != nil { icons.insert($0.id) } })
        mapLooks({
            if $0.icon == nil, icons.contains($0.id) { $0.iconRemoved = true }
            if $0.color == nil, colors.contains($0.id) { $0.colorRemoved = true }
        }, { if $0.mark == nil, icons.contains($0.id) { $0.markRemoved = true } })
    }
}

/// The last history this process read or wrote, by file and its signature.
/// The signature changes with any write (an atomic save is a new file), so a
/// change made by another process, sync or a hand edit is always read again.
/// One entry per history file: the app has one, tests a few.
final class HistoryCache: @unchecked Sendable {
    static let shared = HistoryCache()
    private let lock = NSLock()
    private var kept: [URL: (signature: FileSignature, history: SidebarHistory)] = [:]
    private var counts: [URL: Int] = [:]

    func history(for url: URL, at sig: FileSignature) -> SidebarHistory? {
        lock.lock(); defer { lock.unlock() }
        guard let k = kept[url], k.signature == sig else { return nil }
        return k.history
    }

    func keep(_ h: SidebarHistory, for url: URL, at sig: FileSignature) {
        lock.lock(); defer { lock.unlock() }
        kept[url] = (sig, h)
    }

    /// How many times `url` was decoded, for tests.
    func decodes(of url: URL) -> Int {
        lock.lock(); defer { lock.unlock() }
        return counts[url, default: 0]
    }

    func decoded(_ url: URL) {
        lock.lock(); defer { lock.unlock() }
        counts[url, default: 0] += 1
    }
}
