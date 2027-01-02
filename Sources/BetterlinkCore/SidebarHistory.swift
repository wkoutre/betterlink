import Foundation

/// Undo and Redo for the sidebar: the last things done to the saved rows
/// (Favorites, folders, saved links, Sidebar Profiles) and the tabs the
/// sidebar closed, newest last. The app's sidebar and `betterlink sidebar`
/// commands record their changes here, so either can undo the other's, and
/// `betterlink sidebar undo` does what ⌘Z in the sidebar does.
///
/// Kept in sidebar-history.json beside sidebar.json, under sidebar.json's
/// lock, and never synced: another Mac's changes arrive by sync, which records
/// nothing, and a step whose own rows have changed since is refused rather than
/// undoing someone else's edit (`Conflict`). Anything else that changed stays.
/// Opening and closing folders is not a step, and an undo leaves folders open
/// or closed as they are.
public struct SidebarHistory: Codable, Equatable, Sendable {
    /// Oldest first; the last is what Undo undoes.
    public var undo: [Step] = []
    /// What Undo undid, oldest first; the last is what Redo does again. Any
    /// new step clears it, as in a text editor.
    public var redo: [Step] = []

    /// How many steps are kept back.
    public static let limit = 30
    /// About how many bytes of steps are kept (`weight`): the oldest go
    /// first, and the last one always stays. Steps that removed or brought in
    /// thousands of links would otherwise make every edit slow.
    public static let sizeLimit = 4_000_000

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
    /// For one changed, both are without their rows, and `rows` holds those
    /// that changed. A step from a betterlink before that has no `rows`, and
    /// every row in both.
    public struct ProfileChange: Codable, Equatable, Sendable {
        public var id: UUID
        public var before: SidebarProfile?
        public var beforeIndex: Int?
        public var after: SidebarProfile?
        public var afterIndex: Int?
        public var rows: [RowChange]?

        /// With only the rows that changed.
        var slim: ProfileChange {
            guard rows == nil, let b = before, let a = after else { return self }
            var out = self
            out.rows = SidebarHistory.rowChanges(from: b, to: a)
            out.before?.favorites = []; out.before?.items = []
            out.after?.favorites = []; out.after?.items = []
            return out
        }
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

    /// Why a step can't be undone or done again: what it changed was changed
    /// since, on another Mac or by hand in sidebar.json.
    public struct Conflict: Error, LocalizedError, Equatable {
        public var label: String
        public var forward = false
        public var errorDescription: String? {
            let word = forward ? "redo" : "undo"
            return "Can't \(word) \(label): it was changed again since, on another Mac or in sidebar.json. Nothing was changed. The next \(word) passes it over."
        }
    }

    // MARK: Recording

