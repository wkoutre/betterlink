import Foundation

/// Which of a browser's own windows each window on screen is, so every window's
/// sidebar shows that window's tabs. Never a guess: a click in the sidebar
/// switches, closes and opens tabs, and doing that in another window than the
/// one beside it is worse than showing nothing.
///
/// Worked out at every look from what is known now: Accessibility (each
/// window's title, frame, and which has the focus), the extension (each browser
/// window's active tab's title, frame, and which has the focus), and the window
/// server (where every window of the browser is, on every Space, without
/// titles). Accessibility lists only the windows on a Space that is showing,
/// and a profile without the extension or an Incognito window is in no
/// session; the two sides' words arrive apart. So nothing is remembered as
/// settled. What is kept from the last look only bridges the moments the
/// sides are out of step:
///
/// 1. An entry is beside at most one window, and a window has at most one.
/// 2. A pairing is never kept, whatever made it, once title and frame both say
///    otherwise, or the title names another browser profile (Dia shows every
///    profile in one window at one frame, titled "<profile>: <tab>").
/// 3. The focus counts only once it has held: the same window and the same
///    browser window focused at two looks `moment` apart (the caller looks
///    again then, `settlesAt`), and never against a title that says no (the
///    title is waited on for `patience` at most). Then it decides, between
///    look-alikes too, and what it paired is kept through later look-alikes,
///    for as long as it looks right or has not looked wrong for longer than
///    `patience`.
/// 4. A word on the focus that hasn't held changes nothing. Without the
///    focus, a pairing needs title and frame to match, nothing else that is
///    free to match as well, and every other window of the browser at that
///    place to have a browser window of its own reported there: a window
///    there with none could be the one meant. Windows that can't be told
///    apart show nothing.
/// 5. Being out of step blanks nothing: a pairing that title or frame still
///    supports stays through moves, new titles and a stale word on the focus.
public struct WindowPairing: Sendable {
    /// A browser window on this Mac, as Accessibility has it.
    public struct Window: Equatable, Sendable {
        public var id: Int
        public var pid: Int
        /// The browser's name, for a session whose process isn't known yet.
        public var app: String
        /// Accessibility coordinates.
        public var frame: WindowBounds?
        /// Chromium starts it with the active tab's title.
        public var title: String
        /// Whether it is its browser's focused window.
        public var focused: Bool
        /// Dia: the address of the tab the window shows, as Dia's AppleScript
        /// last said (`DiaWindows.Shown.tabURL`). Nil elsewhere, or before.
        public var shownURL: String?

        public init(id: Int, pid: Int, app: String, frame: WindowBounds?, title: String, focused: Bool = false, shownURL: String? = nil) {
            self.id = id; self.pid = pid; self.app = app; self.frame = frame; self.title = title; self.focused = focused
            self.shownURL = shownURL
        }
    }

    public struct Hit: Hashable, Sendable {
        public var session: String
        public var windowId: Int
        public init(session: String, windowId: Int) { self.session = session; self.windowId = windowId }
    }

    /// What the sidebar may show for a window.
    public enum Found: Equatable, Sendable {
        case window(Hit)
        /// No copy of the extension is connected for this browser.
        case notConnected
        /// The browser is connected, but this window is not one the extension
        /// reports (an Incognito window it isn't allowed in, or a window of a
        /// profile without the extension), or it can't be told from another.
        case unseen
        /// Not yet: a word on the focus is being given its moment to hold, or
        /// the title of the window it names is, for no longer than `patience`.
        case waiting
    }

    /// How long a word on the focus must hold before it counts: longer than
    /// the two sides' words on the focus are usually apart.
    public static let moment = 0.3
    /// How long what the focus paired may look wrong (its title or its frame
    /// saying no) and still be kept through look-alikes: longer than the
    /// browser's titles are ever behind (2 s, `PublishPacer`). A word on the
    /// focus that came later than `moment` can pair a look-alike; that lasts
    /// no longer than this once the two stop looking alike.
    public static let patience = 3.0

