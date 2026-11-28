import Testing
@testable import TabSyncCore

struct PlaceRefreshTests {
    private func session(_ path: String, pid: Int, browser: String = "Dia") -> BrowserSession {
        var s = BrowserSession(socketPath: path)
        s.browserPid = pid
        s.browser = browser
        var m = Inbound(type: "snapshot"); m.seq = 1
        m.windows = [SnapshotWindow(id: 1, focused: true, tabs: [], left: 91, top: 30, width: 1966, height: 1255)]
        s.store.apply(m)
        return s
    }
    private func moved(_ s: inout BrowserSession) {
        var m = Inbound(type: "event"); m.kind = "windowBounds"; m.seq = 2; m.windowId = 1
        m.left = 280; m.top = 30; m.width = 1776; m.height = 1255
        s.store.apply(m)
    }

    /// Nick's laptop (Dia, two Spaces in one window): the sidebar narrowed the
    /// window to start at 280, Dia said nothing, and both profiles' lists
    /// still had it at 91 and 1966 wide.
    @Test func aBrowserThatNeverSaysWhereItsWindowsMovedIsAskedEveryProfile() {
        let primary = session("/dia-primary", pid: 1992), uniswap = session("/dia-uniswap", pid: 1992)
        #expect(PlaceRefresh.sessions(pid: 1992, app: "Dia", in: [primary, uniswap]) == ["/dia-primary", "/dia-uniswap"])
    }

    @Test func aBrowserThatSaysWhereItsWindowsMovedIsNotAsked() {
        var chrome = session("/chrome", pid: 7, browser: "Google Chrome")
        #expect(chrome.store.tellsMoves == false)
        moved(&chrome)
        #expect(chrome.store.tellsMoves)
        #expect(chrome.store.windows[1]?.bounds == WindowBounds(left: 280, top: 30, width: 1776, height: 1255))
        #expect(PlaceRefresh.sessions(pid: 7, app: "Google Chrome", in: [chrome]).isEmpty)
    }

    @Test func onlyTheBrowserOfTheWindowThatMovedIsAsked() {
        let dia = session("/dia", pid: 1992), other = session("/other-dia", pid: 2000)
        #expect(PlaceRefresh.sessions(pid: 1992, app: "Dia", in: [dia, other]) == ["/dia"])
    }

    /// One still waiting for its first list gets it anyway.
    @Test func aSessionWithoutItsFirstListIsNotAsked() {
        var s = BrowserSession(socketPath: "/new")
        s.browserPid = 1992
        s.browser = "Dia"
        #expect(PlaceRefresh.sessions(pid: 1992, app: "Dia", in: [s]).isEmpty)
    }
}
