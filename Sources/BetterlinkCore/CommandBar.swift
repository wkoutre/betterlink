import Foundation
import TabSyncCore

/// The Command Bar: one panel that finds and does, as you type. It holds open
/// tabs in every attached browser and profile, the front window's saved links
/// and Favorites, actions on the tab you are on, the browser's own pages
/// (settings, history, extensions…) and betterlink's own pages. A typed
/// address opens it; anything else can be searched for.
///
/// Everything here is data and ranking, so it is unit tested; the app builds
/// the entries it can act on (`CommandBarPanel`), and `betterlink bar search`
/// shows the same results to an agent.
public enum CommandBar {
    public enum Kind: String, Sendable, CaseIterable, Codable {
        /// The typed text is an address: open it.
        case open
        case tab
        /// A saved link or Favorite of the front window's Sidebar Profile.
        case saved
        /// Something done to the tab you are on, the window or the sidebar.
        case action
        /// A page of betterlink's window.
        case setting
        /// One of the browser's own pages (chrome://settings and the like).
        case browserPage = "browser-page"
        /// Search the web for the typed text, in a new tab.
        case search

        /// What a row says it is, after its title.
        public var label: String {
            switch self {
            case .open: "Open"
            case .tab: "Tab"
            case .saved: "Saved"
            case .action: "Action"
            case .setting: "betterlink"
            case .browserPage: "Browser"
            case .search: "Search"
            }
        }

        /// Added to a match's score, so on a tie a tab comes before a saved
        /// link, an action before a page. Small against a better match.
        var bias: Double {
            switch self {
            case .open, .search: 0
            case .tab: 8
            case .saved: 6
            case .action: 4
            case .setting: 2
            case .browserPage: 0
            }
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

        public init(id: String, kind: Kind, title: String, detail: String = "", keywords: String = "") {
            self.id = id; self.kind = kind; self.title = title; self.detail = detail; self.keywords = keywords
        }
    }

    /// An entry in the results, with its title's matched characters.
    public struct Result: Equatable, Sendable {
        public var entry: Entry
        public var positions: [Int]
    }