    private struct Pair {
        var hit: Hit
        /// The focus paired them, having held: look-alikes cast no doubt on it.
        var byFocus = false
        /// The title has agreed at some look. A pairing made on the frame
        /// alone, for want of a title, is let go when the title says otherwise.
        var titleSeen = false
        /// Since when its title or its frame has said no, without a break.
        var lapsedSince: Double?
    }
    /// What each window showed at the last look.
    private var pairs: [Int: Pair] = [:]
    private struct Focus: Sendable { var window: Int; var hit: Hit; var since: Double }
    /// The focus as both sides had it at the last look, by process.
    private var focus: [Int: Focus] = [:]
    /// When a word on the focus will have held, or what is waited on or kept
    /// meanwhile runs out: the caller looks again then.
    public private(set) var settlesAt: Double?

    /// Dia Spaces that aren't profiles (`namesSpace`): which sessions hold
    /// the Space's data, by process and Space name. Learned when Dia names a
    /// new tab for a window showing the Space (`Window.shownURL`): the
    /// sessions with a tab at that address. A Space runs on one profile's
    /// data, and only that profile's copy reports its tabs; Dia doesn't say
    /// which profile (MAC-MINI-16: Space "Closet AI" runs on "Profile 15",
    /// whose name in Local State is "UTILITY"), and its window, at the one
    /// frame Dia has, had stayed paired with Primary's window and listed
    /// Primary's tabs. Learned only from a fresh word: a page can change
    /// address after Dia last said, so the address isn't checked again.
    private var spaceOwners: [String: Owners] = [:]
    private struct Owners { var sessions: Set<String>; var from: String; var among: Set<String> }

    public init() {}

    /// Whether the Dia Space `window` shows is one no connected copy holds:
    /// its profile has no copy of the extension.
    public func showsNobodysSpace(_ window: Window, browserProfiles: Set<String>) -> Bool {
        guard let key = Self.spaceKey(window, browserProfiles: browserProfiles) else { return false }
        return spaceOwners[key]?.sessions.isEmpty == true
    }

    /// The key a window showing a Dia Space that isn't a profile is learned
    /// by: its process and the Space's name. Nil for anything else.
    private static func spaceKey(_ w: Window, browserProfiles: Set<String>) -> String? {
        guard let space = spaceName(w.title, app: w.app, browserProfiles: browserProfiles) else { return nil }
        return "\(w.pid)\u{1F}\(space)"
    }

    /// An address a page has in both Dia's word and the extension's: web
    /// pages and files. Dia's own pages are named otherwise on each side.
    static func isPageAddress(_ url: String) -> Bool {
        guard let colon = url.firstIndex(of: ":") else { return false }
        return ["http", "https", "file"].contains(url[..<colon].lowercased())
    }

    /// Learns which of `mine` hold the Space each of `group` shows, and gives
    /// each window showing such a Space its owners.
    private mutating func learnSpaces(_ group: [Window], mine: [BrowserSession], browserProfiles: Set<String>) -> [Int: Set<String>] {
        var owners: [Int: Set<String>] = [:]
        let ids = Set(mine.map(\.id))
        for w in group {
            guard let key = Self.spaceKey(w, browserProfiles: browserProfiles) else { continue }
            let url = w.shownURL ?? ""
            let was = spaceOwners[key]
            if Self.isPageAddress(url), was?.from != url || was?.among != ids {
                let holding = Set(mine.filter { s in s.store.orderedWindows.contains { $0.tabs.contains { $0.url == url } } }.map(\.id))
                // A copy that connected since keeps what it was learned to hold.
                let kept = was.map { $0.from == url ? holding : holding.union($0.sessions.intersection(ids)) } ?? holding
                spaceOwners[key] = Owners(sessions: kept, from: url, among: ids)
            }
            if let o = spaceOwners[key] { owners[w.id] = o.sessions }
        }
        return owners
    }

    /// The sessions a window of process `pid` can belong to: each browser
    /// profile is its own. One whose browser process isn't known yet is matched
    /// by the browser's name.
    public static func candidates(pid: Int, app: String, in sessions: [BrowserSession]) -> [BrowserSession] {
        let mine = sessions.filter { $0.browserPid == pid }
        return mine.isEmpty ? sessions.filter { $0.browser == app } : mine
    }

    /// A window as the window server lists it: every window of every process on
    /// every Space, with no titles (those would need Screen Recording).
    public struct ServerWindow: Equatable, Sendable {
        public var number: UInt32
        public var pid: Int
        public var layer: Int
        public var bounds: WindowBounds
        public init(number: UInt32, pid: Int, layer: Int, bounds: WindowBounds) {
            self.number = number; self.pid = pid; self.layer = layer; self.bounds = bounds
        }
    }

