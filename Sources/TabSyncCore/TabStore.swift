import Foundation

public struct BrowserWindow: Equatable, Identifiable, Sendable {
    public var id: Int
    public var focused: Bool
    public var incognito: Bool
    public var tabIds: [Int]
    /// Where it is on screen, when the extension reports it.
    public var bounds: WindowBounds?
    /// The browser's own word for what it is: "normal", "popup" or "app"
    /// (`chrome.windows`). Nil from an extension older than 0.3.2.
    public var type: String?

    /// A normal window, the only kind that has a sidebar (`WindowWord`). One
    /// the extension gave no type for counts as normal.
    public var isNormal: Bool { type == nil || type == "normal" }
}

/// The app's mirror of one browser's tabs. It is a pure reducer: feed it the
/// extension's messages in order and it holds exactly the browser's state.
/// Order inside a window is kept as an id list, and each tab's own index in
/// the browser beside it (`places`): Zen keeps an empty tab of its own under
/// the pinned ones, which takes an index and is never listed, so a tab's index
/// there is not its position in the list. Events are read by index, and a
/// move is sent as one (`wire`).
public struct TabStore: Equatable, Sendable {
    public private(set) var windows: [Int: BrowserWindow] = [:]
    public private(set) var windowOrder: [Int] = []
    public private(set) var tabs: [Int: Tab] = [:]
    /// Every window's tab groups, by id (extension 0.4 and later).
    public private(set) var groups: [Int: TabGroup] = [:]
    /// Each tab's index in the browser, by tab id: its position in the list,
    /// plus the tabs before it that the browser counts and doesn't list.
    private var places: [Int: Int] = [:]
    public private(set) var lastSeq: Int = 0
    public private(set) var hasSnapshot = false
    /// Tabs the browser sent updates of and didn't list when asked: those of
    /// a Zen workspace that isn't in front.
    private var unlisted: Set<Int> = []
    /// Whether the browser has said where a window moved to (a `windowBounds`
    /// event). Dia never does (1.58, read on Nick's laptop: no event when a
    /// window was dragged or resized), so where its windows are is known only
    /// from a snapshot, which is asked for when one comes to rest
    /// (`PlaceRefresh`).
    public private(set) var tellsMoves = false

    public init() {}

    public enum Outcome: Equatable {
        case applied
        case ignored
        /// A sequence gap (a dropped message), or a tab the list should have
        /// and doesn't: the caller should ask for a snapshot.
        case needsSnapshot
    }

    @discardableResult
    public mutating func apply(_ m: Inbound) -> Outcome {
        switch m.type {
        case "snapshot":
            loadSnapshot(m.windows ?? [])
            unlisted.subtract(tabs.keys)
            groups = Dictionary((m.groups ?? []).map { ($0.id, $0) }, uniquingKeysWith: { _, b in b })
            lastSeq = m.seq ?? 0
            hasSnapshot = true
            return .applied
        case "event":
            guard hasSnapshot else { return .ignored } // the snapshot that follows covers it
            if let s = m.seq {
                if s <= lastSeq { return .ignored }       // already folded into a later snapshot
                if s != lastSeq + 1 { lastSeq = s; return .needsSnapshot }
                lastSeq = s
            }
            return applyEvent(m) ? .applied : .needsSnapshot
        default:
            return .ignored
        }
    }

    /// Title changes read together (`SyncHub`): `updates` holds each tab's
    /// newest, in the order they came, standing for every message through
    /// `seq`. A tab update replaces the tab whole, keeping only an icon the
    /// store already has, and a title alone changing leaves the browser's
    /// icon address as it was, so the newest alone leaves the store as all
    /// of them in order would.
    public mutating func applyTitles(_ updates: [Inbound], through seq: Int) {
        for m in updates { applyEvent(m) }
        lastSeq = seq
    }

    public struct WindowEntry: Identifiable, Sendable {
        public var window: BrowserWindow
        public var tabs: [Tab]
        /// The window's tab groups, by id: the ones its tabs are in.
        public var groups: [Int: TabGroup] = [:]
        public var id: Int { window.id }
    }

    /// Windows in display order, each with its tabs in tab-strip order.
    public var orderedWindows: [WindowEntry] { windowOrder.compactMap(entry) }

    /// One window with its tabs in tab-strip order.
    public func entry(_ windowId: Int) -> WindowEntry? {
        guard let w = windows[windowId] else { return nil }
        let list = w.tabIds.enumerated().compactMap { i, id -> Tab? in
            guard var t = tabs[id] else { return nil }
            t.index = i
            return t
        }
        var inUse: [Int: TabGroup] = [:]
        for t in list where t.groupId != TabGroup.none { inUse[t.groupId] = groups[t.groupId] }
        return WindowEntry(window: w, tabs: list, groups: inUse)
    }

