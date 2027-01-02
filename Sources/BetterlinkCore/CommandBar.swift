import Foundation
import TabSyncCore

/// The Command Bar: one panel that finds and does, as you type. It holds open
/// tabs in every attached browser and profile, the front window's saved links
/// and Favorites, the browser's recently closed tabs, reading list, bookmarks
/// and history, actions on the tab, window and browser you are on, the
/// browser's own pages (settings, history, extensions…) and betterlink's own
/// pages. A typed address opens it; anything else can be searched for with
/// the browser's own search engine. It does everything Traveler does, inside
/// betterlink, for every browser and profile at once.
///
/// Everything here is data and ranking, so it is unit tested; the app builds
/// the entries it can act on (`CommandBarPanel`), `CommandBarActions` runs
/// them, and `betterlink bar search` / `bar run` give an agent the same.
public enum CommandBar {
    public enum Kind: String, Sendable, CaseIterable, Codable {
        /// The typed text is an address: open it.
        case open
        case tab
        /// A saved link or Favorite of the front window's Sidebar Profile.
        case saved
        /// Something done to the tab you are on, the window, the browser or the sidebar.
        case action
        /// A page of betterlink's window.
        case setting
        /// One of the browser's own pages (chrome://settings and the like).
        case browserPage = "browser-page"
        /// A tab the browser closed lately, opened again where it was.
        case closed
        case bookmark
        /// An entry of the browser's reading list.
        case reading
        /// A page from the browser's history.
        case history
        /// Search the web for the typed text, in a new tab.
        case search

        /// What a row says it is, after its title. A browser page says the
        /// browser's name instead where it is known (`CommandBarPanel`).
        public var label: String {
            switch self {
            case .open: "Open"
            case .tab: "Tab"
            case .saved: "Saved"
            case .action: "Action"
            case .setting: "betterlink"
            case .browserPage: "Browser"
            case .closed: "Recently closed"
            case .bookmark: "Bookmark"
            case .reading: "Reading List"
            case .history: "History"
            case .search: "Search"
            }
        }

        /// Added to a match's score, so on a tie an open tab comes before a
        /// saved link, an action before a page, a page before history.
        /// Small against a better match.
        var bias: Double {
            switch self {
            case .open, .search: 0
            case .tab: 8
            case .saved: 6
            case .action: 4
            case .setting: 2
            case .browserPage: 2
            case .closed: 1.5
            case .bookmark: 1
            case .reading: 0.5
            case .history: 0
            }
        }

        /// An entry of this kind stands for a web address (its `detail`'s
        /// whole address is its `url`): the same address picked as a tab, a
        /// bookmark or from history counts as one for learned ranking.
        var isAddress: Bool { [.tab, .saved, .closed, .bookmark, .reading, .history].contains(self) }
    }

    /// What the Tab key cycles through on the first page: only these kinds show.
    public enum Scope: String, Sendable, CaseIterable, Codable {
        case all, tabs, actions, settings, bookmarks, history

        public var title: String {
            switch self {
            case .all: "All"
            case .tabs: "Tabs"
            case .actions: "Actions"
            case .settings: "Settings"
            case .bookmarks: "Bookmarks"
            case .history: "History"
            }
        }

        public func holds(_ k: Kind) -> Bool {
            switch self {
            case .all: true
            case .tabs: [.tab, .closed, .saved].contains(k)
            case .actions: k == .action
            case .settings: k == .browserPage || k == .setting
            case .bookmarks: [.bookmark, .reading, .saved].contains(k)
            case .history: k == .history || k == .closed
            }
        }

        /// The next scope Tab (or Shift-Tab, `by: -1`) goes to.
        public func next(_ by: Int = 1) -> Scope {
            let all = Scope.allCases
            let i = all.firstIndex(of: self)!
            return all[(i + by % all.count + all.count) % all.count]
        }
    }