    /// The smallest a window can be, each way, and still be a browser window:
    /// the helper windows browsers keep at the standard layer are strips the
    /// height of the menu bar (30 pt), bubbles (under 90 pt high) and squares of
    /// 1 and 64 pt (read from Chrome and Dia), and a browser window can't be
    /// made narrower than about 500 pt or lower than about 300. A window
    /// between counts: counting one too many only blanks a sidebar.
    public static let smallest = 100.0

    /// Where each process's windows that aren't followed are, from the window
    /// server's list: only those that could be a browser window (the standard
    /// layer, not smaller than `smallest`).
    public static func unlisted(_ server: [ServerWindow], followed: Set<UInt32>) -> [Int: [WindowBounds]] {
        let could = server.filter { $0.layer == 0 && $0.bounds.width >= smallest && $0.bounds.height >= smallest && !followed.contains($0.number) }
        return Dictionary(grouping: could, by: \.pid).mapValues { $0.map(\.bounds) }
    }

    /// The followed window paired with the browser's window `hit`, if one
    /// is. When the extension says that browser window closed (its
    /// `windowRemoved`, or a tab removed with `isWindowClosing`), this is
    /// the window whose sidebar goes. The browser's word is the earliest
    /// definite one in Dia: Dia answers Accessibility nothing while it closes
    /// a window, and the window server lets the window go about 260 ms after
    /// its fade starts, while the extension's word reaches betterlink 20 to 42
    /// ms in (MAC-MINI-16, macOS 27.2.1, Dia 1.60.1, 2026-12-11). Only a
    /// pairing counts, never a look-alike (`Found.window`).
    public static func followed(pairedWith hit: Hit, in found: [Int: Found]) -> Int? {
        found.first { $0.value == .window(hit) }?.key
    }

    /// Every browser window the extension reports now. When it differs from
    /// the last, a window came or went on the browser's side: the caller
    /// counts the windows again and checks which sidebars are on screen.
    public static func reported(in sessions: [BrowserSession]) -> Set<Hit> {
        Set(sessions.flatMap { s in s.store.windows.keys.map { Hit(session: s.id, windowId: $0) } })
    }

    /// The followed windows (by number) the window server no longer has: those
    /// are closed, whatever Accessibility has or hasn't said. `server`: every
    /// window of their processes, at any layer and on any Space, so one that
    /// is minimized, hidden or on another Space is there; nil when the window
    /// server gave no list, which says nothing.
    public static func closed(_ followed: [UInt32], in server: [ServerWindow]?) -> [UInt32] {
        guard let server else { return [] }
        let alive = Set(server.map(\.number))
        return followed.filter { !alive.contains($0) }
    }

    /// The pairings the focus made, for the trace.
    public var byFocus: [Int: Hit] { pairs.filter(\.value.byFocus).mapValues(\.hit) }

    /// One look, at `now` (seconds on any steady clock): pairs `windows` (every
    /// one followed, whatever app is in front) with the browsers' own windows.
    /// `others`: by process, where its windows that aren't followed are
    /// (`unlisted`).
    ///
    /// `profileNames`: each session's browser profile name (by session id),
    /// where known. A window whose title names its profile (`namedProfile`)
    /// is never any other profile's window, whatever its frame says.
    ///
    /// `browserProfiles`: every profile name the session's browser has (by
    /// session id), where known. A Dia title naming none of them shows a Dia
    /// Space that runs on one profile's data (`namesOtherProfile`).
    public mutating func update(_ windows: [Window], others: [Int: [WindowBounds]], in sessions: [BrowserSession], now: Double,
                                profileNames: [String: String] = [:], browserProfiles: [String: Set<String>] = [:]) -> [Int: Found] {
        let groups = Dictionary(grouping: windows, by: \.pid)
        pairs = pairs.filter { p in windows.contains { $0.id == p.key } }
        focus = focus.filter { groups[$0.key] != nil }
        settlesAt = nil
        var found: [Int: Found] = [:]
        for (pid, group) in groups {
            let mine = Self.candidates(pid: pid, app: group[0].app, in: sessions)
            let names = Set(mine.compactMap { profileNames[$0.id] })
            let all = mine.reduce(into: Set<String>()) { $0.formUnion(browserProfiles[$1.id] ?? []) }
            let owners = learnSpaces(group, mine: mine, browserProfiles: all)
            let entries = mine.flatMap { s in
                s.store.orderedWindows.map {
                    Entry(hit: Hit(session: s.id, windowId: $0.id), window: $0.window, title: $0.tabs.first(where: \.active).map(Self.shownTitle) ?? "",
                          profile: profileNames[s.id], otherProfiles: names.subtracting([profileNames[s.id]].compactMap { $0 }),
                          browserProfiles: browserProfiles[s.id] ?? [], spaceOwners: owners)
                }
            }
            let waiting = pair(group, others: others[pid] ?? [], with: entries, pid: pid, now: now)
            for w in group {
                found[w.id] = mine.isEmpty ? .notConnected : pairs[w.id].map { .window($0.hit) } ?? (waiting ? .waiting : .unseen)
            }
        }
        return found
    }

