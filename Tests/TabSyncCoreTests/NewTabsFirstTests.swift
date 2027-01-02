import Testing
@testable import TabSyncCore

@Suite struct NewTabsFirstTests {
    @Test func onlyABlankNewTabPageCounts() {
        #expect(NewTabsFirst.isNewTabPage("chrome://newtab/"))
        #expect(NewTabsFirst.isNewTabPage("chrome://new-tab-page/"))
        #expect(NewTabsFirst.isNewTabPage("brave://newtab"))
        // Firefox's, as it reports it (read from Firefox 162), and its private windows'.
        #expect(NewTabsFirst.isNewTabPage("about:newtab"))
        #expect(NewTabsFirst.isNewTabPage("favorites://"))
        #expect(NewTabsFirst.isNewTabPage("about:privatebrowsing"))
        #expect(!NewTabsFirst.isNewTabPage("about:settings"))
        #expect(!NewTabsFirst.isNewTabPage(""))
        #expect(!NewTabsFirst.isNewTabPage("https://newtab.example.com/"))
        #expect(!NewTabsFirst.isNewTabPage("chrome://settings/"))
        #expect(!NewTabsFirst.isNewTabPage("about:blank"))
    }

    /// Safari's events for ⌘T, as read from Safari 27: no address at first.
    @Test func aTabWithoutAnAddressIsNewOnceItSaysSo() {
        var w = NewTabsFirst.Watch()
        func event(_ kind: String, _ id: Int, _ url: String) -> Inbound {
            var m = Inbound(type: "event"); m.kind = kind; m.tab = Tab(id: id, windowId: 1, index: 3, url: url); return m
        }
        #expect(w.opened(event("tabCreated", 1, ""), session: "s") == nil)
        #expect(w.opened(event("tabUpdated", 1, ""), session: "s") == nil)
        #expect(w.opened(event("tabUpdated", 1, "favorites://"), session: "other") == nil)
        #expect(w.opened(event("tabUpdated", 1, "favorites://"), session: "s")?.id == 1)
        // Once: going back to the start page later moves nothing.
        #expect(w.opened(event("tabUpdated", 1, "favorites://"), session: "s") == nil)
        // A tab a link opened is no new tab, also when it shows the start page afterwards.
        #expect(w.opened(event("tabCreated", 2, ""), session: "s") == nil)
        #expect(w.opened(event("tabUpdated", 2, "https://a.example/"), session: "s") == nil)
        #expect(w.opened(event("tabUpdated", 2, "favorites://"), session: "s") == nil)
        // The others say it with the tab.
        #expect(w.opened(event("tabCreated", 3, "chrome://newtab/"), session: "s")?.id == 3)
        // Closed before it had an address.
        #expect(w.opened(event("tabCreated", 4, ""), session: "s") == nil)
        var gone = Inbound(type: "event"); gone.kind = "tabRemoved"; gone.tabId = 4
        #expect(w.opened(gone, session: "s") == nil)
        #expect(w.opened(event("tabUpdated", 4, "favorites://"), session: "s") == nil)
    }

    @Test func aNewTabGoesUnderThePinnedOnes() {
        let t = Tab(id: 9, windowId: 1, index: 7, url: "chrome://newtab/")
        #expect(NewTabsFirst.index(for: t, pinnedInWindow: 2) == 2)
        #expect(NewTabsFirst.index(for: t, pinnedInWindow: 0) == 0)
    }

    @Test func countsAWindowsPinnedTabs() {
        var store = TabStore()
        let tabs = [Tab(id: 1, windowId: 5, index: 0, pinned: true), Tab(id: 2, windowId: 5, index: 1, pinned: true),
                    Tab(id: 3, windowId: 5, index: 2), Tab(id: 4, windowId: 6, index: 0)]
        var snap = Inbound(type: "snapshot")
        snap.seq = 1
        snap.windows = [SnapshotWindow(id: 5, focused: true, tabs: tabs.filter { $0.windowId == 5 }),
                        SnapshotWindow(id: 6, focused: false, tabs: tabs.filter { $0.windowId == 6 })]
        store.apply(snap)
        #expect(NewTabsFirst.pinned(in: store, window: 5) == 2)
        #expect(NewTabsFirst.pinned(in: store, window: 6) == 0)
        #expect(NewTabsFirst.pinned(in: store, window: 99) == 0)
    }

    @Test func aTabAlreadyThereOrPinnedOrGroupedStays() {
        #expect(NewTabsFirst.index(for: Tab(id: 1, windowId: 1, index: 2), pinnedInWindow: 2) == nil)
        #expect(NewTabsFirst.index(for: Tab(id: 1, windowId: 1, index: 5, pinned: true), pinnedInWindow: 2) == nil)
        #expect(NewTabsFirst.index(for: Tab(id: 1, windowId: 1, index: 5, groupId: 4), pinnedInWindow: 2) == nil)
    }
}