    /// One thing the bar can show. `id` is unique among the entries given.
    public struct Entry: Equatable, Sendable, Identifiable {
        public var id: String
        public var kind: Kind
        public var title: String
        /// Under the title: a tab's address, a page's address, what an action does.
        public var detail: String
        /// Other words that find it ("preferences" for Settings). Never shown.
        public var keywords: String
        /// Picking it opens a page of choices (`CommandBarActions.page`) instead of doing something.
        public var opens: Bool
        /// It deletes, closes many or weakens a setting: drawn as such.
        public var danger: Bool
        /// The whole address it opens, for the kinds that stand for one.
        public var url: String
        /// From a private window: a pick of it is never written down.
        public var incognito: Bool

        public init(id: String, kind: Kind, title: String, detail: String = "", keywords: String = "",
                    opens: Bool = false, danger: Bool = false, url: String = "", incognito: Bool = false) {
            self.id = id; self.kind = kind; self.title = title; self.detail = detail; self.keywords = keywords
            self.opens = opens; self.danger = danger; self.url = url; self.incognito = incognito
        }

        /// What a pick of it is remembered as (`CommandBarLearning`): a web
        /// page by its address, so its tab, bookmark and history entry share
        /// what was learned; a page or action by its id. Nil for what has no
        /// lasting identity (a search, a typed address, a step of a choice) and
        /// for a tab in a private window, whose address must not outlive it.
        public var learnKey: String? {
            if incognito { return nil }
            if kind.isAddress { return url.isEmpty ? nil : "url:" + url }
            switch kind {
            case .browserPage, .setting: return id
            case .action: return id.hasPrefix("do:") || id == "cancel" ? nil : id
            default: return nil
            }
        }
    }

    /// An entry in the results, with its title's matched characters and its score.
    public struct Result: Equatable, Sendable {
        public var entry: Entry
        public var positions: [Int]
        public var score: Double = 0

        public init(entry: Entry, positions: [Int], score: Double = 0) {
            self.entry = entry; self.positions = positions; self.score = score
        }
    }

    /// The first page with nothing typed: up to six tabs you were on lately,
    /// then the actions you'd most likely want (Traveler's Suggested).
    public static let suggested = ["tab.reopen", "tab.copyLink", "tab.pin", "group.add", "data.clear", "site.permissions"]

    /// What the bar shows for `query`, best first, at most `limit`:
    /// - nothing typed: the actions, in the order given (what can be done to
    ///   the tab you are on), or in a scope every entry it holds;
    /// - an address typed: "Open" it first, then the matches;
    /// - else the matches, then "Search for" the text when `canSearch`.
    /// Ties keep the order the entries were given in. `learned` reorders the
    /// matches by what was picked before for the same words.
    public static func rank(_ query: String, _ entries: [Entry], canSearch: Bool, limit: Int = 50,
                            scope: Scope = .all, learned: CommandBarLearning.Store? = nil, now: Date = Date()) -> [Result] {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let words = FuzzyMatch.words(text)
        let held = entries.filter { scope.holds($0.kind) }
        if words.isEmpty {
            let shown = scope == .all ? held.filter { $0.kind == .action } : held
            return shown.prefix(limit).map { Result(entry: $0, positions: []) }
        }
        var scored: [(score: Double, at: Int, result: Result)] = []
        for (i, e) in held.enumerated() {
            // A browser page is found by its name, not its address: every
            // chrome://settings/… page would otherwise match "settings".
            let detail = e.kind == .browserPage ? "" : e.detail
            guard let hit = FuzzyMatch.match(words, title: e.title, detail: detail, keywords: e.keywords) else { continue }
            let score = hit.score + e.kind.bias
            scored.append((score, i, Result(entry: e, positions: hit.positions, score: score)))
        }
        var out = dedupe(scored.sorted { $0.score != $1.score ? $0.score > $1.score : $0.at < $1.at }.map(\.result))
        if let learned { out = CommandBarLearning.arrange(out, learned, query: text, now: now) }
        if scope == .all, let url = address(text) {
            out.insert(Result(entry: Entry(id: "open", kind: .open, title: "Open \(TabSearch.shown(url))", detail: url, url: url), positions: []), at: 0)
        } else if canSearch, scope == .all {
            // The search has the last row, but never the only one from a result.
            out = Array(out.prefix(max(1, limit - 1)))
            out.append(Result(entry: Entry(id: "search", kind: .search, title: "Search for \u{201C}\(text)\u{201D}", detail: text), positions: []))
        }
        return Array(out.prefix(limit))
    }

