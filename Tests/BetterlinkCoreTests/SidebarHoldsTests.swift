import Foundation
import Testing
@testable import BetterlinkCore

struct SidebarHoldsTests {
    let mail = SavedLink(title: "Mail", url: "https://mail.example/")
    let docs = SavedLink(title: "Docs", url: "https://docs.example/home")
    func tab(_ id: Int, _ url: String) -> OpenTab { OpenTab(id: id, url: url) }

    @Test func aTabAtASavedAddressShowsWithItsLinkAndASecondOneStaysInTheList() {
        let r = LinkResolution(links: [mail, docs], tabs: [tab(1, "https://other.example/"), tab(2, "https://mail.example"),
                                                           tab(3, "https://mail.example/#top")])
        #expect(r.tab(for: mail.id) == 2)
        #expect(r.tab(for: docs.id) == nil)
        #expect(r.claimed == [2])
        #expect(r.away.isEmpty)
    }

    @Test func aHeldTabStaysWithItsLinkWhereverItNavigates() {
        var holds = LinkHolds()
        holds.hold(7, for: mail.id)
        // The saved address redirected to the inbox, and then a message was opened.
        let r = LinkResolution(links: [mail, docs], tabs: [tab(7, "https://mail.example/u/0/inbox/42"), tab(8, "https://x.example/")], holds: holds)
        #expect(r.tab(for: mail.id) == 7)
        #expect(r.isAway(mail.id))
        #expect(r.claimed == [7])
        // Back on the saved page: still its tab, no longer away.
        let home = LinkResolution(links: [mail], tabs: [tab(7, "https://mail.example/")], holds: holds)
        #expect(home.tab(for: mail.id) == 7)
        #expect(!home.isAway(mail.id))
    }

    @Test func aTabThatOnlyMatchedIsLetGoWhenItNavigatesAway() {
        let before = LinkResolution(links: [mail], tabs: [tab(4, "https://mail.example/")])
        #expect(before.tab(for: mail.id) == 4)
        let after = LinkResolution(links: [mail], tabs: [tab(4, "https://mail.example/settings")])
        #expect(after.tab(for: mail.id) == nil)
        #expect(after.claimed.isEmpty)
    }

    @Test func aHeldTabIsNotTakenByAnotherLinkWhoseAddressItIsOn() {
        var holds = LinkHolds()
        holds.hold(7, for: mail.id)
        // The mail tab wandered onto the docs page; docs has its own tab too.
        let r = LinkResolution(links: [mail, docs], tabs: [tab(7, "https://docs.example/home"), tab(9, "https://docs.example/home")], holds: holds)
        #expect(r.tab(for: mail.id) == 7)
        #expect(r.tab(for: docs.id) == 9)
        // Alone, the held tab still belongs to mail, and docs shows closed.
        let alone = LinkResolution(links: [mail, docs], tabs: [tab(7, "https://docs.example/home")], holds: holds)
        #expect(alone.tab(for: docs.id) == nil)
        #expect(alone.claimed == [7])
    }

    @Test func theHeldTabWinsOverAnEarlierTabAtTheSameAddress() {
        var holds = LinkHolds()
        holds.hold(5, for: mail.id)
        let r = LinkResolution(links: [mail], tabs: [tab(2, "https://mail.example/"), tab(5, "https://mail.example/inbox")], holds: holds)
        #expect(r.tab(for: mail.id) == 5)
        #expect(r.claimed == [5], "the look-alike stays in the tab list")
    }

    @Test func eachWindowResolvesItsOwnHeldTab() {
        var holds = LinkHolds()
        holds.hold(1, for: mail.id)
        holds.hold(2, for: mail.id)
        #expect(holds.tabs(heldBy: mail.id) == [1, 2])
        #expect(LinkResolution(links: [mail], tabs: [tab(1, "https://mail.example/a")], holds: holds).tab(for: mail.id) == 1)
        #expect(LinkResolution(links: [mail], tabs: [tab(2, "https://mail.example/b")], holds: holds).tab(for: mail.id) == 2)
        // Both dragged into one window: the first is the link's, the other is a plain tab.
        let both = LinkResolution(links: [mail], tabs: [tab(2, "https://mail.example/b"), tab(1, "https://mail.example/a")], holds: holds)
        #expect(both.tab(for: mail.id) == 2)
        #expect(both.claimed == [2])
    }