    private struct Entry {
        var hit: Hit
        var window: BrowserWindow
        /// The active tab's.
        var title: String
        /// The name of the browser profile this window is in, when known.
        var profile: String?
        /// The names of the browser's other profiles that have a session.
        var otherProfiles: Set<String> = []
        /// Every profile name its browser has, when known.
        var browserProfiles: Set<String> = []
        /// By window: the sessions that hold the Dia Space it shows, where
        /// learned (`WindowPairing.learnSpaces`).
        var spaceOwners: [Int: Set<String>] = [:]

        /// The window's title names another browser profile than this one's
        /// (`WindowPairing.namesOtherProfile`): it is not this window,
        /// whatever else matches.
        func otherProfile(_ w: Window) -> Bool {
            // A Dia Space whose data this session doesn't hold.
            if let owners = spaceOwners[w.id], !owners.contains(hit.session) { return true }
            guard let profile else { return false }
            return WindowPairing.namesOtherProfile(w.title, app: w.app, profile: profile, others: otherProfiles, tab: title,
                                                   browserProfiles: browserProfiles)
        }
        /// Nil when there is no title to compare (a page still loading).
        func titles(_ w: Window) -> Bool? {
            if otherProfile(w) { return false }
            return w.title.isEmpty || title.isEmpty ? nil : WindowPairing.titled(w.title, by: title)
        }
        func isAt(_ w: Window) -> Bool? {
            guard let f = w.frame, let b = window.bounds else { return nil }
            return b.distance(to: f) <= tolerance
        }
        /// Both the title and the frame say it is this window.
        func matches(_ w: Window) -> Bool { isAt(w) == true && titles(w) == true }
        /// Both the title and the frame say it is another window, or the
        /// title names another profile: Dia shows every profile in one
        /// window, at one frame, so there the frame never says no.
        func isNot(_ w: Window) -> Bool { otherProfile(w) || (titles(w) == false && isAt(w) == false) }
    }
    private static let tolerance = 40.0

    /// Whether a window titled `window` (Accessibility's) shows a tab titled
    /// `tab`. Chrome starts the window's title with the tab's and adds after
    /// it ("Inbox - Google Chrome - Work"). Dia puts the profile's name first
    /// and cuts the tab's title to its first 15 characters and "…"
    /// ("Primary: Longest word in…", Dia 1.58). So the tab's title starts
    /// the window's, or what follows the window's first ": "; or that part
    /// ends in "…" and what comes before it starts the tab's title.
    public static func titled(_ window: String, by tab: String) -> Bool {
        if window.hasPrefix(tab) { return true }
        guard let colon = window.range(of: ": ") else { return false }
        let shown = window[colon.upperBound...]
        if shown.hasPrefix(tab) { return true }
        guard shown.hasSuffix("…") else { return false }
        let stem = shown.dropLast()
        return !stem.isEmpty && tab.hasPrefix(stem)
    }