    public var tabCount: Int { tabs.count }

    /// A command as the browser takes it. The app moves a tab to a position in
    /// the list; the browser is told the index there. A pinned tab goes right
    /// behind the one before it and any other right before the one after it,
    /// so neither crosses the end of the pinned ones.
    public func wire(_ cmd: Command) -> Command {
        guard cmd.op == Command.Op.move.rawValue, let to = cmd.index, to >= 0, let id = cmd.tabId, let tab = tabs[id],
              let ids = windows[cmd.windowId ?? tab.windowId]?.tabIds else { return cmd }
        let from = ids.contains(id) ? places[id] : nil
        let others = ids.filter { $0 != id }.map { other -> Int in
            let at = places[other] ?? 0
            return from.map { at > $0 } == true ? at - 1 : at
        }
        var out = cmd
        if to >= others.count {
            out.index = others.last.map { $0 + 1 + to - others.count } ?? to
        } else if tab.pinned {
            out.index = to == 0 ? 0 : others[to - 1] + 1
        } else {
            out.index = others[to]
        }
        return out
    }

    // MARK: - internals

    /// A tab still at the address it had keeps the inline icon the store
    /// has: the snapshot carries only the browser's icon address, and a check
    /// (`Command.refresh`) sends no icons after it.
    private mutating func loadSnapshot(_ wins: [SnapshotWindow]) {
        let before = tabs
        windows = [:]; windowOrder = []; tabs = [:]; places = [:]
        for w in wins {
            let sorted = w.tabs.sorted { $0.index < $1.index }
            windows[w.id] = BrowserWindow(id: w.id, focused: w.focused, incognito: w.incognito ?? false, tabIds: sorted.map(\.id),
                                          bounds: w.bounds, type: w.windowType)
            windowOrder.append(w.id)
            var next = 0
            for var t in sorted {
                places[t.id] = max(t.index, next)
                next = places[t.id]! + 1
                if let old = before[t.id], old.url == t.url, old.favIconUrl.hasPrefix("data:"), !t.favIconUrl.hasPrefix("data:") {
                    t.favIconUrl = old.favIconUrl
                }
                tabs[t.id] = t
            }
        }
    }

    private mutating func ensureWindow(_ id: Int) {
        if windows[id] == nil {
            windows[id] = BrowserWindow(id: id, focused: false, incognito: false, tabIds: [])
            windowOrder.append(id)
        }
    }

    /// Puts a tab at the browser's `index` in a window: before the first tab
    /// at that index or later, which all make room for it.
    private mutating func insert(_ tabId: Int, window wid: Int, at index: Int) {
        ensureWindow(wid)
        if windows[wid]!.tabIds.contains(tabId) { unlink(tabId, window: wid) }
        let ids = windows[wid]!.tabIds
        let at = ids.firstIndex { places[$0] ?? 0 >= index } ?? ids.count
        for id in ids[at...] { places[id, default: 0] += 1 }
        let end = ids.last.flatMap { places[$0] }.map { $0 + 1 } ?? 0
        places[tabId] = index == Int.max ? end : max(0, index)
        windows[wid]!.tabIds.insert(tabId, at: at)
        tabs[tabId]?.windowId = wid
    }

    /// Takes a tab out of its window's list; the ones after it move up.
    private mutating func unlink(_ tabId: Int, window wid: Int?) {
        let from = wid.flatMap { windows[$0] == nil ? nil : [$0] } ?? Array(windows.keys)
        for k in from {
            guard let i = windows[k]!.tabIds.firstIndex(of: tabId) else { continue }
            windows[k]!.tabIds.remove(at: i)
            for id in windows[k]!.tabIds[i...] { places[id, default: 0] -= 1 }
            places[tabId] = nil
        }
    }

    private mutating func setActive(_ tabId: Int, window wid: Int) {
        for id in windows[wid]?.tabIds ?? [] { tabs[id]?.active = (id == tabId) }
    }

