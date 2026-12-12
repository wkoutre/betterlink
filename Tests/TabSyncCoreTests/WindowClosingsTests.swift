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
        let first = c.first(session: "a", windowId: 7, last: true)
        #expect(first)
        #expect(c.count == 0)
    }

    @Test func windowsAndSessionsAreApart() {
        var c = WindowClosings()
        let a7 = c.first(session: "a", windowId: 7, last: false)
        let a8 = c.first(session: "a", windowId: 8, last: false)
        let b7 = c.first(session: "b", windowId: 7, last: false)
        let again = c.first(session: "a", windowId: 7, last: false)
        #expect(a7 && a8 && b7 && !again)
        #expect(c.count == 3)
    }
}
