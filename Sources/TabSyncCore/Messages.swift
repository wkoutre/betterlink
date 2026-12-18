import Foundation

/// One tab as the browser extension serializes it (extension/bridge.js `serializeTab`).
public struct Tab: Codable, Equatable, Identifiable, Sendable {
    public var id: Int
    public var windowId: Int
    public var index: Int
    public var title: String
    public var url: String
    public var favIconUrl: String
    public var active: Bool
    public var pinned: Bool
    public var audible: Bool
    /// Silenced by the person or the app (an extension older than 0.2 never says so).
    public var muted: Bool
    public var status: String
    /// The tab group it is in, or `TabGroup.none` (extension 0.4 and later;
    /// an older one never says, and its tabs are in none).
    public var groupId: Int

    /// Loading a page (Chrome's `status` "loading"; "complete" when done).
    public var isLoading: Bool { status == "loading" }

    public init(id: Int, windowId: Int, index: Int = 0, title: String = "", url: String = "",
                favIconUrl: String = "", active: Bool = false, pinned: Bool = false,
                audible: Bool = false, muted: Bool = false, status: String = "", groupId: Int = TabGroup.none) {
        self.id = id; self.windowId = windowId; self.index = index; self.title = title
        self.url = url; self.favIconUrl = favIconUrl; self.active = active; self.pinned = pinned
        self.audible = audible; self.muted = muted; self.status = status; self.groupId = groupId
    }

    /// Only the ids are required: a field an older or newer extension leaves
    /// out takes its default instead of dropping the whole message.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int.self, forKey: .id)
        windowId = try c.decode(Int.self, forKey: .windowId)
        index = try c.decodeIfPresent(Int.self, forKey: .index) ?? 0
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        url = try c.decodeIfPresent(String.self, forKey: .url) ?? ""
        favIconUrl = try c.decodeIfPresent(String.self, forKey: .favIconUrl) ?? ""
        active = try c.decodeIfPresent(Bool.self, forKey: .active) ?? false
        pinned = try c.decodeIfPresent(Bool.self, forKey: .pinned) ?? false
        audible = try c.decodeIfPresent(Bool.self, forKey: .audible) ?? false
        muted = try c.decodeIfPresent(Bool.self, forKey: .muted) ?? false
        status = try c.decodeIfPresent(String.self, forKey: .status) ?? ""
        groupId = try c.decodeIfPresent(Int.self, forKey: .groupId) ?? TabGroup.none
    }
}

/// One of a window's tab groups (`chrome.tabGroups`, extension 0.4 and
/// later): its name, its color and whether it is collapsed. Which tabs are
/// in it is each tab's `groupId`.
public struct TabGroup: Codable, Equatable, Identifiable, Sendable {
    /// Chrome's id for "in no group" (`chrome.tabGroups.TAB_GROUP_ID_NONE`).
    public static let none = -1
    /// The colors Chrome gives a group, in the order its menu lists them.
    public static let colors = ["grey", "blue", "red", "yellow", "green", "pink", "purple", "cyan", "orange"]

    /// The color Chrome paints a group of `color` in, as 0xRRGGBB (its light
    /// theme's). An unknown name is grey.
    public static func rgb(_ color: String) -> UInt32 {
        switch color {
        case "blue": return 0x1A73E8
        case "red": return 0xD93025
        case "yellow": return 0xF9AB00
        case "green": return 0x1E8E3E
        case "pink": return 0xD01884
        case "purple": return 0x9334E6
        case "cyan": return 0x007B83
        case "orange": return 0xFA903E
        default: return 0x5F6368
        }
    }

    public var id: Int
    public var windowId: Int
    public var title: String
    /// One of `colors`.
    public var color: String
    public var collapsed: Bool

    public init(id: Int, windowId: Int, title: String = "", color: String = "grey", collapsed: Bool = false) {
        self.id = id; self.windowId = windowId; self.title = title; self.color = color; self.collapsed = collapsed
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int.self, forKey: .id)
        windowId = try c.decode(Int.self, forKey: .windowId)
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        color = try c.decodeIfPresent(String.self, forKey: .color) ?? "grey"
        collapsed = try c.decodeIfPresent(Bool.self, forKey: .collapsed) ?? false
    }
}