    /// Adds a step: one that came after Undo leaves nothing to Redo.
    public mutating func push(_ step: Step) {
        undo.append(step)
        if undo.count > Self.limit { undo.removeFirst(undo.count - Self.limit) }
        for i in undo.indices { undo[i].profiles = undo[i].profiles?.map(\.slim) }
        var room = Self.sizeLimit, kept = 0
        for s in undo.reversed() {
            room -= s.weight
            if room < 0, kept > 0 { break }
            kept += 1
        }
        undo.removeFirst(undo.count - kept)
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

    /// The library with `step` undone (or done again, `forward`): the rows it
    /// changed as they were, and everything else as it is now. Throws
    /// `Conflict` when one of those is no longer as the step left it (or found
    /// it). Folders stay open or closed as they are now.
    public static func apply(_ step: Step, forward: Bool, to library: SidebarLibrary) throws -> SidebarLibrary {
        let conflict = Conflict(label: step.label, forward: forward)
        var lib = library
        /// The Sidebar Profiles brought back whole, and the browser profiles each changed one shows again.
        var back: Set<UUID> = [], shown: [(ref: ProfileRef, by: UUID)] = []
        for c in (step.profiles ?? []).map(\.slim) {
            let expect = forward ? c.before : c.after, put = forward ? c.after : c.before
            let putIndex = forward ? c.afterIndex : c.beforeIndex
            let i = lib.profiles.firstIndex { $0.id == c.id }
            switch (i, expect, put) {
            case (nil, nil, let p?):
                lib.profiles.insert(p, at: min(putIndex ?? lib.profiles.count, lib.profiles.count))
                back.insert(p.id)
            case (let i?, let was?, nil):
                guard lib.profiles[i].sameRows(as: was) else { throw conflict }
                lib.profiles.remove(at: i)
            case (let i?, let was?, let p?):
                var now = lib.profiles[i]
                func change<T: Equatable>(_ field: WritableKeyPath<SidebarProfile, T>) throws {
                    guard was[keyPath: field] != p[keyPath: field] else { return }
                    guard now[keyPath: field] == was[keyPath: field] else { throw conflict }
                    now[keyPath: field] = p[keyPath: field]
                }
                try change(\.name)
                try change(\.browserProfiles)
                try change(\.source)
                if was.look != p.look {
                    guard now.look == was.look else { throw conflict }
                    // No theme doesn't sync, so one taken away is the standard one, as a reset is.
                    now.theme = p.theme ?? .standard
                }
                guard let done = Self.put(c.rows ?? [], forward: forward, in: now) else { throw conflict }
                shown += done.browserProfiles.filter { !was.browserProfiles.contains($0) }.map { ($0, c.id) }
                lib.profiles[i] = done
            default: throw conflict
            }
        }
        // A browser profile shows one Sidebar Profile: another one chosen since
        // stays, and there is always one Sidebar Profile.
        for s in shown where lib.profiles.contains(where: { $0.id != s.by && $0.browserProfiles.contains(s.ref) }) { throw conflict }
        for i in lib.profiles.indices where back.contains(lib.profiles[i].id) {
            let others = Set(lib.profiles.filter { $0.id != lib.profiles[i].id }.flatMap(\.browserProfiles))
            lib.profiles[i].browserProfiles.removeAll { others.contains($0) }
        }
        guard !lib.profiles.isEmpty else { throw conflict }
        // A row that came back to one Sidebar Profile while it is in another since.
        let added = Set((step.profiles ?? []).flatMap { c in (c.slim.rows ?? []).filter { (forward ? $0.before : $0.after) == nil }.map(\.id) })
        if !added.isEmpty {
            var seen: Set<UUID> = []
            for id in lib.profiles.flatMap(\.allIDs) where added.contains(id) { guard seen.insert(id).inserted else { throw conflict } }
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

    private static func name(_ item: SidebarItem) -> String {
        switch item {
        case .folder(let f): return f.name
        case .link(let l): return l.title
        }
    }

    private static func describe(_ b: SidebarProfile, _ a: SidebarProfile) -> String {
        let tb = Table(b), ta = Table(a)
        let was = tb.items, now = ta.items
        let added = ta.order.filter { was[$0] == nil }, removed = Set(tb.order.filter { now[$0] == nil })
        func one(_ verb: String, _ ids: [UUID], _ rows: [UUID: SidebarItem]) -> String {
            named(verb, ids.compactMap { rows[$0] })
        }
        if !added.isEmpty, removed.isEmpty {
            if added.count == 1, case .folder? = now[added[0]] { return one("New Folder", added, now) }
            // Inside a new folder, the rows it was made with moved in.
            return one("Save", added, now)
        }
        if !removed.isEmpty, added.isEmpty {
            // What was inside a removed folder went with it.
            let roots = tb.order.filter { id in
                removed.contains(id) && !(tb.list[id].flatMap(UUID.init(uuidString:)).map { removed.contains($0) } ?? false)
            }
            return one("Remove", roots, was)
        }
        if !added.isEmpty { return "Sidebar Changes" }
        // The same rows: moved, or edited in place.
        let edited = ta.order.filter { id in was[id].map(bare) != now[id].map(bare) }
        let moved = movedIDs(tb, ta)
        if !moved.isEmpty, edited.isEmpty { return one("Move", moved, now) }
        if !edited.isEmpty, moved.isEmpty {
            if edited.count == 1, was[edited[0]].map(name) != now[edited[0]].map(name) { return one("Rename", edited, now) }
            return one("Change", edited, now)
        }
        if moved.isEmpty, edited.isEmpty {
            if b.name != a.name { return "Rename Sidebar Profile \(quoted(a.name))" }
            return "Change Sidebar Profile \(quoted(a.name))"
        }
        return "Sidebar Changes"
    }

    /// "Move “Docs”" or "Move 3 Items".
    public static func named(_ verb: String, _ items: [SidebarItem]) -> String {
        items.count == 1 ? "\(verb) \(quoted(name(items[0])))" : "\(verb) \(items.count) Items"
    }

    /// The longest subsequence of both lists (each id is in each list once).
    static func longestCommon(_ x: [UUID], _ y: [UUID]) -> [UUID] {
        let place = Dictionary(y.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        let shared = x.filter { place[$0] != nil }
        return longestRising(shared.map { place[$0]! }).map { shared[$0] }
    }

    /// The indexes of the longest run of `values` that only rises, in order.
    static func longestRising<T: Comparable>(_ values: [T]) -> [Int] {
        // ends[n]: where the run of n + 1 with the lowest last value ends.
        var ends: [Int] = [], before = Array(repeating: -1, count: values.count)
        for (i, v) in values.enumerated() {
            var lo = 0, hi = ends.count
            while lo < hi { let mid = (lo + hi) / 2; if values[ends[mid]] < v { lo = mid + 1 } else { hi = mid } }
            if lo > 0 { before[i] = ends[lo - 1] }
            if lo == ends.count { ends.append(i) } else { ends[lo] = i }
        }
        var out: [Int] = [], at = ends.last ?? -1
        while at >= 0 { out.append(at); at = before[at] }
        return out.reversed()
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
}

// MARK: - On disk

extension SidebarStore {
    /// sidebar-history.json, beside sidebar.json.
    public var historyFile: URL { file.deletingLastPathComponent().appendingPathComponent("sidebar-history.json") }

    /// The history as saved; none when there is no file or it can't be read
    /// (a history is worth less than refusing every edit for it). Decoded
    /// only when the file changed since this process last read or wrote it
    /// (`HistoryCache`): a step that removed or brought in thousands of links
    /// holds them all, so the file can run to megabytes, and each undoable
    /// edit used to decode it twice, once to add the step and once more when the folder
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

    /// Refuses a change that puts more folders inside each other than
    /// `SidebarProfile.maxNesting`, which the file couldn't hold much longer.
    private func checkNesting(_ before: SidebarLibrary, _ after: SidebarLibrary) throws {
        func deepest(_ l: SidebarLibrary) -> Int { l.profiles.map(\.nesting).max() ?? 0 }
        let now = deepest(after)
        guard now > SidebarProfile.maxNesting, now > deepest(before) else { return }
        throw ConfigError.unsafeFile("Folders go \(SidebarProfile.maxNesting) deep at most. Put this higher up.")
    }

    /// `update` that is a step to undo: what it changed (beyond which folders
    /// are open) is recorded, named `label` (asked for once the change is
    /// made) or after what changed.
    @discardableResult
    public func update(recording label: @autoclosure () -> String?, _ change: (inout SidebarLibrary) throws -> Void) throws -> SidebarLibrary {
        try locked {
            let before = try load()
            var lib = before
            try change(&lib)
            try checkNesting(before, lib)
            try SettingsFile.write(lib, to: file, what: "sidebar.json", versioned: true)
            var h = history()
            let had = h
            h.record(from: before, to: lib, label: label())
            if h != had { try? writeHistory(h) }
            return lib
        }
    }

    /// `change` (the app's save) that is a step to undo, as `update(recording:)`.
    public func change(recording label: @autoclosure () -> String?, _ change: (inout SidebarLibrary) throws -> Void) throws -> Saved {
        try locked {
            let was = FileSignature.of(file)
            let before = try load()
            var lib = before
            try change(&lib)
            try checkNesting(before, lib)
            try SettingsFile.write(lib, to: file, what: "sidebar.json", versioned: true)
            var h = history()
            let had = h
            h.record(from: before, to: lib, label: label())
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
        /// Tabs to open again (or close again). The step stays where it is:
        /// the caller does that, then says so with `turned(_:forward:)`, and
        /// `reopened(_:in:)` after an undo.
        case tabs(SidebarHistory.Step)
    }

    /// Undoes the last step (`forward`: does again the last undone). A step
    /// that can no longer be undone throws `Conflict` and leaves the history,
    /// so the steps before it can still be. `allowed` may refuse the library
    /// it would leave (Pro).
    public func turn(forward: Bool, allowed: (SidebarLibrary, SidebarLibrary) throws -> Void = { _, _ in }) throws -> Turn {
        try locked {
            var h = history()
            guard let step = forward ? h.redo.last : h.undo.last else { return .none }
            guard step.profiles != nil else { return .tabs(step) }
            if forward { h.redo.removeLast() } else { h.undo.removeLast() }
            let was = FileSignature.of(file)
            let now = try load()
            let next: SidebarLibrary
            do {
                next = try SidebarHistory.apply(step, forward: forward, to: now)
            } catch let c as SidebarHistory.Conflict {
                try writeHistory(h)
                throw c
            }
            if forward { h.undo.append(step) } else { h.redo.append(step) }
            try allowed(now, next)
            try SettingsFile.write(next, to: file, what: "sidebar.json", versioned: true)
            try writeHistory(h)
            return .library(step, next, Saved(library: next, before: was, after: FileSignature.of(file), wrote: true, onlyOpenFolders: false))
        }
    }

    /// The closed tabs of `step` are open again (`forward`: closed again),
    /// or on their way: it is the next to redo (or undo) now.
    public func turned(_ step: UUID, forward: Bool) throws {
        try locked {
            var h = history()
            if forward {
                guard let i = h.redo.lastIndex(where: { $0.id == step }) else { return }
                h.undo.append(h.redo.remove(at: i))
            } else {
                guard let i = h.undo.lastIndex(where: { $0.id == step }) else { return }
                h.redo.append(h.undo.remove(at: i))
            }
            try writeHistory(h)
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
    /// are open, in the site icons learned from open tabs, and in the notes
    /// for sync that an icon or color was taken away here (`iconRemoved` and
    /// its like), which sync leaves out of the library it writes back.
    func sameRows(as other: SidebarProfile) -> Bool {
        func bare(_ p: SidebarProfile) -> SidebarProfile {
            var p = p
            p.theme = p.look
            p.mapLooks({ $0.iconRemoved = nil; $0.colorRemoved = nil }, { $0.markRemoved = nil; $0.icon = nil })
            return p
        }
        return bare(self).sameApartFromOpenFolders(as: bare(other))
    }
}

extension SidebarHistory.Step {
    /// About how many bytes it takes in the file.
    var weight: Int {
        func of(_ items: [SidebarItem]) -> Int {
            items.reduce(0) { sum, item in
                switch item {
                case .link(let l): return sum + 150 + l.title.utf8.count + l.url.utf8.count + (l.icon?.utf8.count ?? 0)
                case .folder(let f): return sum + 150 + f.name.utf8.count + of(f.items)
                }
            }
        }
        func of(_ p: SidebarProfile?) -> Int { p.map { 200 + of($0.items) + of($0.favorites.map { .link($0) }) } ?? 0 }
        func of(_ r: SidebarHistory.RowState?) -> Int { r.map { 150 + of([$0.item]) } ?? 0 }
        return (profiles ?? []).reduce(0) { $0 + of($1.before) + of($1.after) + ($1.rows ?? []).reduce(0) { $0 + of($1.before) + of($1.after) } }
            + (tabs?.tabs ?? []).reduce(0) { $0 + 50 + $1.url.utf8.count + $1.title.utf8.count }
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