    @Test func aTabHeldForAnotherSidebarProfileIsAnOrdinaryTabHere() {
        var holds = LinkHolds()
        holds.hold(3, for: UUID()) // a link in a Sidebar Profile not shown now
        let r = LinkResolution(links: [mail], tabs: [tab(3, "https://mail.example/")], holds: holds)
        #expect(r.tab(for: mail.id) == 3)
        #expect(!r.isAway(mail.id))
    }

    @Test func twoLinksAtOneAddressTakeOneTabEach() {
        let twin = SavedLink(title: "Mail again", url: "https://mail.example/")
        let r = LinkResolution(links: [mail, twin], tabs: [tab(1, "https://mail.example/"), tab(2, "https://mail.example/")])
        #expect(r.tab(for: mail.id) == 1)
        #expect(r.tab(for: twin.id) == 2)
    }

    @Test func closedTabsAndRemovedLinksAreForgotten() {
        var holds = LinkHolds()
        holds.hold(1, for: mail.id)
        holds.hold(2, for: docs.id)
        let nothing = holds.prune(tabs: [1, 2, 3], links: [mail.id, docs.id])
        #expect(!nothing)
        let closed = holds.prune(tabs: [2, 3], links: [mail.id, docs.id])
        #expect(closed)
        #expect(holds.link(holding: 1) == nil)
        let removed = holds.prune(tabs: [2], links: [mail.id])
        #expect(removed)
        #expect(holds.isEmpty)
        holds.hold(4, for: mail.id)
        holds.hold(5, for: mail.id)
        holds.release(tab: 4)
        #expect(holds.tabs(heldBy: mail.id) == [5])
        holds.release(link: mail.id)
        #expect(holds.isEmpty)
    }

    @Test func heldTabsComeBackToTheirLinksAfterABrowserRestart() {
        var before = LinkHolds()
        before.hold(11, for: mail.id)
        before.hold(12, for: docs.id)
        let open = [tab(11, "https://mail.example/u/0/inbox"), tab(12, "https://docs.example/d/abc"), tab(13, "https://loose.example/")]
        let remembered = before.addresses(of: open)
        #expect(remembered == [mail.id: ["https://mail.example/u/0/inbox"], docs.id: ["https://docs.example/d/abc"]])

        // The browser restarts: the same pages, new tab ids. Docs was removed meanwhile.
        var after = LinkHolds()
        let restored = [tab(101, "https://loose.example/"), tab(102, "https://mail.example/u/0/inbox"), tab(103, "https://docs.example/d/abc")]
        after.restore(remembered, tabs: restored, links: [mail.id])
        #expect(after.link(holding: 102) == mail.id)
        #expect(after.link(holding: 103) == nil)
        let r = LinkResolution(links: [mail], tabs: restored, holds: after)
        #expect(r.tab(for: mail.id) == 102)
        #expect(r.isAway(mail.id))
    }

    @Test func restoreNeverTakesATabSomethingAlreadyHolds() {
        var holds = LinkHolds()
        holds.hold(1, for: docs.id)
        holds.restore([mail.id: ["https://a.example/"]], tabs: [tab(1, "https://a.example/"), tab(2, "https://a.example/")], links: [mail.id, docs.id])
        #expect(holds.link(holding: 1) == docs.id)
        #expect(holds.link(holding: 2) == mail.id)
    }

    @Test func repointSavesTheCurrentPageOverALinkOrAFavorite() {
        var p = SidebarProfile(name: "Primary")
        let folder = p.addFolder("Work")
        p.addLink(SavedLink(id: docs.id, title: "Docs", url: docs.url, icon: "data:old"), in: folder)
        p.addFavorite(mail)
        p.repoint(docs.id, to: "https://docs.example/d/abc", title: " Spec ", icon: "data:new")
        p.repoint(mail.id, to: "https://mail.example/u/1/")
        p.repoint(docs.id, to: "") // nothing to point at
        #expect(p.savedLink(docs.id) == SavedLink(id: docs.id, title: "Spec", url: "https://docs.example/d/abc", icon: "data:new"))
        #expect(p.savedLink(mail.id)?.url == "https://mail.example/u/1/")
        #expect(p.savedLink(mail.id)?.title == "Mail")
        #expect(p.savedLink(UUID()) == nil)
        #expect(SidebarLibrary(profiles: [p]).allLinkIDs == [mail.id, docs.id])
    }

    // MARK: - HoldLedger: across a browser restart

    func browser(_ session: String, _ tabs: [OpenTab], key: String = "profile-A") -> HoldLedger.Browser {
        HoldLedger.Browser(key: key, session: session, tabs: tabs)
    }