    /// One row for each address: an open tab hides the bookmark, history
    /// entry or closed tab with its address, and the best ranked of the
    /// others stays. Tabs, actions and pages are never merged.
    static func dedupe(_ results: [Result]) -> [Result] {
        let open = Set(results.filter { $0.entry.kind == .tab && !$0.entry.url.isEmpty }.map(\.entry.url))
        var seen = Set<String>()
        return results.filter { r in
            let e = r.entry
            guard [.closed, .bookmark, .reading, .history].contains(e.kind), !e.url.isEmpty else { return true }
            if open.contains(e.url) { return false }
            return seen.insert(e.url).inserted
        }
    }

    /// The address `typed` names, ready to open, or nil when it reads as
    /// words to search for: "github.com/x" and "localhost:3000" become https
    /// and http addresses; one with a scheme stays as typed. Never a
    /// javascript: or data: address.
    public static func address(_ typed: String) -> String? {
        let s = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty, !s.contains(where: \.isWhitespace) else { return nil }
        let lower = s.lowercased()
        for scheme in ["http://", "https://", "file://", "chrome://", "about:"] where lower.hasPrefix(scheme) {
            return lower.count > scheme.count ? s : nil
        }
        if lower.hasPrefix("localhost") {
            let rest = lower.dropFirst("localhost".count)
            return rest.isEmpty || rest.first == ":" || rest.first == "/" ? "http://" + s : nil
        }
        // A host with a dot and a known shape: letters or digits on each side of
        // every dot, and a last part of letters (a top-level domain) or an IPv4.
        let host = lower.split(separator: "/", maxSplits: 1).first.map(String.init) ?? lower
        let name = host.split(separator: ":", maxSplits: 1).first.map(String.init) ?? host
        let parts = name.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count >= 2, parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" } }) else { return nil }
        let last = parts.last!
        let ipv4 = parts.count == 4 && parts.allSatisfy { $0.allSatisfy(\.isNumber) }
        guard ipv4 || (last.count >= 2 && last.allSatisfy(\.isLetter)) else { return nil }
        return "https://" + s
    }

    /// `url` when a browser opens it from betterlink (the Tabs extension's
    /// OPENABLE, bridge.js): a web page, a file, or a browser's or an
    /// extension's own page. Never a javascript: or data: address.
    public static func openable(_ url: String) -> String? {
        let s = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let u = URL(string: s), let scheme = u.scheme?.lowercased() else { return nil }
        switch scheme {
        case "http", "https", "chrome", "chrome-extension", "moz-extension": return u.host?.isEmpty == false ? s : nil
        case "file": return u.path.isEmpty ? nil : s
        case "about": return s.count > "about:".count ? s : nil
        default: return nil
        }
    }

    // MARK: - Actions

    /// What the bar knows of where you are, to offer only what can be done.
    public struct Context: Equatable, Sendable {
        /// A tab is in front of the window the bar opened over.
        public var hasTab = false
        /// The commands that browser's Tabs extension runs (`BrowserSession.ops`).
        public var ops: Set<String> = []
        /// The browser actions it runs (`BrowserSession.acts`, extension 0.6).
        public var acts: Set<String> = []
        public var muted = false
        public var audible = false
        public var pinned = false
        /// The tab is in a tab group.
        public var grouped = false
        /// A window is known to act on (the one the bar opened over).
        public var hasWindow = false
        /// The tab can become a Favorite: the window has a Sidebar Profile
        /// with room, and the tab isn't a saved link's already.
        public var canSave = false
        /// The browser opens its own new tab page by address (Chromium, Firefox).
        public var newTabPage: String?
        /// The sidebar is on, and whether the window's is showing.
        public var sidebarOn = false
        public var sidebarShown = false
        /// What Undo and Redo in the sidebar would take back or do again
        /// (`SidebarHistory.Step.label`), nil when there is nothing.
        public var undo: String?
        public var redo: String?
        /// Previous Tab and Next Tab have a tab to go to.
        public var recentBack = false
        public var recentForward = false
        /// They are the tab switcher's (previews on): Next Tab goes to the
        /// tab you were on before, Previous Tab to the one used longest ago.
        public var tabSwitcher = false
        /// Other browser profiles a tab can be sent to, as the tab menu names them.
        public var sendTo: [String] = []
        public init() {}
    }