    /// What the bar shows for `query`, best first, at most `limit`:
    /// - nothing typed: the actions, in the order given (what can be done to
    ///   the tab you are on);
    /// - an address typed: "Open" it first, then the matches;
    /// - else the matches, then "Search for" the text when `canSearch`.
    /// Ties keep the order the entries were given in.
    public static func rank(_ query: String, _ entries: [Entry], canSearch: Bool, limit: Int = 50) -> [Result] {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let words = FuzzyMatch.words(text)
        if words.isEmpty {
            return entries.filter { $0.kind == .action }.prefix(limit).map { Result(entry: $0, positions: []) }
        }
        var scored: [(score: Double, at: Int, result: Result)] = []
        for (i, e) in entries.enumerated() {
            // A browser page is found by its name, not its address: every
            // chrome://settings/… page would otherwise match "settings".
            let detail = e.kind == .browserPage ? "" : e.detail
            guard let hit = FuzzyMatch.match(words, title: e.title, detail: detail, keywords: e.keywords) else { continue }
            scored.append((hit.score + e.kind.bias, i, Result(entry: e, positions: hit.positions)))
        }
        var out = scored.sorted { $0.score != $1.score ? $0.score > $1.score : $0.at < $1.at }.map(\.result)
        if let url = address(text) {
            out.insert(Result(entry: Entry(id: "open", kind: .open, title: "Open \(TabSearch.shown(url))", detail: url), positions: []), at: 0)
        } else if canSearch {
            out = Array(out.prefix(limit - 1))
            out.append(Result(entry: Entry(id: "search", kind: .search, title: "Search for \u{201C}\(text)\u{201D}", detail: text), positions: []))
        }
        return Array(out.prefix(limit))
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

    // MARK: - Actions

    /// What the bar knows of where you are, to offer only what can be done.
    public struct Context: Equatable, Sendable {
        /// A tab is in front of the window the bar opened over.
        public var hasTab = false
        /// The commands that browser's Tabs extension runs (`BrowserSession.ops`).
        public var ops: Set<String> = []
        public var muted = false
        public var audible = false
        /// The tab can become a Favorite: the window has a Sidebar Profile
        /// with room, and the tab isn't a saved link's already.
        public var canSave = false
        /// The browser opens its own new tab page by address (Chromium, Firefox).
        public var newTabPage: String?
        /// The sidebar is on, and whether the window's is showing.
        public var sidebarOn = false
        public var sidebarShown = false
        /// Other browser profiles a tab can be sent to, as the tab menu names them.
        public var sendTo: [String] = []
        public init() {}
    }

    /// The actions for `c`, in the order shown with nothing typed. Each id is
    /// what the app runs (`CommandBarPanel.run`).
    public static func actions(_ c: Context) -> [Entry] {
        var out: [Entry] = []
        func add(_ id: String, _ title: String, _ detail: String = "", _ keywords: String = "") {
            out.append(Entry(id: id, kind: .action, title: title, detail: detail, keywords: keywords))
        }
        if let page = c.newTabPage { add("tab.new", "New Tab", "", "open create blank " + page) }
        if c.hasTab {
            add("tab.copyCleanLink", "Copy Clean Link", "The address without trackers such as utm_source", "url clipboard share super copy tracking")
            add("tab.copyLink", "Copy Link", "", "url address clipboard")
            if c.canSave { add("tab.favorite", "Add Tab to Favorites", "", "save pin bookmark star") }
            if c.ops.contains("reload") { add("tab.reload", "Reload Tab", "", "refresh") }
            if c.ops.contains("duplicate") { add("tab.duplicate", "Duplicate Tab", "", "clone copy") }
            if c.ops.contains("mute"), c.audible || c.muted {
                add(c.muted ? "tab.unmute" : "tab.mute", c.muted ? "Unmute Tab" : "Mute Tab", "", "sound audio silence")
            }
            if c.ops.contains("newWindow") { add("tab.newWindow", "Move Tab to New Window", "", "detach pop out tear off") }
            for (i, name) in c.sendTo.enumerated() {
                add("tab.send.\(i)", "Send Tab to \(name)", "Opens it there and closes it here", "move profile browser")
            }
            add("tab.close", "Close Tab", "", "remove")
        }
        if c.sidebarOn {
            add(c.sidebarShown ? "sidebar.hide" : "sidebar.show", c.sidebarShown ? "Hide Sidebar" : "Show Sidebar", "", "toggle sidebar panel")
        }
        return out
    }

    // MARK: - Browser pages

    /// A Chromium browser's own pages (Chrome, Brave, Edge, Dia, Arc and the
    /// rest open chrome:// addresses as their own). [address, title, keywords]
    static let chromiumRows: [(String, String, String)] = [
        ("chrome://settings/", "Settings", "preferences options"),
        ("chrome://settings/people", "You and Google", "sync account sign in"),
        ("chrome://settings/autofill", "Autofill and passwords", "forms"),
        ("chrome://password-manager/passwords", "Password Manager", "logins credentials passkeys"),
        ("chrome://settings/payments", "Payment methods", "credit cards wallet"),
        ("chrome://settings/privacy", "Privacy and security", ""),
        ("chrome://settings/clearBrowserData", "Delete browsing data", "clear cache cookies history"),
        ("chrome://settings/cookies", "Third-party cookies", "tracking"),
        ("chrome://settings/security", "Security", "safe browsing https dns"),
        ("chrome://settings/content", "Site settings", "permissions camera microphone location notifications"),
        ("chrome://settings/content/all", "All sites: permissions and data", "storage cookies per site"),
        ("chrome://settings/performance", "Performance", "memory saver energy battery"),
        ("chrome://settings/appearance", "Appearance", "theme toolbar home button bookmarks bar font size zoom"),
        ("chrome://settings/search", "Search engine", "default google"),
        ("chrome://settings/searchEngines", "Manage search engines", "site search shortcuts keywords"),
        ("chrome://settings/defaultBrowser", "Default browser", ""),
        ("chrome://settings/onStartup", "On startup", "continue where you left off"),
        ("chrome://settings/languages", "Languages", "spell check translate"),
        ("chrome://settings/downloads", "Download settings", "location ask where to save"),
        ("chrome://settings/accessibility", "Accessibility settings", "captions caret focus"),
        ("chrome://settings/system", "System", "hardware acceleration proxy background apps"),
        ("chrome://settings/reset", "Reset settings", "restore defaults"),
        ("chrome://settings/help", "About the browser", "version update"),
        ("chrome://history/", "History", "visited"),
        ("chrome://history/syncedTabs", "Tabs from other devices", "synced phone"),
        ("chrome://downloads/", "Downloads", "files"),
        ("chrome://bookmarks/", "Bookmark Manager", "favorites"),
        ("chrome://extensions/", "Extensions", "add-ons plugins"),
        ("chrome://extensions/shortcuts", "Extension keyboard shortcuts", "hotkeys keybindings"),
        ("chrome://flags/", "Experiments", "flags experimental features"),
        ("chrome://version/", "Version", "build profile path command line"),
        ("chrome://inspect/", "Inspect devices", "devtools remote debugging service workers"),
        ("chrome://gpu/", "GPU", "graphics hardware acceleration"),
        ("chrome://net-internals/", "Net internals", "dns sockets hsts proxy"),
    ]

    /// The browser's pages for a browser of `family`; none for Safari and
    /// Firefox, whose own pages an extension can't open.
    public static func browserPages(_ family: Browser.Family) -> [Entry] {
        guard family == .chromium else { return [] }
        return chromiumRows.map { Entry(id: "page:" + $0.0, kind: .browserPage, title: $0.1, detail: $0.0, keywords: $0.2 + " browser chrome") }
    }
}