    /// Whether a window titled `window` (Accessibility's) of the browser named
    /// `app` says it belongs to another browser profile than `profile`. Dia
    /// shows all its profiles in one window, switching in place at the same
    /// frame, and always starts the title with the profile shown and ": "
    /// ("Uniswap: Figma: The coll…", Dia 1.58 to 1.60): so a Dia title not
    /// starting with "<profile>: " is another profile's, including one
    /// without the extension. Elsewhere (Chrome starts the title with the
    /// tab's) only a title starting with the name of another profile that
    /// has a session (`others`) and ": " says so, and not when the active
    /// tab's own title (`tab`) starts the window's.
    /// An empty title says nothing.
    ///
    /// Dia's Spaces: several Spaces can run on one profile's data (Dia 1.61,
    /// "Montclair Pod" on Primary's `Default`, MAC-MINI-24, 2026-12-16). Dia
    /// lists them with its profiles and titles the window "<Space>: <tab>",
    /// but the profile's copy of the extension reports their tabs in its own
    /// window. So when every profile name the browser has is known
    /// (`browserProfiles`, from its Local State) and the title names none of
    /// them, the title names no other profile: the tab's title decides, as
    /// in any browser.
    public static func namesOtherProfile(_ window: String, app: String, profile: String, others: Set<String>, tab: String,
                                         browserProfiles: Set<String> = []) -> Bool {
        guard !window.isEmpty, !profile.isEmpty, !window.hasPrefix(profile + ": ") else { return false }
        if namesProfileFirst(app) {
            guard !browserProfiles.isEmpty else { return true }
            return !namesSpace(window, app: app, browserProfiles: browserProfiles.union(others).union([profile]))
        }
        if !tab.isEmpty, window.hasPrefix(tab) { return false }
        return others.contains { !$0.isEmpty && window.hasPrefix($0 + ": ") }
    }

    /// Whether a window titled `window` shows a Dia Space that runs on
    /// another profile's data: its title names something before ": " that
    /// none of `browserProfiles` (every profile the browser has) is. False
    /// when the title names no one, or there are no names to go by.
    public static func namesSpace(_ window: String, app: String, browserProfiles: Set<String>) -> Bool {
        guard !browserProfiles.isEmpty, let shown = titleProfile(window, app: app, names: Array(browserProfiles)) else { return false }
        return !browserProfiles.contains(shown)
    }

    /// The Dia Space a window titled `window` shows, when it is one that runs
    /// on another profile's data (`namesSpace`): what its title starts with
    /// before ": ". `tab`: the window's active tab's title, when known; a
    /// window title that starts with it names no Space. Nil otherwise.
    public static func spaceName(_ window: String, app: String, browserProfiles: Set<String>, tab: String = "") -> String? {
        guard namesSpace(window, app: app, browserProfiles: browserProfiles) else { return nil }
        if !tab.isEmpty, window.hasPrefix(tab) { return nil }
        return titleProfile(window, app: app, names: Array(browserProfiles))
    }

    /// Browsers whose window title always starts with the profile's name and ": ".
    public static func namesProfileFirst(_ app: String) -> Bool { app == "Dia" }

    /// The browser profile a window titled `window` shows, in a browser whose
    /// titles start with it (`namesProfileFirst`): the longest of `names`
    /// that starts the title followed by ": ", else what comes before the
    /// title's first ": ". Nil in other browsers, or when the title has no
    /// ": " to go by.
    public static func titleProfile(_ window: String, app: String, names: [String]) -> String? {
        guard namesProfileFirst(app) else { return nil }
        if let known = names.filter({ !$0.isEmpty && window.hasPrefix($0 + ": ") }).max(by: { $0.count < $1.count }) { return known }
        guard let colon = window.range(of: ": "), colon.lowerBound > window.startIndex else { return nil }
        return String(window[..<colon.lowerBound])
    }

    /// The browser profile a window no copy of the extension reports
    /// (`Found.unseen`) shows, when that profile certainly has no copy of
    /// the extension: its browser names the profile in the window's title
    /// (Dia shows all its profiles in one window, "Uniswap: Figma: The
    /// coll…"), every connected copy's profile is known (`sessionProfiles`,
    /// one per candidate session, nil where not yet read), and none of them
    /// is that profile. Nil when any of that isn't so.
    /// A Dia Space (a name none of `browserProfiles` is, when those are
    /// known) is no profile: its profile's copy may well be connected.
    public static func profileWithoutExtension(title: String, app: String, sessionProfiles: [String?],
                                               browserProfiles: Set<String> = []) -> String? {
        guard !sessionProfiles.isEmpty, !sessionProfiles.contains(nil) else { return nil }
        let names = sessionProfiles.compactMap { $0 }
        guard let shown = titleProfile(title, app: app, names: names), !names.contains(shown) else { return nil }
        if !browserProfiles.isEmpty, !browserProfiles.contains(shown) { return nil }
        return shown
    }

