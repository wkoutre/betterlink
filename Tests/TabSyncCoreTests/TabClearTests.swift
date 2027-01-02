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

    /// The question stays up while the browser goes on: what was asked about
    /// and has since become the tab you are on, pinned, saved or closed isn't
    /// closed, and neither is a tab opened meanwhile.
    @Test func confirmingClosesOnlyWhatWouldStillBeCleared() {
        let asked = TabClear.closing([tab(1), tab(2), tab(3), tab(4), tab(5), tab(6, active: true)], claimed: [])
        let now = [tab(1), tab(2, active: true), tab(3, pinned: true), tab(4), tab(6), tab(7)]
        #expect(TabClear.confirmed(asked, now: now, claimed: [4]).map(\.id) == [1])
    }
}
