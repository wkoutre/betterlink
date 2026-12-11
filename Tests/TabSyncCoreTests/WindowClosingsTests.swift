import Testing
@testable import TabSyncCore

@Suite struct WindowClosingsTests {
    /// A 15-tab window: 15 tabRemoved with isWindowClosing, then windowRemoved.
    @Test func aWindowWithManyTabsIsLetGoOnce() {
        var c = WindowClosings()
        var lets = 0
        for _ in 0..<15 where c.first(session: "a", windowId: 7, last: false) { lets += 1 }
        if c.first(session: "a", windowId: 7, last: true) { lets += 1 }
        #expect(lets == 1)
        #expect(c.count == 0)
    }

    /// ⌘W on a window's last tab: its tabRemoved doesn't say the window is
    /// closing, so windowRemoved is the only word, and it counts.
    @Test func aWindowClosedByItsLastTabIsLetGoByWindowRemoved() {
        var c = WindowClosings()
        #expect(c.first(session: "a", windowId: 7, last: true))
        #expect(c.count == 0)
    }

    @Test func windowsAndSessionsAreApart() {
        var c = WindowClosings()
        #expect(c.first(session: "a", windowId: 7, last: false))
        #expect(c.first(session: "a", windowId: 8, last: false))
        #expect(c.first(session: "b", windowId: 7, last: false))
        #expect(!c.first(session: "a", windowId: 7, last: false))
        #expect(c.count == 3)
    }
}