    @Test func quittingTheBrowserKeepsWhatWasHeldAndARestartBringsItBack() {
        let links: Set<UUID> = [mail.id, docs.id]
        let t0 = Date(timeIntervalSince1970: 1000)
        var ledger = HoldLedger()
        ledger.settle([browser("s1", [tab(1, "https://mail.example/")])], links: links, now: t0)
        ledger.hold(1, for: mail.id, in: "profile-A")
        let saved = ledger.settle([browser("s1", [tab(1, "https://mail.example/inbox/7")])], links: links, now: t0 + 5)
        #expect(saved)
        #expect(ledger.remembered == ["profile-A": [mail.id.uuidString: ["https://mail.example/inbox/7"]]])

        // Quit: the window's tabs go, then the browser. Nothing is forgotten.
        ledger.settle([browser("s1", [])], links: links, now: t0 + 500)
        ledger.settle([], links: links, now: t0 + 501)
        #expect(ledger.holds.isEmpty)
        #expect(ledger.remembered["profile-A"]?[mail.id.uuidString] == ["https://mail.example/inbox/7"])

        // Relaunch (a new HoldLedger, as after betterlink restarts too): the
        // extension connects before the tabs are back, then they arrive.
        var next = HoldLedger(remembered: ledger.remembered)
        next.settle([browser("s2", [])], links: links, now: t0 + 600)
        #expect(next.holds(for: "profile-A").isEmpty)
        next.settle([browser("s2", [tab(41, "https://other.example/"), tab(42, "https://mail.example/inbox/7")])], links: links, now: t0 + 603)
        #expect(next.holds(for: "profile-A").link(holding: 42) == mail.id)
        #expect(next.holds(for: "profile-A").link(holding: 41) == nil)
    }

    @Test func aTabThatDidNotComeBackIsForgottenAfterTheGracePeriod() {
        let t0 = Date(timeIntervalSince1970: 1000)
        var ledger = HoldLedger(remembered: ["profile-A": [mail.id.uuidString: ["https://mail.example/inbox/7"]]])
        ledger.settle([browser("s2", [tab(1, "https://x.example/")])], links: [mail.id], now: t0)
        #expect(ledger.remembered["profile-A"] != nil)
        let changed = ledger.settle([browser("s2", [tab(1, "https://x.example/")])], links: [mail.id], now: t0 + HoldLedger.grace + 1)
        #expect(changed)
        #expect(ledger.remembered.isEmpty)
        // Much later a tab at that address is just a tab.
        ledger.settle([browser("s2", [tab(1, "https://x.example/"), tab(2, "https://mail.example/inbox/7")])], links: [mail.id], now: t0 + 900)
        #expect(ledger.holds(for: "profile-A").isEmpty)
    }

    /// #48: History › Recently Closed brings a window back with new tab ids; its links take their tabs back.
    @Test func aReopenedWindowGivesItsLinksTheirTabsBack() {
        let t0 = Date(timeIntervalSince1970: 1000)
        let links: Set<UUID> = [mail.id, docs.id]
        var ledger = HoldLedger()
        let other = tab(3, "https://mail.example/inbox/7") // another window, same page
        let held = [tab(5, "https://mail.example/inbox/7"), tab(6, "https://docs.example/b")]
        ledger.settle([browser("s1", [other] + held)], links: links, now: t0)
        ledger.hold(5, for: mail.id, in: "profile-A")
        ledger.hold(6, for: docs.id, in: "profile-A")
        ledger.settle([browser("s1", [other] + held)], links: links, now: t0 + 1)
        // Tab 6 is closed on its own; then the window goes (no word of a single close for tab 5).
        ledger.closed(tab: 6, in: "profile-A")
        ledger.settle([browser("s1", [other])], links: links, now: t0 + 10)
        // The older tab at the same page is not taken.
        #expect(ledger.holds(for: "profile-A").link(holding: 3) == nil)
        // Reopened a minute later: new ids, the same pages.
        let back = [tab(11, "https://mail.example/inbox/7"), tab(12, "https://docs.example/b")]
        ledger.settle([browser("s1", [other] + back)], links: links, now: t0 + 70)
        #expect(ledger.holds(for: "profile-A").link(holding: 11) == mail.id)
        // Closed on its own: that link let go for good.
        #expect(ledger.holds(for: "profile-A").link(holding: 12) == nil)
    }

