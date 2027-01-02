import Foundation
import Testing
import TabSyncCore
@testable import BetterlinkCore

/// The Command Bar's ranking, typed addresses, actions and browser pages.
struct CommandBarTests {
    typealias E = CommandBar.Entry

    @Test func nothingTypedShowsTheActionsInOrder() {
        var c = CommandBar.Context()
        c.hasTab = true
        c.ops = ["reload", "duplicate"]
        let entries = [E(id: "t1", kind: .tab, title: "Inbox")] + CommandBar.actions(c)
        let shown = CommandBar.rank("  ", entries, canSearch: true).map(\.entry.id)
        #expect(shown == ["tab.copyCleanLink", "tab.copyLink", "tab.copyMarkdown", "tab.reload", "tab.duplicate", "tab.close",
                          "bar.clearLearned", "bar.shortcut"])
    }

    @Test func aTabBeatsAPageOnTheSameMatch() {
        let entries = [E(id: "p", kind: .browserPage, title: "History"), E(id: "t", kind: .tab, title: "History")]
        #expect(CommandBar.rank("hist", entries, canSearch: false).map(\.entry.id) == ["t", "p"])
    }

    @Test func aBetterMatchBeatsTheKindsOrder() {
        // "ext" starts "Extensions" but sits mid-word in the tab's title.
        let entries = [E(id: "t", kind: .tab, title: "Next steps"), E(id: "p", kind: .browserPage, title: "Extensions")]
        #expect(CommandBar.rank("ext", entries, canSearch: false).map(\.entry.id) == ["p", "t"])
    }

    @Test func letterInOrderMatchTheTitle() {
        let entries = [E(id: "b", kind: .browserPage, title: "Bookmark Manager"), E(id: "h", kind: .browserPage, title: "History")]
        let r = CommandBar.rank("bkm", entries, canSearch: false)
        #expect(r.map(\.entry.id) == ["b"])
        #expect(r[0].positions == [0, 3, 4])
    }

    @Test func keywordsFindButCountForLess() {
        let entries = [E(id: "s", kind: .setting, title: "Settings", keywords: "preferences"),
                       E(id: "x", kind: .setting, title: "Preferences")]
        #expect(CommandBar.rank("preferences", entries, canSearch: false).map(\.entry.id) == ["x", "s"])
    }

    @Test func aTypedAddressOpensFirstAndWordsSearchLast() {
        let entries = [E(id: "t", kind: .tab, title: "GitHub", detail: "github.com/wkoutre")]
        let a = CommandBar.rank("github.com", entries, canSearch: true)
        #expect(a.map(\.entry.kind) == [.open, .tab])
        #expect(a[0].entry.detail == "https://github.com")
        let w = CommandBar.rank("git", entries, canSearch: true)
        #expect(w.map(\.entry.kind) == [.tab, .search])
        #expect(w.last?.entry.title == "Search for \u{201C}git\u{201D}")
        #expect(CommandBar.rank("git", entries, canSearch: false).map(\.entry.kind) == [.tab])
    }

    @Test func addresses() {
        #expect(CommandBar.address("github.com/wkoutre/betterlink") == "https://github.com/wkoutre/betterlink")
        #expect(CommandBar.address("https://x.example/a b") == nil)
        #expect(CommandBar.address("HTTP://Example.com") == "HTTP://Example.com")
        #expect(CommandBar.address("localhost:3000/app") == "http://localhost:3000/app")
        #expect(CommandBar.address("192.168.1.10:8080") == "https://192.168.1.10:8080")
        #expect(CommandBar.address("chrome://settings") == "chrome://settings")
        for words in ["swift.", "v1.2", "release notes", "javascript:alert(1)", "data:text/html,x", "e.g", "localhostess", "https://"] {
            #expect(CommandBar.address(words) == nil, "\(words)")
        }
    }

    @Test func actionsFollowWhatTheTabAndBrowserCanDo() {
        #expect(CommandBar.actions(CommandBar.Context()).map(\.id) == ["bar.clearLearned", "bar.shortcut"])
        var c = CommandBar.Context()
        c.hasTab = true
        c.ops = ["mute", "newWindow"]
        c.audible = true
        c.canSave = true
        c.newTabPage = "chrome://newtab/"
        c.sidebarOn = true
        c.sidebarShown = true
        c.sendTo = ["Work (Google Chrome)"]
        #expect(CommandBar.actions(c).map(\.id) == ["tab.copyCleanLink", "tab.copyLink", "tab.copyMarkdown", "tab.favorite", "tab.mute",
                                                    "tab.newWindow", "tab.send.0", "tab.close", "sidebar.hide", "tab.above", "tab.below",
                                                    "bar.clearLearned", "bar.shortcut"])
        c.muted = true
        #expect(CommandBar.actions(c).contains { $0.id == "tab.unmute" && $0.title == "Unmute Tab" })
        // New Tab needs the open command; Traveler mutes a silent tab too.
        c.ops.insert("open")
        c.muted = false; c.audible = false
        #expect(CommandBar.actions(c).first?.id == "tab.new")
        #expect(CommandBar.actions(c).contains { $0.id == "tab.mute" })
    }

    @Test func browserPagesOnlyForChromium() {
        let pages = CommandBar.browserPages(.chromium)
        #expect(pages.count == CommandBar.chromiumRows.count)
        #expect(Set(pages.map(\.id)).count == pages.count)
        #expect(pages.allSatisfy { $0.detail.hasPrefix("chrome://") && $0.kind == .browserPage })
        // Traveler's whole list: its settings, browser and diagnostics pages.
        #expect(pages.count == 83)
        #expect(CommandBar.browserPages(.firefox).isEmpty)
    }

    /// "sett" on MAC-MINI-16 listed 20 browser pages before any betterlink
    /// page: every chrome://settings/… address matched. Pages match by name.
    @Test func browserPagesMatchByNameNotAddress() {
        let mine = CommandBar.Entry(id: "setting:tabs", kind: .setting, title: "Sidebar", detail: "betterlink", keywords: "settings sidebar")
        let out = CommandBar.rank("sett", CommandBar.browserPages(.chromium) + [mine], canSearch: false, limit: 20)
        #expect(out.contains { $0.entry.id == mine.id })
        #expect(out.first?.entry.title == "Settings")
        #expect(!out.contains { $0.entry.title == "Privacy and security" })
    }

    @Test func atMostTheLimitWithSearchKept() {
        let entries = (0..<10).map { E(id: "\($0)", kind: .tab, title: "Tab \($0)") }
        let r = CommandBar.rank("tab", entries, canSearch: true, limit: 4)
        #expect(r.count == 4 && r.last?.entry.kind == .search)
    }

    /// `bar search --limit 1` gave only the web search, whatever matched.
    @Test func aLimitOfOneGivesTheBestResult() {
        let entries = [E(id: "t", kind: .tab, title: "Tab")]
        #expect(CommandBar.rank("tab", entries, canSearch: true, limit: 1).map(\.entry.id) == ["t"])
        #expect(CommandBar.rank("nothing like it", entries, canSearch: true, limit: 1).map(\.entry.kind) == [.search])
    }

    /// What the Tabs extension opens (OPENABLE, bridge.js), and no script.
    @Test func whatTabsOpenTakes() {
        for url in ["https://a.test/x", "http://localhost:3000", "file:///Users/me/a.pdf", "chrome://settings/", "about:blank",
                    "chrome-extension://abc/options.html", "moz-extension://abc/options.html"] {
            #expect(CommandBar.openable(" \(url) ") == url)
        }
        for url in ["javascript:alert(1)", "data:text/html,x", "about:", "chrome:", "https://", "file:", "a.test", ""] {
            #expect(CommandBar.openable(url) == nil, "\(url)")
        }
    }

    /// Every action Traveler has, given a browser that runs everything.
    @Test func everyTravelerActionWhenTheBrowserCan() {
        var c = CommandBar.Context()
        c.hasTab = true; c.hasWindow = true; c.grouped = true
        c.ops = Set(Command.Op.allCases.map(\.rawValue))
        c.acts = ["pin", "hardReload", "back", "forward", "zoom", "discardBackground", "bookmark", "readLater", "restoreClosed",
                  "newWindow", "windowState", "closeWindow", "downloads", "deleteData", "extensions", "privacy", "site"]
        c.newTabPage = "chrome://newtab/"
        let ids = Set(CommandBar.actions(c).map(\.id))
        // Traveler's catalog.js ids, mapped to ours where it has one toggle and we name the state.
        let traveler = ["tab.new", "tab.close", "tab.reopen", "tab.duplicate", "tab.pin", "tab.mute", "tab.reload", "tab.hardReload",
                        "tab.back", "tab.forward", "tab.copyLink", "tab.copyMarkdown", "tab.bookmark", "tab.readLater", "tab.newWindow",
                        "tab.zoomIn", "tab.zoomOut", "tab.zoomReset", "tabs.closeOthers", "tabs.closeRight", "tabs.closeDuplicates",
                        "tabs.discard", "group.add", "group.remove", "group.collapseAll", "group.expandAll", "group.byDomain",
                        "win.new", "win.incognito", "win.merge", "win.fullscreen", "win.minimize", "win.close",
                        "dl.showLast", "dl.folder", "dl.clear", "data.clear", "ext.manage", "privacy.toggles", "site.permissions",
                        "bar.clearLearned", "bar.shortcut"]
        for id in traveler { #expect(ids.contains(id), "\(id)") }
        c.pinned = true
        #expect(CommandBar.actions(c).contains { $0.id == "tab.unpin" && $0.title == "Unpin Tab" })
    }

    /// With tab previews on, Next Tab and Previous Tab are the tab switcher's
    /// quick press: the rows say where each goes, Next first.
    @Test func previousAndNextSayWhereTheyGo() {
        var c = CommandBar.Context()
        c.hasTab = true; c.sidebarOn = true
        c.recentBack = true; c.recentForward = true
        let history = CommandBar.actions(c).filter { $0.id.hasPrefix("tab.recent") }
        #expect(history.map(\.id) == ["tab.recentBack", "tab.recentForward"])
        #expect(history.map(\.detail) == ["The tab you were on before", "The tab you went back from"])
        c.tabSwitcher = true
        let switcher = CommandBar.actions(c).filter { $0.id.hasPrefix("tab.recent") }
        #expect(switcher.map(\.id) == ["tab.recentForward", "tab.recentBack"])
        #expect(switcher.map(\.detail) == ["The tab you were on before", "The tab you used longest ago"])
    }

    /// What deletes or weakens opens a page that ends in a choice (Traveler's GUARDED).
    @Test func guardedActionsOpenAPage() {
        var c = CommandBar.Context()
        c.hasTab = true; c.hasWindow = true
        c.ops = Set(Command.Op.allCases.map(\.rawValue))
        c.acts = ["closeWindow", "downloads", "deleteData", "extensions", "privacy", "site"]
        let byId = Dictionary(uniqueKeysWithValues: CommandBar.actions(c).map { ($0.id, $0) })
        for id in CommandBarActions.guarded { #expect(byId[id]?.opens == true, "\(id)") }
    }

    @Test func scopesShowOnlyTheirKinds() {
        let entries = [E(id: "t", kind: .tab, title: "Docs", url: "https://d/"), E(id: "b", kind: .bookmark, title: "Docs mark", url: "https://b/"),
                       E(id: "h", kind: .history, title: "Docs old", url: "https://h/"), E(id: "a", kind: .action, title: "Docs action")]
        #expect(CommandBar.rank("docs", entries, canSearch: true, scope: .bookmarks).map(\.entry.id) == ["b"])
        #expect(CommandBar.rank("docs", entries, canSearch: true, scope: .history).map(\.entry.id) == ["h"])
        // Nothing typed in a scope lists everything it holds.
        #expect(CommandBar.rank("", entries, canSearch: true, scope: .tabs).map(\.entry.id) == ["t"])
        #expect(CommandBar.Scope.all.next() == .tabs && CommandBar.Scope.all.next(-1) == .history && CommandBar.Scope.history.next() == .all)
    }

    @Test func anOpenTabHidesItsBookmarkAndHistoryTwins() {
        let entries = [E(id: "t", kind: .tab, title: "Docs", url: "https://d/"), E(id: "b", kind: .bookmark, title: "Docs", url: "https://d/"),
                       E(id: "h1", kind: .history, title: "Other docs", url: "https://o/"), E(id: "h2", kind: .history, title: "Other docs", url: "https://o/")]
        #expect(CommandBar.rank("docs", entries, canSearch: false).map(\.entry.id) == ["t", "h1"])
    }

    @Test func settingsSearchUsesTheBrowsersOwnSearch() {
        let e = CommandBar.settingsSearch("cookies & site", browser: "Brave")
        #expect(e?.title == "Search Brave settings for \u{201C}cookies & site\u{201D}")
        #expect(e?.detail == "chrome://settings/?search=cookies%20%26%20site")
        #expect(CommandBar.settingsSearch("  ", browser: "Dia") == nil)
    }

    @Test func remembersTheBrowsersOwnPagesButNotPrivateOnes() {
        var store = CommandBar.remember([:], seen: [("brave://rewards/", "Rewards", false), ("brave://wallet/", "Wallet", true),
                                                    ("https://x.com/", "X", false), ("chrome://newtab/", "New Tab", false)], now: 1000)
        #expect(Array(store.keys) == ["chrome://rewards"])
        // A title that is only the address keeps the one known.
        store = CommandBar.remember(store, seen: [("brave://rewards/", "brave://rewards/", false)], now: 5_000_000)
        #expect(store["chrome://rewards"]?.title == "Rewards")
        let listed = CommandBar.visitedEntries(store, listed: [])
        #expect(listed.map(\.detail) == ["brave://rewards/"] && listed[0].kind == .browserPage)
        #expect(CommandBar.visitedEntries(store, listed: ["chrome://rewards"]).isEmpty)
        #expect(CommandBar.chromeSpelling("brave://rewards/") == "chrome://rewards/")
        #expect(CommandBar.isInternalPage("edge://settings/privacy") && !CommandBar.isInternalPage("chrome-extension://abc/x.html"))
    }

    @Test func browserNamesAsRowsSayThem() {
        #expect(CommandBar.shortName("Google Chrome") == "Chrome")
        #expect(CommandBar.shortName("Google Chrome Beta") == "Chrome Beta")
        #expect(CommandBar.shortName("Dia") == "Dia")
    }
}