public struct SnapshotWindow: Codable, Equatable, Sendable {
    public var id: Int
    public var focused: Bool
    public var incognito: Bool?
    /// "normal", "popup" or "app" (extension 0.3.2 and later).
    public var windowType: String?
    public var tabs: [Tab]
    public var left: Double?
    public var top: Double?
    public var width: Double?
    public var height: Double?

    public init(id: Int, focused: Bool, incognito: Bool? = nil, windowType: String? = nil, tabs: [Tab],
                left: Double? = nil, top: Double? = nil, width: Double? = nil, height: Double? = nil) {
        self.id = id; self.focused = focused; self.incognito = incognito; self.windowType = windowType; self.tabs = tabs
        self.left = left; self.top = top; self.width = width; self.height = height
    }

    public var bounds: WindowBounds? { WindowBounds(left: left, top: top, width: width, height: height) }
}

/// A browser window's frame in screen points, top-left origin: the browser's
/// `chrome.windows` bounds, which use the same space as macOS Accessibility.
public struct WindowBounds: Equatable, Sendable {
    public var left, top, width, height: Double

    public init(left: Double, top: Double, width: Double, height: Double) {
        self.left = left; self.top = top; self.width = width; self.height = height
    }

    init?(left: Double?, top: Double?, width: Double?, height: Double?) {
        guard let left, let top, let width, let height else { return nil }
        self.init(left: left, top: top, width: width, height: height)
    }

    /// How far apart two frames are: the sum of their edges' distances.
    public func distance(to o: WindowBounds) -> Double {
        abs(left - o.left) + abs(top - o.top) + abs(left + width - o.left - o.width) + abs(top + height - o.top - o.height)
    }
}

/// Everything the extension (or the host) can send to the app. One flat shape
/// keyed by `type` / `kind`, so decoding never fails on a new optional field.
public struct Inbound: Codable, Sendable {
    public var type: String              // hello | snapshot | event | ack | host
    public var kind: String?             // for type == event
    public var seq: Int?
    public var t: Double?                // browser clock, ms since epoch
    public var tab: Tab?
    public var tabId: Int?
    public var removedTabId: Int?
    public var windowId: Int?
    public var fromIndex: Int?
    public var toIndex: Int?
    public var isWindowClosing: Bool?
    public var focused: Bool?
    public var incognito: Bool?
    /// windowCreated: "normal", "popup" or "app" (`type` is the message's own).
    public var windowType: String?
    public var windows: [SnapshotWindow]?
    /// snapshot: every window's tab groups (extension 0.4 and later).
    public var groups: [TabGroup]?
    /// groupUpdated: the group as it is now.
    public var group: TabGroup?
    /// groupRemoved: the group gone; ack of `group`: the group the tabs went into.
    public var groupId: Int?
    // windowCreated / windowBounds
    public var left: Double?
    public var top: Double?
    public var width: Double?
    public var height: Double?
    /// hello: a random id the extension keeps in this browser profile's storage.
    public var instance: String?
    public var changes: [String]?
    /// tabFavicon: the icon as a data: URL.
    public var favicon: String?
    /// preview (0.8): a picture of the tab's page as a JPEG data: URL, for
    /// the tab switcher (`tabId` names the tab). Not an event: it changes
    /// nothing in the lists, so the hub hands it only to its listener.
    public var image: String?
    // hello
    public var protocolVersion: Int?
    public var extensionVersion: String?
    /// hello: the commands this copy of the extension runs (0.2 and later).
    public var ops: [String]?
    public var userAgent: String?
    public var brands: [String]?
    /// hello: the Command Bar's browser actions this copy runs (0.6 and later, `Command.act`).
    public var acts: [String]?
    /// ack of `act`: what the action read (its shape is the action's).
    public var result: JSONValue?
    // ack (`tabId`: the tab an open or duplicate made)
    public var id: String?
    public var ok: Bool?
    public var error: String?
    /// stalled (0.7): the browser call a snapshot has waited on longer than
    /// the extension's `STALL_MS` (`windows.getAll`, `tabGroups.query`),
    /// since when (browser clock, ms), and whether it has answered since.
    public var step: String?
    public var since: Double?
    public var answered: Bool?
    /// ack of `ping`: every browser call the copy still waits on.
    public var waitingOn: [BrowserCall]?
    // host
    public var browser: String?
    public var pid: Int?
    /// The browser process that launched the host (matches NSRunningApplication.processIdentifier).
    public var browserPid: Int?