    @Test func aWindowReopenedLongAfterIsJustNewTabs() {
        let t0 = Date(timeIntervalSince1970: 1000)
        var ledger = HoldLedger()
        ledger.settle([browser("s1", [tab(5, "https://mail.example/a")])], links: [mail.id], now: t0)
        ledger.hold(5, for: mail.id, in: "profile-A")
        ledger.settle([browser("s1", [tab(5, "https://mail.example/a")])], links: [mail.id], now: t0 + 1)
        ledger.settle([browser("s1", [tab(1, "https://x.example/")])], links: [mail.id], now: t0 + 2)
        ledger.settle([browser("s1", [tab(1, "https://x.example/"), tab(9, "https://mail.example/a")])], links: [mail.id],
                      now: t0 + 3 + HoldLedger.reopenWait)
        #expect(ledger.holds(for: "profile-A").link(holding: 9) == nil)
    }

    /// #48: a slow restart keeps links looking while tabs are still coming back.
    @Test func aSlowRestartKeepsLookingWhileTabsKeepComing() {
        let t0 = Date(timeIntervalSince1970: 1000)
        var ledger = HoldLedger(remembered: ["profile-A": [mail.id.uuidString: ["https://mail.example/inbox/7"]]])
        ledger.settle([browser("s2", [tab(1, "https://x.example/")])], links: [mail.id], now: t0)
        ledger.settle([browser("s2", [tab(1, "https://x.example/"), tab(2, "https://y.example/")])], links: [mail.id], now: t0 + 50)
        ledger.settle([browser("s2", [tab(1, "https://x.example/"), tab(2, "https://y.example/"), tab(3, "https://z.example/")])],
                      links: [mail.id], now: t0 + 100)
        #expect(ledger.remembered["profile-A"] != nil)
        ledger.settle([browser("s2", [tab(1, "https://x.example/"), tab(2, "https://y.example/"), tab(3, "https://z.example/"),
                                       tab(4, "https://mail.example/inbox/7")])], links: [mail.id], now: t0 + 140)
        #expect(ledger.holds(for: "profile-A").link(holding: 4) == mail.id)
    }

    @Test func linksStopLookingAfterTheLongestRestoreWhateverArrives() {
        let t0 = Date(timeIntervalSince1970: 1000)
        var ledger = HoldLedger(remembered: ["profile-A": [mail.id.uuidString: ["https://mail.example/inbox/7"]]])
        var open = [tab(1, "https://x.example/")]
        ledger.settle([browser("s2", open)], links: [mail.id], now: t0)
        var t = 0.0
        while t < HoldLedger.longestRestore + 30 {
            t += 30
            open.append(tab(open.count + 1, "https://n\(open.count).example/"))
            ledger.settle([browser("s2", open)], links: [mail.id], now: t0 + t)
        }
        #expect(ledger.remembered.isEmpty)
    }

    @Test func closingTheHeldTabByHandForgetsItButClosingItsWindowDoesNot() {
        let t0 = Date(timeIntervalSince1970: 1000)
        var ledger = HoldLedger()
        let open = [tab(1, "https://mail.example/a"), tab(2, "https://docs.example/b")]
        ledger.settle([browser("s1", open)], links: [mail.id, docs.id], now: t0)
        ledger.hold(1, for: mail.id, in: "profile-A")
        ledger.hold(2, for: docs.id, in: "profile-A")
        ledger.settle([browser("s1", open)], links: [mail.id, docs.id], now: t0 + 100)
        #expect(ledger.remembered["profile-A"]?.count == 2)

        // Tab 1 is closed on its own: the app hears that before the tab list changes.
        let forgot = ledger.closed(tab: 1, in: "profile-A")
        #expect(forgot)
        // Tab 2 goes with its window: no word of a single close.
        ledger.settle([browser("s1", [])], links: [mail.id, docs.id], now: t0 + 101)
        #expect(ledger.remembered == ["profile-A": [docs.id.uuidString: ["https://docs.example/b"]]])
        let nothing = ledger.closed(tab: 99, in: "profile-A")
        #expect(!nothing)
    }

    @Test func aRemovedLinkAndAPrivateTabAreNeverRemembered() {
        let t0 = Date(timeIntervalSince1970: 1000)
        var ledger = HoldLedger()
        // Tab 2 is in a private window: known as open, but not offered for holding.
        let b = HoldLedger.Browser(key: "profile-A", session: "s1", tabs: [tab(1, "https://mail.example/a")], allTabs: [1, 2])
        ledger.settle([b], links: [mail.id, docs.id], now: t0)
        ledger.hold(1, for: mail.id, in: "profile-A")
        ledger.hold(2, for: docs.id, in: "profile-A")
        ledger.settle([b], links: [mail.id, docs.id], now: t0 + 1)
        #expect(ledger.remembered == ["profile-A": [mail.id.uuidString: ["https://mail.example/a"]]])
        // The link is deleted from the sidebar.
        ledger.settle([b], links: [docs.id], now: t0 + 2)
        #expect(ledger.remembered.isEmpty)
        #expect(ledger.holds(for: "profile-A").link(holding: 1) == nil)
    }

