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
        #expect(shown == ["tab.copyCleanLink", "tab.copyLink", "tab.reload", "tab.duplicate", "tab.close"])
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
        #expect(CommandBar.actions(CommandBar.Context()).isEmpty)
        var c = CommandBar.Context()
        c.hasTab = true
        c.ops = ["mute", "newWindow"]
        c.audible = true
        c.canSave = true
        c.newTabPage = "chrome://newtab/"
        c.sidebarOn = true
        c.sidebarShown = true
        c.sendTo = ["Work (Google Chrome)"]
        #expect(CommandBar.actions(c).map(\.id) == ["tab.new", "tab.copyCleanLink", "tab.copyLink", "tab.favorite", "tab.mute",
                                                    "tab.newWindow", "tab.send.0", "tab.close", "sidebar.hide"])
        c.muted = true
        #expect(CommandBar.actions(c).contains { $0.id == "tab.unmute" && $0.title == "Unmute Tab" })
        // A silent tab offers no mute.
        c.muted = false; c.audible = false
        #expect(!CommandBar.actions(c).contains { $0.id.hasPrefix("tab.mute") || $0.id == "tab.unmute" })
    }

    @Test func browserPagesOnlyForChromium() {
        let pages = CommandBar.browserPages(.chromium)
        #expect(pages.count == CommandBar.chromiumRows.count)
        #expect(Set(pages.map(\.id)).count == pages.count)
        #expect(pages.allSatisfy { $0.detail.hasPrefix("chrome://") && $0.kind == .browserPage })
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
}