    /// The actions for `c`, in the order shown with nothing typed. Each id is
    /// what `CommandBarActions` runs or opens; Traveler's command list, plus
    /// what only betterlink can do (Favorites, the sidebar, other profiles).
    public static func actions(_ c: Context) -> [Entry] {
        var out: [Entry] = []
        func add(_ id: String, _ title: String, _ detail: String = "", _ keywords: String = "", opens: Bool = false, danger: Bool = false) {
            out.append(Entry(id: id, kind: .action, title: title, detail: detail, keywords: keywords, opens: opens, danger: danger))
        }
        let op = { (o: Command.Op) in c.ops.contains(o.rawValue) }
        let act = { (a: String) in c.acts.contains(a) }
        if let page = c.newTabPage, op(.open) { add("tab.new", "New Tab", "", "open create blank " + page) }
        if act("restoreClosed") { add("tab.reopen", "Reopen Closed Tab", "", "restore undo close") }
        if c.hasTab {
            add("tab.copyCleanLink", "Copy Clean Link", "The address without trackers such as utm_source", "url clipboard share super copy tracking")
            add("tab.copyLink", "Copy Link", "", "url address clipboard")
            add("tab.copyMarkdown", "Copy Link as Markdown", "", "md clipboard title url")
            if c.canSave { add("tab.favorite", "Add Tab to Favorites", "", "save pin bookmark star") }
            if act("pin") { add(c.pinned ? "tab.unpin" : "tab.pin", c.pinned ? "Unpin Tab" : "Pin Tab", "", "toggle pinned") }
            if op(.reload) { add("tab.reload", "Reload Tab", "", "refresh") }
            if act("hardReload") { add("tab.hardReload", "Hard Reload Tab", "Reloads without the cache", "refresh bypass cache force") }
            if act("back") { add("tab.back", "Go Back", "", "history previous") }
            if act("forward") { add("tab.forward", "Go Forward", "", "history next") }
            if op(.duplicate) { add("tab.duplicate", "Duplicate Tab", "", "clone copy") }
            if op(.mute) {
                add(c.muted ? "tab.unmute" : "tab.mute", c.muted ? "Unmute Tab" : "Mute Tab", "", "sound audio silence toggle")
            }
            if act("bookmark") { add("tab.bookmark", "Bookmark Tab", "In the browser's Other Bookmarks", "save favorite add") }
            if act("readLater") { add("tab.readLater", "Add Tab to Reading List", "", "read later save") }
            if op(.newWindow) { add("tab.newWindow", "Move Tab to New Window", "", "detach pop out tear off") }
            for (i, name) in c.sendTo.enumerated() {
                add("tab.send.\(i)", "Send Tab to \(name)", "Opens it there and closes it here", "move profile browser")
            }
            if act("zoom") {
                add("tab.zoomIn", "Zoom In", "", "bigger larger magnify")
                add("tab.zoomOut", "Zoom Out", "", "smaller")
                add("tab.zoomReset", "Reset Zoom", "", "actual size 100%")
            }
            if op(.closeMany) {
                add("tabs.closeOthers", "Close Other Tabs", "Pinned tabs stay open", "only this", opens: true, danger: true)
                add("tabs.closeRight", "Close Tabs to the Right", "", "", opens: true, danger: true)
            }
        }
        if op(.closeMany) { add("tabs.closeDuplicates", "Close Duplicate Tabs", "In every window", "dedupe same url", opens: true, danger: true) }
        if act("discardBackground") { add("tabs.discard", "Free Memory: Discard Background Tabs", "", "sleep suspend unload ram") }
        if op(.group), c.hasTab {
            add("group.add", "Add Tab to a Group", "", "tab group move", opens: true)
            if c.grouped, op(.ungroup) { add("group.remove", "Remove Tab from Its Group", "", "ungroup") }
        }
        if op(.updateGroup) {
            add("group.collapseAll", "Collapse All Tab Groups", "", "fold")
            add("group.expandAll", "Expand All Tab Groups", "", "unfold")
        }
        if op(.group), op(.updateGroup), c.hasWindow { add("group.byDomain", "Group Tabs by Site", "", "organize domain sort") }
        if c.hasTab { add("tab.close", "Close Tab", "", "remove") }
        if act("newWindow") {
            add("win.new", "New Window", "", "open")
            add("win.incognito", "New Private Window", "Incognito", "private incognito")
        }
        if op(.move), c.hasWindow { add("win.merge", "Merge All Windows into This One", "", "combine gather tabs") }
        if act("windowState"), c.hasWindow {
            add("win.fullscreen", "Toggle Full Screen", "", "fullscreen maximize")
            add("win.minimize", "Minimize Window", "", "hide dock")
        }
        if act("closeWindow"), c.hasWindow { add("win.close", "Close Window", "", "quit", opens: true, danger: true) }
        if act("downloads") {
            add("dl.showLast", "Show Latest Download in Finder", "", "reveal file recent")
            add("dl.folder", "Open Downloads Folder", "", "finder directory")
            add("dl.clear", "Clear Downloads List", "Files on disk are kept", "erase remove", opens: true, danger: true)
        }
        if act("deleteData") { add("data.clear", "Delete Browsing Data", "", "clear cache cookies history wipe", opens: true, danger: true) }
        if act("extensions") { add("ext.manage", "Manage Extensions", "Turn one on or off, or open its options", "enable disable add-ons toggle", opens: true) }
        if act("privacy") { add("privacy.toggles", "Privacy Switches", "", "do not track safe browsing autofill preload toggle", opens: true) }
        if act("site"), c.hasTab {
            add("site.permissions", "Site Permissions for This Site", "", "javascript camera microphone location notifications cookies allow block", opens: true)
        }
        if c.sidebarOn {
            add(c.sidebarShown ? "sidebar.hide" : "sidebar.show", c.sidebarShown ? "Hide Sidebar" : "Show Sidebar", "", "toggle sidebar panel")
            // The sidebar's own shortcuts (`PickedShortcut`), so each can be
            // found here and its keys learned from its row.
            if let step = c.undo { add("sidebar.undo", "Undo in the Sidebar", step, "revert take back") }
            if let step = c.redo { add("sidebar.redo", "Redo in the Sidebar", step, "again") }
            if c.hasTab {
                if c.tabSwitcher {
                    if c.recentForward { add("tab.recentForward", "Next Tab", "The tab you were on before", "last recent forward switch history") }
                    if c.recentBack { add("tab.recentBack", "Previous Tab", "The tab you used longest ago", "oldest recent back switch history") }
                } else {
                    if c.recentBack { add("tab.recentBack", "Previous Tab", "The tab you were on before", "last recent back switch history") }
                    if c.recentForward { add("tab.recentForward", "Next Tab", "The tab you went back from", "recent forward switch history") }
                }
                // They follow the list on screen, so only while it shows.
                if c.sidebarShown {
                    add("tab.above", "Tab Above", "As the sidebar lists them", "previous up sidebar order")
                    add("tab.below", "Tab Below", "As the sidebar lists them", "next down sidebar order")
                }
            }
        }
        add("bar.clearLearned", "Clear Learned Ranking", "The Command Bar forgets which results you usually pick", "forget reset history picks frequent recent order memory", opens: true)
        add("bar.shortcut", "Change the Command Bar Shortcut", "On the Sidebar page", "keyboard hotkey rebind key")
        return out
    }