    @Test func twoBrowserProfilesKeepTheirOwnHolds() {
        let t0 = Date(timeIntervalSince1970: 1000)
        var ledger = HoldLedger()
        let a = browser("s1", [tab(1, "https://mail.example/")], key: "A"), b = browser("s2", [tab(1, "https://docs.example/home")], key: "B")
        ledger.settle([a, b], links: [mail.id, docs.id], now: t0)
        ledger.hold(1, for: mail.id, in: "A")
        ledger.hold(1, for: docs.id, in: "B")
        ledger.settle([a, b], links: [mail.id, docs.id], now: t0 + 1)
        #expect(ledger.holds(for: "A").link(holding: 1) == mail.id)
        #expect(ledger.holds(for: "B").link(holding: 1) == docs.id)
        // B quits; A is untouched and B's address is kept for later.
        ledger.settle([a], links: [mail.id, docs.id], now: t0 + 2)
        #expect(ledger.holds(for: "B").isEmpty)
        #expect(ledger.holds(for: "A").link(holding: 1) == mail.id)
        #expect(ledger.remembered["B"]?[docs.id.uuidString] == ["https://docs.example/home"])
    }

    @Test func aLinkWithoutAnIconLearnsItFromItsOpenTabOnce() {
        var p = SidebarProfile(name: "Primary")
        let folder = p.addFolder("Work")
        p.addLink(docs, in: folder)
        p.addFavorite(mail)
        let kept = SavedLink(title: "Has one", url: "https://kept.example/", icon: "data:image/png;base64,KEPT")
        p.addLink(kept)
        let fromTabs = [docs.id: "data:image/png;base64,DOCS", mail.id: "https://mail.example/favicon.ico",
                        kept.id: "data:image/png;base64,NEW", UUID(): "data:image/png;base64,GONE"]
        // Only an inline icon, only for a link that has none.
        let todo = p.iconsToLearn(from: fromTabs)
        #expect(todo == [docs.id: "data:image/png;base64,DOCS"])
        let changed = p.learnIcons(todo)
        #expect(changed)
        #expect(p.savedLink(docs.id)?.icon == "data:image/png;base64,DOCS")
        #expect(p.savedLink(mail.id)?.icon == nil)
        #expect(p.savedLink(kept.id)?.icon == "data:image/png;base64,KEPT")
        #expect(p.iconsToLearn(from: fromTabs).isEmpty, "nothing left to learn, so nothing is written again")
        let again = p.learnIcons(todo)
        #expect(!again)
    }

    @Test func anAddressIsParsedOnceHoweverOftenItIsCompared() {
        var parses = 0
        let address = "https://Count.Example/once/#\(UUID().uuidString)"
        for _ in 0..<50 { _ = PageKeys.key(address) { parses += 1; return SavedLink.computeKey($0) } }
        #expect(parses == 1)
        #expect(SavedLink.key(address) == SavedLink.computeKey(address))
        #expect(PageKeys.count <= PageKeys.limit)
    }

    /// The sidebar works this out on every tab event. With 300 tabs and 200
    /// saved links the old way (compare every link with every tab, for every
    /// tab row) parsed tens of millions of addresses; one pass must stay well
    /// under a frame's worth of work, with room for a slow CI machine.
    @Test func aHeavySessionResolvesInOnePass() {
        let links = (0..<200).map { SavedLink(title: "L\($0)", url: "https://site\($0).example/page") }
        let tabs = (0..<300).map { OpenTab(id: $0, url: "https://site\($0 % 250).example/page#\($0)") }
        var holds = LinkHolds()
        for i in 0..<50 { holds.hold(i, for: links[199 - i].id) }
        _ = LinkResolution(links: links, tabs: tabs, holds: holds) // fills the address table
        let start = Date()
        var r = LinkResolution()
        for _ in 0..<20 { r = LinkResolution(links: links, tabs: tabs, holds: holds) }
        let each = Date().timeIntervalSince(start) / 20
        #expect(each < 0.02, "one resolve took \(each * 1000) ms")
        #expect(r.tabs.count == 200)
        #expect(r.claimed.count == 200)
        #expect(r.away.count == 50)
    }
}