    /// The title a window showing `tab` can be told by, or "" when there is
    /// none to go by. A page the browser draws itself (chrome://, dia://, …)
    /// is named however the browser likes in its window's title, not
    /// necessarily as its extension hears it: Dia's New Tab page is
    /// "Placeholder WebUI" to the extension (chrome://start-page/<id>) and
    /// "New Tab" in the window's title, so its window, a title saying no,
    /// was never paired, and its sidebar said it couldn't see the window's
    /// tabs for as long as the page stayed open (Dia 1.58, read on a Mac mini).
    /// Web pages, files and extensions' pages show their own titles.
    static func shownTitle(_ tab: Tab) -> String {
        guard let colon = tab.url.firstIndex(of: ":") else { return tab.title }
        let scheme = tab.url[..<colon].lowercased()
        return ["http", "https", "file", "chrome-extension"].contains(scheme) ? tab.title : ""
    }

    /// One process's windows. True while a word on the focus is waited on.
    private mutating func pair(_ windows: [Window], others: [WindowBounds], with entries: [Entry], pid: Int, now: Double) -> Bool {
        let entry = Dictionary(entries.map { ($0.hit, $0) }, uniquingKeysWith: { a, _ in a })
        // A window of the browser, besides `w`, at `e`'s place, that could be
        // the one `e` is and has no browser window of its own reported there.
        // The windows not followed have no titles, so they are counted: as
        // many browser windows reported there as windows, or one of the
        // windows isn't reported and `e` could be anyone's. A followed window
        // whose title says it isn't `e`'s takes no part, and takes one of the
        // browser windows that could be its own with it. With no frames to
        // go by, the same count over the whole browser.
        func unaccounted(_ w: Window, _ e: Entry) -> Bool {
            let place = e.window.bounds
            func there(_ f: WindowBounds?) -> Bool {
                guard let place else { return true }
                return f.map { place.distance(to: $0) <= Self.tolerance } ?? false
            }
            let beside = windows.filter { $0.id != w.id && there($0.frame) }
            let apart = beside.filter { e.titles($0) == false }
            let reported = entries.filter { $0.hit != e.hit && there($0.window.bounds) }
            // Each window that is plainly another has at most one of them.
            let theirs = min(apart.count, reported.filter { o in apart.contains { o.titles($0) != false } }.count)
            return beside.count - apart.count + others.filter(there).count > reported.count - theirs
        }
        // What each window showed at the last look, unless the evidence has
        // turned against it (2): title and frame both, or the title alone
        // where it never agreed and only the frame made the pairing.
        for w in windows {
            guard var p = pairs[w.id] else { continue }
            guard let e = entry[p.hit], !e.isNot(w) else { pairs[w.id] = nil; continue }
            // What the focus paired is kept through look-alikes only while it
            // looks right, or has not looked wrong for long (3).
            if e.titles(w) == false || e.isAt(w) == false {
                let since = p.lapsedSince ?? now
                p.lapsedSince = since
                if now - since >= Self.patience - 1e-9 { p.byFocus = false }
            } else {
                p.lapsedSince = nil
            }
            guard e.titles(w) != false || p.titleSeen || p.byFocus else { pairs[w.id] = nil; continue }
            if e.titles(w) == true { p.titleSeen = true }
            pairs[w.id] = p
        }
        // The focus (3, 4). The browser says which of its windows has it, and
        // the other profiles' copies of the extension "none of mine", so at
        // most one across them all is focused; with another app in front, none.
        var waiting = false
        // Dia's hidden profiles keep saying they have the focus (their copy
        // hears no focus lost), so a title naming the profile shown rules
        // the others out first.
        let front = windows.first(where: \.focused)
        let focused = entries.filter { $0.window.focused && !(front.map($0.otherProfile) ?? false) }
        if focused.count == 1, let e = focused.first, let w = front, !e.isNot(w) {
            if focus[pid]?.window != w.id || focus[pid]?.hit != e.hit { focus[pid] = Focus(window: w.id, hit: e.hit, since: now) }
            let since = focus[pid]?.since ?? now
            let same = pairs[w.id].flatMap { $0.hit == e.hit ? $0 : nil }
            if same?.byFocus == true {
                // Paired by the focus already.
            } else if e.titles(w) == false || same?.lapsedSince != nil {
                // Never against a title that says no, and a pairing that
                // looks wrong now is not made the focus's: once it looks right.
                // A title is waited on no longer than titles are ever behind:
                // one that still says no then (a word on the focus that was
                // missed, a browser that titles its windows otherwise) leaves
                // a window that can't be seen, not one about to be.
                if same == nil, now - since < Self.patience - 1e-9 {
                    waiting = true
                    settlesAt = min(settlesAt ?? .infinity, since + Self.patience)
                }
            } else if now - since >= Self.moment - 1e-9 {
                // It has held: this window is that one, whoever looks like it.
                for (k, p) in pairs where p.hit == e.hit && k != w.id { pairs[k] = nil }
                pairs[w.id] = Pair(hit: e.hit, byFocus: true, titleSeen: same?.titleSeen == true || e.titles(w) == true)
            } else {
                waiting = true
                settlesAt = min(settlesAt ?? .infinity, since + Self.moment)
            }
        } else {
            focus[pid] = nil
        }
        // A pairing by looks holds only while nothing else could be meant (4):
        // not once a window with nothing beside it matches its browser window,
        // or a browser window beside nothing matches it, or a window of the
        // browser at that place has no browser window of its own; nor, when
        // it no longer matches by both title and frame, once anything else
        // does. Each one let go can put another in doubt.
        while true {
            let held = Set(pairs.values.map(\.hit))
            let doubted = windows.filter { w in
                guard let p = pairs[w.id], !p.byFocus, let own = entry[p.hit] else { return false }
                let lapsed = !own.matches(w)
                return windows.contains { $0.id != w.id && own.matches($0) && (pairs[$0.id] == nil || lapsed) }
                    || entries.contains { $0.hit != p.hit && $0.matches(w) && (!held.contains($0.hit) || lapsed) }
                    || unaccounted(w, own)
            }
            if doubted.isEmpty { break }
            for w in doubted { pairs[w.id] = nil }
        }
        // New pairings, among the windows with nothing beside them and the
        // browser windows beside nothing, every other window at the place
        // accounted for: by frame and title; then, when a title can't be
        // compared, the only window at this frame; then, with no frames to go
        // by, the only window with this title. Each one made can leave another
        // the only one.
        let noFrames = entries.allSatisfy { $0.window.bounds == nil }
        let any: (Window, Entry) -> Bool = { _, _ in true }
        let rules: [(matches: (Window, Entry) -> Bool, and: (Window, Entry) -> Bool, titleSeen: Bool)] = [
            ({ $1.matches($0) }, any, true),
            ({ $1.isAt($0) == true }, { $1.titles($0) == nil }, false),
            ({ ($0.frame == nil || noFrames) && $1.titles($0) == true }, any, true),
        ]
        for rule in rules {
            while let (w, e) = only(windows.filter { pairs[$0.id] == nil }, entries.filter { e in !pairs.values.contains { $0.hit == e.hit } },
                                    where: rule.matches, and: { rule.and($0, $1) && !unaccounted($0, $1) }) {
                pairs[w.id] = Pair(hit: e.hit, titleSeen: rule.titleSeen)
            }
        }
        // What the focus paired and now looks wrong is looked at again when
        // its time is up.
        for w in windows {
            if let p = pairs[w.id], p.byFocus, let since = p.lapsedSince { settlesAt = min(settlesAt ?? .infinity, since + Self.patience) }
        }
        return waiting
    }

    /// A window and a browser window that match each other and nothing else,
    /// and for which `and` holds.
    private func only(_ windows: [Window], _ entries: [Entry], where matches: (Window, Entry) -> Bool,
                      and: (Window, Entry) -> Bool) -> (Window, Entry)? {
        for w in windows {
            let hits = entries.filter { matches(w, $0) }
            if hits.count == 1, and(w, hits[0]), windows.filter({ matches($0, hits[0]) }).count == 1 { return (w, hits[0]) }
        }
        return nil
    }
}