    // MARK: - Browser pages

    /// A Chromium browser's own pages (Chrome, Brave, Edge, Dia, Arc and the
    /// rest open chrome:// addresses as their own: Brave, Edge and Opera
    /// send them on to brave://, edge://, opera://). [address, title, keywords]
    /// Pages a browser only serves once its internal debugging pages are on
    /// are left out. The same list as Traveler's (extension/src/catalog.js).
    static let chromiumRows: [(String, String, String)] = [
        // Settings
        ("chrome://settings/", "Settings", "preferences options"),
        ("chrome://settings/people", "You and Google", "sync account sign in google services"),
        ("chrome://settings/manageProfile", "Customize profile", "name avatar theme color"),
        ("chrome://settings/autofill", "Autofill and passwords", "forms"),
        ("chrome://password-manager/passwords", "Password Manager", "logins credentials passkeys"),
        ("chrome://password-manager/checkup", "Password Checkup", "compromised weak reused"),
        ("chrome://password-manager/settings", "Password Manager settings", "export import auto sign-in"),
        ("chrome://settings/payments", "Payment methods", "credit cards wallet"),
        ("chrome://settings/contactInfo", "Addresses and contact info", "autofill shipping"),
        ("chrome://settings/privacy", "Privacy and security", ""),
        ("chrome://settings/clearBrowserData", "Delete browsing data", "clear cache cookies history"),
        ("chrome://settings/cookies", "Third-party cookies", "tracking"),
        ("chrome://settings/security", "Security", "safe browsing https dns"),
        ("chrome://settings/safetyCheck", "Safety Check", "updates passwords"),
        ("chrome://settings/content", "Site settings", "permissions camera microphone location notifications"),
        ("chrome://settings/content/all", "All sites: permissions and data", "storage cookies per site"),
        ("chrome://settings/content/location", "Site settings: Location", "geolocation permission"),
        ("chrome://settings/content/camera", "Site settings: Camera", "video permission"),
        ("chrome://settings/content/microphone", "Site settings: Microphone", "audio permission"),
        ("chrome://settings/content/notifications", "Site settings: Notifications", "push alerts permission"),
        ("chrome://settings/content/javascript", "Site settings: JavaScript", "scripts permission"),
        ("chrome://settings/content/images", "Site settings: Images", "permission"),
        ("chrome://settings/content/popups", "Site settings: Pop-ups and redirects", "popup permission"),
        ("chrome://settings/content/sound", "Site settings: Sound", "mute audio permission"),
        ("chrome://settings/content/automaticDownloads", "Site settings: Automatic downloads", "permission"),
        ("chrome://settings/content/clipboard", "Site settings: Clipboard", "copy paste permission"),
        ("chrome://settings/content/pdfDocuments", "Site settings: PDF documents", "download open"),
        ("chrome://settings/handlers", "Protocol handlers", "mailto default apps"),
        ("chrome://settings/performance", "Performance", "memory saver energy battery"),
        ("chrome://settings/appearance", "Appearance", "theme toolbar home button bookmarks bar font size zoom"),
        ("chrome://settings/fonts", "Customize fonts", "typeface size"),
        ("chrome://settings/search", "Search engine", "default google"),
        ("chrome://settings/searchEngines", "Manage search engines and site search", "shortcuts keywords"),
        ("chrome://settings/defaultBrowser", "Default browser", ""),
        ("chrome://settings/onStartup", "On startup", "continue where you left off new tab"),
        ("chrome://settings/languages", "Languages", "spell check translate"),
        ("chrome://settings/downloads", "Download settings", "location ask where to save"),
        ("chrome://settings/accessibility", "Accessibility settings", "captions caret focus"),
        ("chrome://settings/system", "System", "hardware acceleration proxy background apps"),
        ("chrome://settings/reset", "Reset settings", "restore defaults"),
        ("chrome://settings/help", "About the browser", "version update"),
        // The browser
        ("chrome://history/", "History", "visited"),
        ("chrome://history/syncedTabs", "Tabs from other devices", "synced phone"),
        ("chrome://downloads/", "Downloads", "files"),
        ("chrome://bookmarks/", "Bookmark Manager", "favorites"),
        ("chrome://extensions/", "Extensions", "add-ons plugins"),
        ("chrome://extensions/shortcuts", "Extension keyboard shortcuts", "hotkeys keybindings"),
        ("chrome://flags/", "Experiments", "flags experimental features"),
        ("chrome://version/", "Version", "build profile path command line"),
        ("chrome://whats-new/", "What's New in the browser", "release notes"),
        ("chrome://new-tab-page/", "New Tab page", "newtab"),
        ("chrome://management/", "Managed by your organization", "policy admin"),
        ("chrome://policy/", "Policies", "enterprise managed"),
        ("chrome://chrome-urls/", "All browser pages", "about internal pages urls"),
        // Diagnostics
        ("chrome://inspect/", "Inspect devices", "devtools remote debugging service workers"),
        ("chrome://gpu/", "GPU", "graphics hardware acceleration"),
        ("chrome://net-internals/", "Net internals", "dns sockets hsts proxy"),
        ("chrome://net-export/", "Net export", "network log capture"),
        ("chrome://components/", "Components", "widevine updates"),
        ("chrome://crashes/", "Crashes", "crash reports"),
        ("chrome://system/", "About System", "diagnostics"),
        ("chrome://sync-internals/", "Sync internals", ""),
        ("chrome://signin-internals/", "Sign-in internals", "accounts tokens"),
        ("chrome://site-engagement/", "Site engagement", "scores"),
        ("chrome://media-internals/", "Media internals", "audio video players"),
        ("chrome://media-engagement/", "Media engagement", "autoplay"),
        ("chrome://webrtc-internals/", "WebRTC internals", "calls peer connection"),
        ("chrome://serviceworker-internals/", "Service worker internals", ""),
        ("chrome://process-internals/", "Process internals", "site isolation frames"),
        ("chrome://quota-internals/", "Quota internals", "storage disk usage"),
        ("chrome://predictors/", "Predictors", "autocomplete preload"),
        ("chrome://accessibility/", "Accessibility internals", "screen reader tree"),
        ("chrome://bluetooth-internals/", "Bluetooth internals", "devices"),
        ("chrome://usb-internals/", "USB internals", "devices"),
        ("chrome://device-log/", "Device log", "usb bluetooth hid"),
        ("chrome://histograms/", "Histograms", "metrics"),
        ("chrome://translate-internals/", "Translate internals", "language detection"),
        ("chrome://autofill-internals/", "Autofill internals", "forms log"),
        ("chrome://password-manager-internals/", "Password Manager internals", "log"),
        ("chrome://prefs-internals/", "Prefs internals", "profile preferences json"),
        ("chrome://credits/", "Credits", "open source licenses"),
        ("chrome://terms/", "Terms of Service", ""),
        ("chrome://dino/", "Dino game", "offline"),
    ]

