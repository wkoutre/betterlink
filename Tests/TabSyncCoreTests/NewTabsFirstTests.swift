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