    enum CodingKeys: String, CodingKey {
        case type, kind, seq, t, tab, tabId, removedTabId, windowId, fromIndex, toIndex,
             isWindowClosing, focused, incognito, windowType, windows, groups, group, groupId, left, top, width, height, instance, changes, favicon, image, ops, userAgent, brands, acts, result, id, ok, error, browser, pid, browserPid, step, since, answered, waitingOn
        case protocolVersion = "protocol"
        case extensionVersion = "extension"
    }

    public init(type: String) { self.type = type }
}

/// A browser call a copy of the extension waits on (0.7): which, and since
/// when on the browser's clock (ms since 1970).
public struct BrowserCall: Codable, Equatable, Sendable {
    public var step: String
    public var since: Double
    public init(step: String, since: Double) { self.step = step; self.since = since }
}

/// A command from the app to the browser.
public struct Command: Codable, Equatable, Sendable {
    public var type = "cmd"
    public var id: String
    /// One of `Command.Op`.
    public var op: String
    public var url: String?
    public var tabId: Int?
    public var tabIds: [Int]?
    public var windowId: Int?
    /// move: where the tab goes in its window's tab order.
    public var index: Int?
    public var muted: Bool?
    public var focus: Bool?
    /// open: false opens the tab behind the one you are on (a middle-click on
    /// a saved link, #45). Every extension version honors it.
    public var active: Bool?
    /// snapshot: false leaves the icons out (`refresh()`). An extension
    /// before 0.3.4 sends them anyway.
    public var icons: Bool?
    /// group, updateGroup: the tab group.
    public var groupId: Int?
    /// group (a new one), updateGroup: its name, color (`TabGroup.colors`) and whether it is collapsed.
    public var title: String?
    public var color: String?
    public var collapsed: Bool?
    /// setBounds: the window's frame, in points from the top left of the
    /// main display (Accessibility's coordinates, and chrome.windows').
    public var left: Double?
    public var top: Double?
    public var width: Double?
    public var height: Double?
    /// act: which of the Command Bar's browser actions (acts.js), and what it takes.
    public var action: String?
    public var args: JSONValue?
    public var t: Double

    /// Every command. The first four are the ones every extension runs; the
    /// rest arrived with extension 0.2, which lists what it runs in its hello.
    /// `reloadSelf` arrived with 0.3, the group commands with 0.4 (only in a
    /// browser that has tab groups), `setBounds` with 0.5.
    public enum Op: String, CaseIterable, Sendable {
        case snapshot, open, close, activate
        case move, mute, duplicate, reload, navigate, closeMany, newWindow
        case reloadSelf
        case group, ungroup, updateGroup
        case setBounds
        /// The Command Bar's browser actions (0.6): pin, zoom, bookmarks, history…
        case act
        /// Answered at once, ahead of a snapshot the browser hasn't answered
        /// (0.7): the copy is running, and which browser calls it waits on
        /// (`Inbound.waitingOn`).
        case ping
        /// Pictures the tab in front of a window for the tab switcher (0.8,
        /// only where the browser can): the picture comes as a `preview`.
        case capture

        /// What an extension that sends no list (0.1) runs.
        public static let original: Set<String> = [Op.snapshot, .open, .close, .activate].reduce(into: []) { $0.insert($1.rawValue) }
    }

    init(_ op: Op, url: String? = nil, tabId: Int? = nil, tabIds: [Int]? = nil, windowId: Int? = nil,
         index: Int? = nil, muted: Bool? = nil, focus: Bool? = nil) {
        id = UUID().uuidString; self.op = op.rawValue; self.url = url; self.tabId = tabId; self.tabIds = tabIds
        self.windowId = windowId; self.index = index; self.muted = muted; self.focus = focus; t = nowMs()
    }