    /// The browser's pages for a browser of `family`; none for Safari and
    /// Firefox, whose own pages an extension can't open.
    public static func browserPages(_ family: Browser.Family) -> [Entry] {
        guard family == .chromium else { return [] }
        return chromiumRows.map { Entry(id: "page:" + $0.0, kind: .browserPage, title: $0.1, detail: $0.0, keywords: $0.2 + " browser chrome") }
    }

    /// "Search the browser's settings for …": its own settings search finds
    /// every setting it has, its own ones too (Brave's, Edge's), with one
    /// chrome:// address every Chromium browser takes.
    public static func settingsSearch(_ query: String, browser: String) -> Entry? {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        let q = text.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed.subtracting(CharacterSet(charactersIn: "&=+#?"))) ?? text
        return Entry(id: "page:settings-search", kind: .browserPage, title: "Search \(browser) settings for \u{201C}\(text)\u{201D}",
                     detail: "chrome://settings/?search=" + q)
    }

    // MARK: - Pages the browser has had open

    /// Internal pages of the browser's own scheme (brave://rewards,
    /// edge://settings/…, vivaldi://…): never an extension's, nor the new tab page.
    public static func isInternalPage(_ url: String) -> Bool {
        let lower = url.lowercased()
        guard let r = lower.range(of: #"^(chrome|brave|edge|opera|vivaldi|arc|dia|comet|helium)://[a-z0-9-]+"#, options: .regularExpression) else { return false }
        let host = lower[r].split(separator: "/").last.map(String.init) ?? ""
        return host != "newtab" && host != "new-tab-page"
    }

    /// chrome://settings/x and brave://settings/x are the same page.
    public static func pageKey(_ url: String) -> String {
        var s = url
        if let r = s.range(of: #"^[a-zA-Z]+://"#, options: .regularExpression) { s.replaceSubrange(r, with: "chrome://") }
        if let q = s.firstIndex(where: { $0 == "?" || $0 == "#" }) { s = String(s[..<q]) }
        if s.hasSuffix("/") { s.removeLast() }
        return s.lowercased()
    }

    /// A remembered internal page: its address as the browser showed it, its title, when.
    public struct Visited: Codable, Equatable, Sendable {
        public var url: String
        public var title: String
        public var at: Double
        public init(url: String, title: String, at: Double) { self.url = url; self.title = title; self.at = at }
    }

    /// Most remembered pages kept.
    public static let visitedCap = 150

    /// Adds the internal pages among the tabs seen (address, title, private)
    /// to what is remembered, so a browser's own pages (brave://rewards) stay
    /// findable after their tab closes. Private windows are never kept.
    public static func remember(_ store: [String: Visited], seen: [(url: String, title: String, incognito: Bool)], now: Double) -> [String: Visited] {
        var next = store
        for page in seen where !page.incognito && isInternalPage(page.url) {
            let key = pageKey(page.url)
            let title = page.title.trimmingCharacters(in: .whitespaces)
            let old = next[key]
            let better = !title.isEmpty && title != page.url ? title : old?.title ?? ""
            if let old, old.url == page.url, old.title == better, now - old.at < 3600e3 { continue }
            next[key] = Visited(url: page.url, title: better, at: now)
        }
        if next.count > visitedCap {
            let kept = next.sorted { $0.value.at > $1.value.at }.prefix(visitedCap)
            next = Dictionary(uniqueKeysWithValues: kept.map { ($0.key, $0.value) })
        }
        return next
    }

    /// Remembered pages the list doesn't have already, newest first, as entries.
    public static func visitedEntries(_ store: [String: Visited], listed: [String]) -> [Entry] {
        let known = Set(listed.map(pageKey))
        return store.filter { !known.contains($0.key) }.sorted { $0.value.at > $1.value.at }.map { key, v in
            Entry(id: "page:" + v.url, kind: .browserPage, title: v.title.isEmpty ? v.url : v.title, detail: v.url,
                  keywords: "visited browser page settings")
        }
    }

    /// The chrome:// spelling of a page: the one address an extension may
    /// open in every Chromium browser, which sends it on to its own scheme.
    public static func chromeSpelling(_ url: String) -> String {
        guard let r = url.range(of: #"^[a-zA-Z]+://"#, options: .regularExpression) else { return url }
        return url.replacingCharacters(in: r, with: "chrome://")
    }

    /// A browser's name as a row's label says it: "Google Chrome" is "Chrome".
    public static func shortName(_ browser: String) -> String {
        switch browser {
        case "Google Chrome": "Chrome"
        case "Microsoft Edge": "Edge"
        default: browser.hasPrefix("Google Chrome ") ? "Chrome " + browser.dropFirst("Google Chrome ".count) : browser
        }
    }
}
