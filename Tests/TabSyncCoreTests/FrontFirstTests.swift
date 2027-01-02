import Foundation
import Testing
@testable import TabSyncCore

@Suite struct FrontFirstTests {
    static let left = WindowBounds(left: 0, top: 30, width: 800, height: 900)
    static let right = WindowBounds(left: 820, top: 30, width: 800, height: 900)

    func session(_ browser: String, _ path: String, pid: Int, at b: WindowBounds, focused: Bool = false) -> BrowserSession {
        var s = BrowserSession(socketPath: path)
        s.browser = browser
        s.browserPid = pid
        var m = Inbound(type: "snapshot")
        m.seq = 1
        m.windows = [SnapshotWindow(id: 1, focused: focused, tabs: [Tab(id: 1, windowId: 1)],
                                    left: b.left, top: b.top, width: b.width, height: b.height)]
        s.store.apply(m)
        return s
    }

    /// `tabs open` from a terminal: no browser window is focused, and Dia's
    /// window is above Brave's.
    @Test func withNoFocusTheWindowHighestOnScreenIsFirst() {
        let all = [session("Brave", "/b", pid: 1, at: Self.left), session("Dia", "/d", pid: 2, at: Self.left)]
        let screen = [FrontFirst.OnScreen(pid: 77, bounds: Self.left), .init(pid: 2, bounds: Self.left), .init(pid: 1, bounds: Self.left)]
        #expect(FrontFirst.order(all, frontPid: 77, onScreen: screen).map(\.browser) == ["Dia", "Brave"])
    }

    /// Chrome runs its profiles in one process: the frame says whose window is in front.
    @Test func twoProfilesOfOneBrowserAreToldApartByTheirFrames() {
        let all = [session("Google Chrome", "/1", pid: 1, at: Self.left), session("Google Chrome", "/2", pid: 1, at: Self.right)]
        let near = WindowBounds(left: 821, top: 30, width: 800, height: 900)
        let screen = [FrontFirst.OnScreen(pid: 1, bounds: near), .init(pid: 1, bounds: Self.left)]
        #expect(FrontFirst.order(all, frontPid: 77, onScreen: screen).map(\.socketPath) == ["/2", "/1"])
    }

    @Test func theFocusedWindowOfTheAppInFrontComesBeforeWhatIsOnScreen() {
        let all = [session("Brave", "/b", pid: 1, at: Self.left, focused: true), session("Dia", "/d", pid: 2, at: Self.left, focused: true)]
        #expect(FrontFirst.order(all, frontPid: 2, onScreen: [.init(pid: 1, bounds: Self.left)]).map(\.browser) == ["Dia", "Brave"])
    }

    @Test func nothingToGoByLeavesThemAsTheyWere() {
        let all = [session("Brave", "/b", pid: 1, at: Self.left), session("Dia", "/d", pid: 2, at: Self.left)]
        #expect(FrontFirst.order(all, frontPid: nil, onScreen: []).map(\.browser) == ["Brave", "Dia"])
        #expect(FrontFirst.order([], frontPid: 1, onScreen: []).isEmpty)
    }
}

@Suite struct CommandAnswersTests {
    func steps(_ ids: [Int], _ browser: String = "Dia") -> [CommandAnswers.Step] {
        var s = BrowserSession(socketPath: "/" + browser)
        s.browser = browser
        return ids.map { CommandAnswers.Step(.close($0), s, "close tab \($0)") }
    }

    @Test func everyAnswerYesIsDone() {
        var sent = 0
        #expect(CommandAnswers.run(steps([1, 2]), send: { _, _ in sent += 1 }, wait: { _, _ in (true, nil) }) == nil)
        #expect(sent == 2)
    }

    /// `tabs move --window 999999` answered "moved".
    @Test func aRefusalSaysWhatAndWhy() {
        #expect(CommandAnswers.run(steps([7]), send: { _, _ in }, wait: { _, _ in (false, "No window with id: 999999.") })
            == "Dia couldn't close tab 7: No window with id: 999999. tabs list shows what is open now.")
    }

    @Test func aBrowserThatDoesntAnswerIsWaitedForOnce() {
        let list = steps([1, 2, 3])
        var waited: [Double] = []
        let said = CommandAnswers.run(list, send: { _, _ in }, wait: { id, s in
            waited.append(s)
            return id == list[0].command.id ? (true, nil) : nil
        })
        #expect(waited == [5, 5, 0.05])
        #expect(said == "Dia didn't answer, so betterlink can't tell whether it could close tab 2. tabs list shows what is open now. 1 of 3 were done.")
    }
}