    public static func open(_ url: String, windowId: Int? = nil) -> Command {
        Command(.open, url: url, windowId: windowId, focus: true)
    }

    /// Opens a tab behind the one you are on, leaving the browser window where
    /// it is among the windows.
    public static func openInBackground(_ url: String, windowId: Int? = nil) -> Command {
        var c = Command(.open, url: url, windowId: windowId, focus: false)
        c.active = false
        return c
    }
    public static func close(_ tabId: Int) -> Command { Command(.close, tabId: tabId) }
    public static func activate(_ tabId: Int) -> Command { Command(.activate, tabId: tabId, focus: true) }
    public static func snapshot() -> Command { Command(.snapshot) }
    /// A fresh picture of the tab in front of `windowId` (0.8): the tab
    /// switcher is opening there.
    public static func capture(windowId: Int) -> Command { Command(.capture, windowId: windowId) }
    /// Whether a copy is running and what it waits on the browser for (0.7).
    public static func ping() -> Command { Command(.ping) }
    /// A snapshot to check a list the app already has (`RefreshPacer`): the
    /// tabs and windows only. The store keeps each tab's icon while its
    /// address stays the same, so nothing is fetched again.
    public static func refresh() -> Command {
        var c = Command(.snapshot)
        c.icons = false
        return c
    }
    /// One of the Command Bar's browser actions (`BrowserSession.acts`).
    public static func act(_ action: String, _ args: [String: JSONValue] = [:]) -> Command {
        var c = Command(.act)
        c.action = action
        c.args = .object(args)
        return c
    }
    /// Moves a tab to `index` in its window, or in `windowId` when given.
    public static func move(_ tabId: Int, to index: Int, windowId: Int? = nil) -> Command {
        Command(.move, tabId: tabId, windowId: windowId, index: index)
    }
    public static func mute(_ tabId: Int, _ muted: Bool) -> Command { Command(.mute, tabId: tabId, muted: muted) }
    public static func duplicate(_ tabId: Int) -> Command { Command(.duplicate, tabId: tabId) }
    public static func reload(_ tabId: Int) -> Command { Command(.reload, tabId: tabId) }
    /// Sends a tab to `url` and shows it.
    public static func navigate(_ tabId: Int, to url: String) -> Command {
        Command(.navigate, url: url, tabId: tabId, focus: true)
    }
    public static func close(_ tabIds: [Int]) -> Command { Command(.closeMany, tabIds: tabIds) }
    /// Moves a tab out of its window into a new one of its own.
    public static func newWindow(with tabId: Int) -> Command { Command(.newWindow, tabId: tabId) }
    /// Asks the extension to restart from its files on disk. It does only when
    /// they are another version than the one running (see `ExtensionCopy`).
    public static func reloadSelf() -> Command { Command(.reloadSelf) }
    /// Puts tabs in tab group `groupId`, or in a new group (named `title`, in
    /// `color`, when given). The ack names the group.
    public static func group(_ tabIds: [Int], into groupId: Int? = nil, title: String? = nil, color: String? = nil) -> Command {
        var c = Command(.group, tabIds: tabIds)
        c.groupId = groupId; c.title = title; c.color = color
        return c
    }
    /// Moves and sizes window `windowId` to `frame` in one call
    /// (`chrome.windows.update`): where Accessibility takes a position and a
    /// size apart, this lands as one frame.
    public static func setBounds(windowId: Int, frame: WindowBounds) -> Command {
        var c = Command(.setBounds, windowId: windowId)
        c.left = frame.left; c.top = frame.top; c.width = frame.width; c.height = frame.height
        return c
    }
    /// Takes tabs out of their groups. A group left empty goes away.
    public static func ungroup(_ tabIds: [Int]) -> Command { Command(.ungroup, tabIds: tabIds) }
    /// Renames, recolors, collapses or expands a tab group: only what is given changes.
    public static func updateGroup(_ groupId: Int, title: String? = nil, color: String? = nil, collapsed: Bool? = nil) -> Command {
        var c = Command(.updateGroup)
        c.groupId = groupId; c.title = title; c.color = color; c.collapsed = collapsed
        return c
    }
}

public func nowMs() -> Double { Date().timeIntervalSince1970 * 1000 }