    /// False when the event names a tab that should be in the list and isn't.
    @discardableResult
    private mutating func applyEvent(_ m: Inbound) -> Bool {
        switch m.kind {
        case "tabCreated":
            guard let t = m.tab, t.id >= 0 else { return true }
            unlisted.remove(t.id)
            tabs[t.id] = t
            insert(t.id, window: t.windowId, at: t.index)
            if t.active { setActive(t.id, window: t.windowId) }
        case "tabFavicon":
            guard let id = m.tabId, let icon = m.favicon else { return true }
            tabs[id]?.favIconUrl = icon
        case "tabUpdated":
            // Firefox gives a tab it doesn't count the id -1 (Zen's empty one).
            guard var t = m.tab, t.id >= 0 else { return true }
            let known = tabs[t.id]
            // Every tab comes in a snapshot or with its own event. One that
            // didn't is in a Zen workspace that isn't in front, or the list is
            // behind: asked for once, never put in by its index, which counts
            // that other workspace's tabs.
            if known == nil, windows[t.windowId]?.tabIds.contains(t.id) != true { return !unlisted.insert(t.id).inserted }
            // Keep the inline icon we already have until a new one arrives. A
            // page that swaps its icon at the same address names only the new
            // icon's address here; the picture follows as a tabFavicon.
            if let old = tabs[t.id], old.favIconUrl.hasPrefix("data:") {
                let swapped = (m.changes ?? []).contains("favIconUrl")
                let pictureToCome = old.url == t.url && !t.favIconUrl.isEmpty && !t.favIconUrl.hasPrefix("data:")
                if !swapped || pictureToCome { t.favIconUrl = old.favIconUrl }
            }
            // The window is the one it is listed in: an update made while the
            // tab was between windows names another, or none (-1).
            if let known { t.windowId = known.windowId }
            tabs[t.id] = t
            if t.active { setActive(t.id, window: t.windowId) }
        case "tabRemoved":
            guard let id = m.tabId else { return true }
            unlink(id, window: m.windowId)
            tabs[id] = nil
            unlisted.remove(id)
        case "tabMoved":
            guard let id = m.tabId, let wid = m.windowId, let to = m.toIndex else { return true }
            insert(id, window: wid, at: to)
        case "tabActivated":
            guard let id = m.tabId, let wid = m.windowId else { return true }
            setActive(id, window: wid)
            return windows[wid]?.tabIds.contains(id) == true
        case "tabDetached":
            guard let id = m.tabId else { return true }
            unlink(id, window: m.windowId)
        case "tabAttached":
            guard let id = m.tabId, let wid = m.windowId else { return true }
            // It was showing in the window it left. The one it joins keeps
            // the tab it shows, until the browser says that changed
            // (Merge windows left several marked as showing).
            if windows[wid]?.tabIds.contains(where: { $0 != id && tabs[$0]?.active == true }) == true { tabs[id]?.active = false }
            insert(id, window: wid, at: m.toIndex ?? Int.max)
        case "tabReplaced":
            guard let added = m.tabId, let removed = m.removedTabId else { return true }
            var listedIn: Int?
            for (wid, w) in windows {
                if let i = w.tabIds.firstIndex(of: removed) { windows[wid]!.tabIds[i] = added; listedIn = wid }
            }
            // A snapshot that already shows the new tab keeps it when the
            // event carries none.
            var t = m.tab ?? tabs[removed] ?? tabs[added] ?? Tab(id: added, windowId: -1)
            t.id = added
            if let listedIn { t.windowId = listedIn }
            tabs[removed] = nil
            tabs[added] = t
            if let at = places.removeValue(forKey: removed) { places[added] = at }
        case "windowCreated":
            guard let wid = m.windowId else { return true }
            ensureWindow(wid)
            windows[wid]!.incognito = m.incognito ?? false
            windows[wid]!.type = m.windowType
            if let b = WindowBounds(left: m.left, top: m.top, width: m.width, height: m.height) { windows[wid]!.bounds = b }
        case "windowBounds":
            guard let wid = m.windowId, windows[wid] != nil,
                  let b = WindowBounds(left: m.left, top: m.top, width: m.width, height: m.height) else { return true }
            windows[wid]!.bounds = b
            tellsMoves = true
        case "groupUpdated":
            guard let g = m.group else { return true }
            groups[g.id] = g
        case "groupRemoved":
            guard let id = m.groupId else { return true }
            groups[id] = nil
        case "windowRemoved":
            guard let wid = m.windowId else { return true }
            for id in windows[wid]?.tabIds ?? [] { tabs[id] = nil; places[id] = nil }
            groups = groups.filter { $0.value.windowId != wid }
            windows[wid] = nil
            windowOrder.removeAll { $0 == wid }
        case "windowFocused":
            guard let wid = m.windowId else { return true }
            for k in windows.keys { windows[k]!.focused = (k == wid) }
        default:
            break
        }
        return true
    }
}
