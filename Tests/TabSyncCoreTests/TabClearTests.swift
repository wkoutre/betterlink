import Testing
@testable import TabSyncCore

struct TabClearTests {
    private func tab(_ id: Int, active: Bool = false, pinned: Bool = false) -> Tab {
        Tab(id: id, windowId: 1, index: id, url: "https://e.com/\(id)", active: active, pinned: pinned)
    }

    @Test func closesTheLooseTabsButNotTheOneYouAreOn() {
        let tabs = [tab(1), tab(2, active: true), tab(3)]
        #expect(TabClear.closing(tabs, claimed: []).map(\.id) == [1, 3])
    }

    @Test func savedLinksTabsAndPinnedTabsStay() {
        let tabs = [tab(1, pinned: true), tab(2), tab(3), tab(4, active: true)]
        #expect(TabClear.closing(tabs, claimed: [3]).map(\.id) == [2])
    }

    @Test func nothingToClearWhenOnlyTheActiveTabIsLoose() {
        #expect(TabClear.closing([tab(1, active: true), tab(2)], claimed: [2]).isEmpty)
    }
}
