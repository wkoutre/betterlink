import Foundation
import Testing
@testable import TabSyncCore

struct WindowPairingTests {
    private func snapshot(_ wins: [SnapshotWindow]) -> Inbound {
        var m = Inbound(type: "snapshot"); m.seq = 1; m.windows = wins; return m
    }
    private func session(_ path: String, pid: Int = 7, _ wins: [SnapshotWindow]) -> BrowserSession {
        var s = BrowserSession(socketPath: path)
        s.browserPid = pid
        s.browser = "Google Chrome"
        s.store.apply(snapshot(wins))
        return s
    }
    private func theirs(_ id: Int, _ title: String, at left: Double = 0, focused: Bool = false) -> SnapshotWindow {
        SnapshotWindow(id: id, focused: focused, tabs: [Tab(id: id * 10, windowId: id, title: title, active: true)],
                       left: left, top: 31, width: 748, height: 1259)
    }
    private func ours(_ id: Int, _ title: String, at left: Double = 0, focused: Bool = false, pid: Int = 7) -> WindowPairing.Window {
        .init(id: id, pid: pid, app: "Google Chrome", frame: WindowBounds(left: left, top: 31, width: 748, height: 1259),
              title: title, focused: focused)
    }
    private func hit(_ s: String, _ w: Int) -> WindowPairing.Found { .window(.init(session: s, windowId: w)) }

    /// One look at `time` (seconds). `others`: where the browser's windows that
    /// Accessibility doesn't list are (on a Space that isn't showing).
    private func look(_ p: inout WindowPairing, _ time: Double, _ windows: [WindowPairing.Window], others: [Double] = [],
                      _ entries: [SnapshotWindow]) -> [Int: WindowPairing.Found] {
        p.update(windows, others: [7: others.map { WindowBounds(left: $0, top: 31, width: 748, height: 1259) }], in: [session("/a", entries)], now: time)
    }

    // MARK: - By frame and title

    @Test func eachWindowOfTwoProfilesInOneProcessGetsItsOwn() {
        let work = session("/work", [theirs(1, "Tracker")]), personal = session("/personal", [theirs(9, "Inbox", at: 1800, focused: true)])
        var p = WindowPairing()
        let found = p.update([ours(100, "Tracker - Google Chrome - Work"), ours(101, "Inbox - Google Chrome", at: 1801, focused: true)],
                             others: [:], in: [work, personal], now: 0)
        #expect(found == [100: hit("/work", 1), 101: hit("/personal", 9)])
    }

    @Test func sameFrameIsToldApartByTitle() {
        var p = WindowPairing()
        #expect(look(&p, 0, [ours(100, "Docs - Chrome"), ours(101, "Inbox - Chrome")], [theirs(1, "Inbox"), theirs(2, "Docs")]) == [100: hit("/a", 2), 101: hit("/a", 1)])
    }

    @Test func sameTitleIsToldApartByFrame() {
        var p = WindowPairing()
        #expect(look(&p, 0, [ours(100, "New Tab", at: 900), ours(101, "New Tab")], [theirs(1, "New Tab"), theirs(2, "New Tab", at: 900)]) == [100: hit("/a", 2), 101: hit("/a", 1)])
    }

    /// Dia titles a window "<profile>: <active tab's title>" (Dia 1.58,
    /// read on a Mac mini): its windows were never paired, so every Dia
    /// sidebar said it couldn't see the window's tabs.
    @Test func diaWindowTitledWithItsProfileFirstIsPaired() {
        var p = WindowPairing()
        #expect(look(&p, 0, [ours(100, "Primary: Example Domain")], [theirs(1, "Example Domain")]) == [100: hit("/a", 1)])
        var q = WindowPairing()
        #expect(look(&q, 0, [ours(100, "Primary: Docs"), ours(101, "Primary: Inbox")], [theirs(1, "Inbox"), theirs(2, "Docs")]) == [100: hit("/a", 2), 101: hit("/a", 1)])
    }

    /// Dia's New Tab page is "Placeholder WebUI" to the extension and "New Tab"
    /// in the window's title (Dia 1.58, read on a Mac mini): the title said no,
    /// so the window was never paired. A page the browser draws itself is no
    /// evidence either way; the focus pairs it.
    @Test func browsersOwnPageIsPairedByTheFocus() {
        var p = WindowPairing()
        let tab = Tab(id: 10, windowId: 1, title: "Placeholder WebUI", url: "chrome://start-page/5F1C", active: true)
        let theirs = SnapshotWindow(id: 1, focused: true, tabs: [tab], left: 0, top: 31, width: 748, height: 1259)
        let windows = [ours(100, "Primary: New Tab", focused: true)]
        _ = look(&p, 0, windows, [theirs])
        #expect(look(&p, 0.5, windows, [theirs]) == [100: hit("/a", 1)])
    }

    @Test func onlyPagesTheBrowserDrawsItselfLoseTheirTitle() {
        #expect(WindowPairing.shownTitle(Tab(id: 1, windowId: 1, title: "Placeholder WebUI", url: "chrome://start-page/5F1C")) == "")
        #expect(WindowPairing.shownTitle(Tab(id: 1, windowId: 1, title: "Settings", url: "dia://settings")) == "")
        #expect(WindowPairing.shownTitle(Tab(id: 1, windowId: 1, title: "Inbox", url: "https://mail.google.com/")) == "Inbox")
        #expect(WindowPairing.shownTitle(Tab(id: 1, windowId: 1, title: "notes.txt", url: "file:///tmp/notes.txt")) == "notes.txt")
        #expect(WindowPairing.shownTitle(Tab(id: 1, windowId: 1, title: "Options", url: "chrome-extension://abc/options.html")) == "Options")
        #expect(WindowPairing.shownTitle(Tab(id: 1, windowId: 1, title: "Loading", url: "")) == "Loading")
    }

    @Test func titledAcceptsTheTabTitleFirstOrAfterTheFirstColon() {
        #expect(WindowPairing.titled("Inbox - Google Chrome - Work", by: "Inbox"))
        #expect(WindowPairing.titled("Primary: Inbox", by: "Inbox"))
        #expect(WindowPairing.titled("Primary: Re: Lunch", by: "Re: Lunch"))
        #expect(WindowPairing.titled("Re: Lunch - Google Chrome", by: "Re: Lunch"))
        #expect(!WindowPairing.titled("Primary: Docs", by: "Inbox"))
        #expect(!WindowPairing.titled("Docs - Google Chrome", by: "Inbox"))
        #expect(!WindowPairing.titled("Primary: Re: Inbox", by: "Inbox"))
    }

    /// Dia cuts the tab's title in the window's to 15 characters and "…"
    /// (read on a Mac mini, Dia 1.58): a sidebar started while Dia wasn't in
    /// front said it couldn't see the window's tabs until a short title came.
    @Test func titledAcceptsDiasShortenedTitles() {
        #expect(WindowPairing.titled("Primary: Longest word in…", by: "Longest word in English - Wikipedia"))
        #expect(WindowPairing.titled("Primary: Star Wars: Epis…", by: "Star Wars: Episode V"))
        #expect(WindowPairing.titled("Primary: w3c-72x48.png (…", by: "w3c-72x48.png (72×48)"))
        #expect(WindowPairing.titled("Primary: 日本語のタイトルです長い長いタ…", by: "日本語のタイトルです長い長いタイトル"))
        #expect(!WindowPairing.titled("Primary: Longest word in…", by: "Shortest word"))
        #expect(!WindowPairing.titled("Primary: …", by: "Inbox"))
        #expect(!WindowPairing.titled("Longest word in…", by: "Longest word in English"))
    }

    @Test func diaWindowWithAShortenedTitleIsPairedWithoutTheFocus() {
        var p = WindowPairing()
        #expect(look(&p, 0, [ours(100, "Primary: Apps + Chrome E…"), ours(101, "Primary: Inbox (3) - nic…", at: 900)],
                     [theirs(1, "Apps + Chrome Extensions - Claude Code"), theirs(2, "Inbox (3) - nick@example.com - Gmail", at: 900)])
                == [100: hit("/a", 1), 101: hit("/a", 2)])
    }

    @Test func sameFrameAndTitleIsNeverGuessed() {
        var p = WindowPairing()
        let entries = [theirs(1, "New Tab"), theirs(2, "New Tab")]
        #expect(look(&p, 0, [ours(100, "New Tab"), ours(101, "New Tab")], entries) == [100: .unseen, 101: .unseen])
        // Only one is known here: which one can't be told either.
        #expect(look(&p, 1, [ours(100, "New Tab")], entries) == [100: .unseen])
    }

    // MARK: - Out of step (5)

    @Test func aCertainPairingStaysThroughMovesTitlesAndAStaleFocus() {
        var p = WindowPairing()
        _ = look(&p, 0, [ours(100, "Inbox", focused: true), ours(101, "Docs", at: 900)], [theirs(1, "Inbox", focused: true), theirs(2, "Docs", at: 900)])
        // Both now show the same page in the same place, and the browser hasn't
        // said yet that the other window has the focus.
        let found = look(&p, 1, [ours(100, "New Tab"), ours(101, "New Tab", focused: true)], [theirs(1, "New Tab", focused: true), theirs(2, "New Tab")])
        #expect(found == [100: hit("/a", 1), 101: hit("/a", 2)])
    }

    /// The window's title and frame are here at once, the browser's a moment
    /// (or two seconds) later: the tabs stay.
    @Test func beingOutOfStepBlanksNothing() {
        var p = WindowPairing()
        let paired = [100: hit("/a", 1)]
        #expect(look(&p, 0, [ours(100, "Inbox")], [theirs(1, "Inbox")]) == paired)
        #expect(look(&p, 1, [ours(100, "Docs")], [theirs(1, "Inbox")]) == paired)          // a new title
        #expect(look(&p, 2, [ours(100, "Docs")], [theirs(1, "Docs")]) == paired)
        #expect(look(&p, 3, [ours(100, "Docs", at: 900)], [theirs(1, "Docs")]) == paired)  // moved
        #expect(look(&p, 4, [ours(100, "Docs", at: 900)], [theirs(1, "Docs", at: 900)]) == paired)
        // With another window of the browser at the same place the whole time.
        var q = WindowPairing()
        let two = [100: hit("/a", 1), 101: hit("/a", 2)]
        #expect(look(&q, 0, [ours(100, "Inbox"), ours(101, "Docs")], [theirs(1, "Inbox"), theirs(2, "Docs")]) == two)
        #expect(look(&q, 1, [ours(100, "Mail"), ours(101, "Docs")], [theirs(1, "Inbox"), theirs(2, "Docs")]) == two)
        #expect(look(&q, 2, [ours(100, "Mail"), ours(101, "Docs")], [theirs(1, "Mail"), theirs(2, "Docs")]) == two)
    }

    // MARK: - The focus (3, 4)

    @Test func theFocusCountsOnceItHasHeldAndTheOtherIsWhatIsLeft() {
        var p = WindowPairing()
        let windows = [ours(100, "New Tab"), ours(101, "New Tab", focused: true)], entries = [theirs(1, "New Tab", focused: true), theirs(2, "New Tab")]
        // A word on the focus, heard once: nothing yet, and a look due a moment on.
        #expect(look(&p, 5, windows, entries) == [100: .waiting, 101: .waiting])
        #expect(p.settlesAt == 5 + WindowPairing.moment)
        #expect(look(&p, 5.1, windows, entries) == [100: .waiting, 101: .waiting])
        #expect(look(&p, 5.3, windows, entries) == [100: hit("/a", 2), 101: hit("/a", 1)])
        #expect(p.settlesAt == nil)
    }

    /// The browser goes to the back (it then reports no focused window), comes
    /// forward again, and a look-alike with no entry sits beside it throughout.
    @Test func whatTheFocusPairedStaysThroughAppSwitchesAndLookAlikes() {
        var p = WindowPairing()
        let front = [ours(100, "New Tab", focused: true), ours(102, "New Tab")], held = [100: hit("/a", 1), 102: WindowPairing.Found.unseen]
        _ = look(&p, 0, front, [theirs(1, "New Tab", focused: true)])
        #expect(look(&p, 0.3, front, [theirs(1, "New Tab", focused: true)]) == held)
        #expect(look(&p, 1, front, [theirs(1, "New Tab")]) == held)                      // another app in front
        #expect(look(&p, 2, front, [theirs(1, "New Tab", focused: true)]) == held)       // back: nothing to wait for
        #expect(p.settlesAt == nil)
    }

    @Test func theFocusPairsAWindowOnceItsTitleNoLongerSaysNo() {
        var p = WindowPairing()
        let windows = [ours(100, "Docs", focused: true)]
        #expect(look(&p, 0, windows, [theirs(1, "Loading", focused: true), theirs(2, "Other")]) == [100: .waiting])
        #expect(look(&p, 0.3, windows, [theirs(1, "Loading", focused: true), theirs(2, "Other")]) == [100: .waiting])
        #expect(look(&p, 0.4, windows, [theirs(1, "Docs", focused: true), theirs(2, "Other")]) == [100: hit("/a", 1)])
    }

    @Test func theFocusIsNotTakenWhenBothTitleAndFrameSayOtherwise() {
        var p = WindowPairing()
        let windows = [ours(101, "Secret (Incognito)", at: 900, focused: true)], entries = [theirs(1, "Inbox", focused: true)]
        #expect(look(&p, 0, windows, entries) == [101: .unseen])
        #expect(look(&p, 1, windows, entries) == [101: .unseen])
    }

    // MARK: - A pairing that was a coincidence
    //
    // The windows known here are never all there are: Accessibility lists only
    // those on a Space that is showing, and a profile without the extension or
    // an Incognito window is in no session. So "each matches no other" can be
    // true of a window and a browser window that are not the same one.

    /// Profile B has no extension; its window sits where profile A's window
    /// 1, on a Space not shown yet, also is, with the same title.
    @Test func aCoincidenceGivesWayWhenTheRealWindowIsListed() {
        var p = WindowPairing()
        #expect(look(&p, 0, [ours(100, "New Tab")], [theirs(1, "New Tab")]) == [100: hit("/a", 1)])
        // Window 1 itself is listed now, and has the focus in both accounts.
        let both = [ours(100, "New Tab"), ours(101, "New Tab", focused: true)], entries = [theirs(1, "New Tab", focused: true)]
        #expect(look(&p, 1, both, entries) == [100: .waiting, 101: .waiting])
        #expect(look(&p, 1.3, both, entries) == [100: .unseen, 101: hit("/a", 1)])
        #expect(look(&p, 2, [ours(100, "New Tab"), ours(101, "Docs", focused: true)], [theirs(1, "Docs", focused: true)]) == [100: .unseen, 101: hit("/a", 1)])
    }

    @Test func withoutTheFocusNeitherIsShownUntilSomethingTellsThemApart() {
        var p = WindowPairing()
        _ = look(&p, 0, [ours(100, "New Tab")], [theirs(1, "New Tab")])
        #expect(look(&p, 1, [ours(100, "New Tab"), ours(101, "New Tab")], [theirs(1, "New Tab")]) == [100: .unseen, 101: .unseen])
        #expect(look(&p, 2, [ours(100, "New Tab"), ours(101, "Docs")], [theirs(1, "Docs")]) == [100: .unseen, 101: hit("/a", 1)])
    }

    /// A new window is announced before the browser reports it, at the frame
    /// and title of a window on a Space not shown since launch.
    @Test func aWindowPairedBeforeItsOwnEntryArrivesEndsWithItsOwn() {
        for focusKnown in [true, false] {
            var p = WindowPairing()
            #expect(look(&p, 0, [ours(100, "New Tab", focused: true)], [theirs(1, "New Tab")]) == [100: hit("/a", 1)])
            // Its own entry is in: two it could be now, and only the focus says which.
            let entries = [theirs(1, "New Tab"), theirs(2, "New Tab", focused: focusKnown)]
            #expect(look(&p, 1, [ours(100, "New Tab", focused: true)], entries) == [100: focusKnown ? .waiting : .unseen])
            #expect(look(&p, 1.3, [ours(100, "New Tab", focused: true)], entries) == [100: focusKnown ? hit("/a", 2) : .unseen])
            // Only its title changes (it stays where it is), or its frame too.
            for left in [0.0, 900] {
                var q = p
                let moved = look(&q, 2, [ours(100, "Docs", at: left, focused: true)], [theirs(1, "New Tab"), theirs(2, "Docs", at: left, focused: focusKnown)])
                #expect(moved == [100: hit("/a", 2)])
            }
        }
    }

    /// With no word of the new entry in between: the old one stops matching
    /// while another does.
    @Test func aPairingMovesToTheEntryThatMatchesWhenItsOwnNoLongerDoes() {
        var p = WindowPairing()
        _ = look(&p, 0, [ours(100, "New Tab")], [theirs(1, "New Tab")])
        #expect(look(&p, 1, [ours(100, "Docs")], [theirs(1, "New Tab"), theirs(2, "Docs")]) == [100: hit("/a", 2)])
    }

    @Test func aNewcomerLikeAPairedWindowPutsItInDoubtUntilTheFocusOrATitleSays() {
        var p = WindowPairing()
        _ = look(&p, 0, [ours(100, "Inbox")], [theirs(1, "Inbox")])
        // An Incognito window the extension can't see, on top of it, at the same page.
        #expect(look(&p, 1, [ours(100, "Inbox"), ours(102, "Inbox")], [theirs(1, "Inbox")]) == [100: .unseen, 102: .unseen])
        var q = p
        #expect(look(&q, 2, [ours(100, "Inbox"), ours(102, "Secret")], [theirs(1, "Inbox")]) == [100: hit("/a", 1), 102: .unseen])
        let focused = [ours(100, "Inbox", focused: true), ours(102, "Inbox")]
        _ = look(&p, 2, focused, [theirs(1, "Inbox", focused: true)])
        #expect(look(&p, 2.3, focused, [theirs(1, "Inbox", focused: true)]) == [100: hit("/a", 1), 102: .unseen])
    }

    // MARK: - Windows the extension doesn't report, titles and frames that aren't there

    @Test func anIncognitoWindowTheExtensionCannotSeeShowsNoOtherWindowsTabs() {
        var p = WindowPairing()
        #expect(look(&p, 0, [ours(100, "Secret - Google Chrome (Incognito)")], [theirs(1, "Inbox")]) == [100: .unseen])
        // On top of the regular window, untitled so far: either could be the
        // one the browser reports, until its title is there.
        #expect(look(&p, 1, [ours(100, ""), ours(101, "Inbox - Google Chrome")], [theirs(1, "Inbox")]) == [100: .unseen, 101: .unseen])
        #expect(look(&p, 2, [ours(100, "Secret - Google Chrome (Incognito)"), ours(101, "Inbox - Google Chrome")], [theirs(1, "Inbox")]) == [100: .unseen, 101: hit("/a", 1)])
    }

    @Test func aPageStillLoadingIsMatchedByItsFrameAlone() {
        for title in ["Untitled - Google Chrome", ""] {
            var p = WindowPairing()
            #expect(look(&p, 0, [ours(100, title)], [theirs(1, ""), theirs(2, "Docs", at: 800)]) == [100: hit("/a", 1)])
        }
    }

    @Test func aWindowPairedByItsFrameAloneIsLetGoWhenItsTitleSaysOtherwise() {
        // An Incognito window the extension can't see, exactly on a regular
        // window that isn't followed yet (another Space), untitled so far.
        var p = WindowPairing()
        #expect(look(&p, 0, [ours(100, "")], [theirs(1, "Inbox")]) == [100: hit("/a", 1)])
        #expect(look(&p, 1, [ours(100, "Secret - Google Chrome (Incognito)")], [theirs(1, "Inbox")]) == [100: .unseen])
        // One whose title then agrees is kept, through a later title too.
        _ = look(&p, 2, [ours(101, "")], [theirs(1, "Inbox")])
        #expect(look(&p, 3, [ours(101, "Inbox - Google Chrome")], [theirs(1, "Inbox")]) == [101: hit("/a", 1)])
        #expect(look(&p, 4, [ours(101, "Docs - Google Chrome")], [theirs(1, "Inbox")]) == [101: hit("/a", 1)])
    }

    @Test func withoutFramesTheTitleAloneDecidesWhenOneWindowHasIt() {
        func frameless(_ id: Int, _ title: String) -> SnapshotWindow {
            SnapshotWindow(id: id, focused: false, tabs: [Tab(id: id * 10, windowId: id, title: title, active: true)])
        }
        var p = WindowPairing()
        #expect(look(&p, 0, [ours(100, "Docs - Brave"), ours(101, "Neither")], [frameless(1, "Inbox"), frameless(2, "Docs")]) == [100: hit("/a", 2), 101: .unseen])
    }

    @Test func aClosedWindowFreesItsIdAndAReusedIdIsMatchedAfresh() {
        var p = WindowPairing()
        _ = look(&p, 0, [ours(100, "Inbox")], [theirs(1, "Inbox")])
        // The browser window is gone: so is the pairing.
        #expect(look(&p, 1, [ours(100, "Inbox")], [theirs(2, "Docs", at: 900)]) == [100: .unseen])
        _ = look(&p, 2, [ours(100, "Inbox")], [theirs(1, "Inbox")])
        // Ours is gone and another has come; the browser gave the new one the old id.
        #expect(look(&p, 3, [ours(105, "Docs", at: 900)], [theirs(1, "Docs", at: 900)]) == [105: hit("/a", 1)])
    }

    @Test func twoBrowsersWithTheSameWindowIdsStayApart() {
        var p = WindowPairing()
        let chrome = session("/chrome", [theirs(1, "Inbox")]), brave = session("/brave", pid: 8, [theirs(1, "Inbox")])
        #expect(p.update([ours(100, "Inbox"), ours(200, "Inbox", pid: 8)], others: [:], in: [chrome, brave], now: 0) == [100: hit("/chrome", 1), 200: hit("/brave", 1)])
    }

    @Test func aSessionWhoseProcessIsNotKnownIsFoundByTheBrowsersName() {
        var p = WindowPairing()
        #expect(p.update([ours(100, "Inbox")], others: [:], in: [session("/a", pid: 0, [theirs(1, "Inbox")])], now: 0) == [100: hit("/a", 1)])
    }

    @Test func aBrowserWithNoExtensionConnectedIsNotConnected() {
        var p = WindowPairing()
        #expect(p.update([ours(100, "Inbox")], others: [:], in: [], now: 0) == [100: .notConnected])
    }

    // MARK: - The second review's cases (2, 4)

    @Test func aPairIsNeverKeptOnceTitleAndFrameBothSayOtherwise() {
        var p = WindowPairing()
        #expect(look(&p, 0, [ours(100, "New Tab")], [theirs(1, "New Tab")]) == [100: hit("/a", 1)])
        // Window 1 itself isn't listed; the one that looked like it no longer does.
        #expect(look(&p, 1, [ours(100, "New Tab")], [theirs(1, "Docs", at: 900)]) == [100: .unseen])
    }

    /// 102 belongs to a profile without the extension. It takes the focus, and
    /// the browser's word that window 1 lost it is still on its way.
    @Test func aStaleWordOnTheFocusNeverHandsAnEntryToALookAlike() {
        var p = WindowPairing()
        _ = look(&p, 0, [ours(100, "New Tab")], [theirs(1, "New Tab")])
        let stale = [theirs(1, "New Tab", focused: true)], current = [theirs(1, "New Tab")]
        let windows = [ours(100, "New Tab"), ours(102, "New Tab", focused: true)]
        for (time, entries) in [(1.0, stale), (1.05, current), (1.5, current), (3, current)] {
            let found = look(&p, time, windows, entries)
            #expect(found[102] != hit("/a", 1))
            #expect(found[100] != hit("/a", 2))
        }
    }

    /// The same from a pairing the focus made.
    @Test func aStaleWordOnTheFocusTakesNothingFromTheWindowTheFocusPaired() {
        var p = WindowPairing()
        let first = [ours(100, "New Tab", focused: true), ours(102, "New Tab")], second = [ours(100, "New Tab"), ours(102, "New Tab", focused: true)]
        let onOne = [theirs(1, "New Tab", focused: true)], onNone = [theirs(1, "New Tab")]
        var found: [Int: WindowPairing.Found] = [:]
        for (time, windows, entries) in [(0.0, first, onOne), (0.4, first, onOne), (1, second, onOne), (1.05, second, onNone), (1.5, second, onNone)] {
            found = look(&p, time, windows, entries)
            #expect(found[102] != hit("/a", 1))
        }
        #expect(found[100] == hit("/a", 1))
    }

    /// 100 has entry 1. A new window 101 opens at the same place on the same
    /// page and the browser reports it (entry 2) with the focus. Then macOS
    /// says 100 has the focus before the browser says so.
    @Test func aStaleWordOnTheFocusNeverSwapsTwoLookAlikes() {
        for settledFirst in [true, false] { // the new window's focus held before the next, or not
            var p = WindowPairing()
            _ = look(&p, 0, [ours(100, "New Tab")], [theirs(1, "New Tab")])
            let new = [ours(100, "New Tab"), ours(101, "New Tab", focused: true)], back = [ours(100, "New Tab", focused: true), ours(101, "New Tab")]
            let onTwo = [theirs(1, "New Tab"), theirs(2, "New Tab", focused: true)], onOne = [theirs(1, "New Tab", focused: true), theirs(2, "New Tab")]
            var steps: [(Double, [WindowPairing.Window], [SnapshotWindow])] = [(1, new, onTwo)]
            if settledFirst { steps.append((1.4, new, onTwo)) }
            steps += [(2, back, onTwo), (2.05, back, onOne), (2.5, back, onOne)]
            var found: [Int: WindowPairing.Found] = [:]
            for (time, windows, entries) in steps {
                found = look(&p, time, windows, entries)
                #expect(found[100] != hit("/a", 2))
                #expect(found[101] != hit("/a", 1))
            }
            #expect(found == [100: hit("/a", 1), 101: hit("/a", 2)])
        }
    }

    // MARK: - Every window of the browser, listed or not (the window server's list)

    /// A window of a profile without the extension, alone at its frame as far
    /// as Accessibility goes. Profile A's only window is at the same frame on
    /// a Space that isn't showing: the window server has it.
    @Test func aWindowIsNotPairedWhileAnUnlistedWindowOfTheBrowserCouldBeTheOne() {
        var p = WindowPairing()
        #expect(look(&p, 0, [ours(100, "Inbox - Google Chrome - Personal")], others: [0], [theirs(1, "Inbox")]) == [100: .unseen])
        // Paired first, the other window opening afterwards: let go.
        var q = WindowPairing()
        #expect(look(&q, 0, [ours(100, "Inbox")], [theirs(1, "Inbox")]) == [100: hit("/a", 1)])
        #expect(look(&q, 1, [ours(100, "Inbox")], others: [0], [theirs(1, "Inbox")]) == [100: .unseen])
        // Somewhere else, it is no rival.
        var r = WindowPairing()
        #expect(look(&r, 0, [ours(100, "Inbox")], others: [900], [theirs(1, "Inbox")]) == [100: hit("/a", 1)])
    }

    /// The focused window 100 and window 101 (no extension) share a frame and
    /// a title; the browser reports windows 1 (focused) and 2, and 2 is on a
    /// Space that isn't showing. What is left is not 101's.
    @Test func whatIsLeftIsNotConcludedWhileAnUnlistedWindowIsThere() {
        var p = WindowPairing()
        let windows = [ours(100, "New Tab", focused: true), ours(101, "New Tab")], entries = [theirs(1, "New Tab", focused: true), theirs(2, "New Tab")]
        _ = look(&p, 0, windows, others: [0], entries)
        #expect(look(&p, 0.31, windows, others: [0], entries) == [100: hit("/a", 1), 101: .unseen])
        // With every window of the browser listed and reported, it is.
        var q = WindowPairing()
        _ = look(&q, 0, windows, entries)
        #expect(look(&q, 0.31, windows, entries) == [100: hit("/a", 1), 101: hit("/a", 2)])
    }

    /// Windows on other Spaces that the browser reports cast no doubt: at that
    /// place there are as many browser windows reported as windows.
    @Test func unlistedWindowsTheBrowserReportsBlankNothing() {
        var p = WindowPairing()
        #expect(look(&p, 0, [ours(100, "Inbox")], others: [0, 0], [theirs(1, "Inbox"), theirs(2, "Docs"), theirs(3, "Mail")]) == [100: hit("/a", 1)])
        // One more window there than the browser reports: one of them isn't its.
        #expect(look(&p, 1, [ours(100, "Inbox")], others: [0, 0, 0], [theirs(1, "Inbox"), theirs(2, "Docs"), theirs(3, "Mail")]) == [100: .unseen])
    }

    /// A window of another profile at the same place, on another page, is
    /// plainly not the one; but then the browser window that could be its own
    /// accounts for no unlisted window.
    @Test func aWindowOnAnotherPageIsNoRivalAndItsEntryCoversNoOther() {
        var p = WindowPairing()
        #expect(look(&p, 0, [ours(100, "Inbox"), ours(102, "Secret")], [theirs(1, "Inbox")]) == [100: hit("/a", 1), 102: .unseen])
        let entries = [theirs(1, "Inbox"), theirs(2, "Secret")]
        var q = WindowPairing()
        #expect(look(&q, 0, [ours(100, "Inbox"), ours(102, "Secret")], others: [0], entries) == [100: .unseen, 102: .unseen])
        #expect(look(&q, 1, [ours(100, "Inbox"), ours(102, "Secret")], entries) == [100: hit("/a", 1), 102: hit("/a", 2)])
    }

    /// A window that has moved on, while its browser window's frame is still
    /// to be reported: the unlisted window at the old place has its own.
    @Test func aMoveNextToAnUnlistedWindowBlanksNothing() {
        var p = WindowPairing()
        let entries = [theirs(1, "Inbox"), theirs(2, "Docs")]
        #expect(look(&p, 0, [ours(100, "Inbox")], others: [0], entries) == [100: hit("/a", 1)])
        #expect(look(&p, 1, [ours(100, "Inbox", at: 280)], others: [0], entries) == [100: hit("/a", 1)])
        #expect(look(&p, 2, [ours(100, "Inbox", at: 280)], others: [0], [theirs(1, "Inbox", at: 280), theirs(2, "Docs")]) == [100: hit("/a", 1)])
    }

    // MARK: - A word on the focus that is late by more than the moment

    /// 101 is window 1; 102 has no entry and looks like it. The focus moves
    /// from 101 to 102, and the browser's word that window 1 lost it is more
    /// than a moment late: 102 is paired by the focus. That is wrong for as
    /// long as they look alike, and no longer than `patience` once they don't.
    @Test func aPairingTheFocusMadeFromALateWordDoesNotOutliveItsLook() {
        var p = WindowPairing()
        let onOne = [theirs(1, "New Tab", focused: true)]
        _ = look(&p, 0, [ours(101, "New Tab", focused: true), ours(102, "New Tab")], onOne)
        #expect(look(&p, 0.3, [ours(101, "New Tab", focused: true), ours(102, "New Tab")], onOne) == [101: hit("/a", 1), 102: .unseen])
        let moved = [ours(101, "New Tab"), ours(102, "New Tab", focused: true)]
        _ = look(&p, 1, moved, onOne)
        _ = look(&p, 1.4, moved, onOne) // the late word still not in: 102 has entry 1 now
        _ = look(&p, 2, moved, [theirs(1, "New Tab")])
        // Window 1 goes to another page; 102 stays where it was.
        let apart = [ours(101, "Docs"), ours(102, "New Tab", focused: true)]
        _ = look(&p, 3, apart, [theirs(1, "Docs")])
        #expect(p.settlesAt.map { $0 <= 3 + WindowPairing.patience } ?? true)
        #expect(look(&p, 3 + WindowPairing.patience, apart, [theirs(1, "Docs")])[102] != hit("/a", 1))
        #expect(look(&p, 10, apart, [theirs(1, "Docs")])[102] != hit("/a", 1))
    }

    /// The window's new title is here at once, the browser's a look or two
    /// later (two seconds, with another app in front): what the focus paired
    /// stays, look-alike beside it or not.
    @Test func aNewTitleDoesNotBlankWhatTheFocusPaired() {
        var p = WindowPairing()
        let windows = [ours(101, "New Tab", focused: true), ours(102, "New Tab")]
        _ = look(&p, 0, windows, [theirs(1, "New Tab", focused: true)])
        _ = look(&p, 0.3, windows, [theirs(1, "New Tab", focused: true)])
        let paired = [101: hit("/a", 1), 102: WindowPairing.Found.unseen]
        let navigated = [ours(101, "Docs", focused: true), ours(102, "New Tab")]
        #expect(look(&p, 1, navigated, [theirs(1, "New Tab", focused: true)]) == paired)
        #expect(look(&p, 2, navigated, [theirs(1, "New Tab")]) == paired) // another app in front, a second look
        #expect(look(&p, 3, navigated, [theirs(1, "Docs")]) == paired)
        #expect(look(&p, 9, navigated, [theirs(1, "Docs")]) == paired)
    }

    /// The focus never pairs against a title that says no.
    @Test func theFocusDoesNotOverrideATitleThatSaysNo() {
        var p = WindowPairing()
        let windows = [ours(100, "Secret - Google Chrome (Incognito)", focused: true)], entries = [theirs(1, "Inbox", focused: true)]
        _ = look(&p, 0, windows, entries)
        #expect(look(&p, 0.3, windows, entries)[100] != hit("/a", 1))
        #expect(look(&p, 5, windows, entries)[100] != hit("/a", 1))
    }

    /// The browser's word on the focus is stale or was missed (it still says
    /// window 1, at the same place), or the browser titles its windows some
    /// other way: the focused window's title keeps saying no. It is waited on
    /// for `patience`, with the look that ends the wait asked for, and after
    /// that it is a window that can't be seen, not one still connecting.
    @Test func aFocusedWindowWhoseTitleKeepsSayingNoIsNotWaitedOnForEver() {
        var p = WindowPairing()
        let windows = [ours(100, "Secret - Google Chrome", focused: true)], entries = [theirs(1, "Inbox", focused: true)]
        #expect(look(&p, 0, windows, entries) == [100: .waiting])
        #expect(p.settlesAt == WindowPairing.patience)
        #expect(look(&p, 2.9, windows, entries) == [100: .waiting])
        #expect(p.settlesAt == WindowPairing.patience)
        #expect(look(&p, WindowPairing.patience, windows, entries) == [100: .unseen])
        #expect(p.settlesAt == nil)
        #expect(look(&p, 60, windows, entries) == [100: .unseen])
        // The title comes round: the focus, long held, pairs them at that look.
        #expect(look(&p, 61, [ours(100, "Inbox - Google Chrome", focused: true)], entries) == [100: hit("/a", 1)])
    }

    // MARK: - The window server's list

    /// Read from a Mac with Chrome running one window (2026-11-25): the list
    /// also holds strips the height of the menu bar, bubbles, 1 pt and 64 pt
    /// helper windows at the standard layer, and windows at other layers.
    @Test func onlyWindowsThatCouldBeABrowserWindowCountAsUnlisted() {
        func w(_ number: UInt32, _ layer: Int, _ x: Double, _ y: Double, _ width: Double, _ height: Double, pid: Int = 61068) -> WindowPairing.ServerWindow {
            .init(number: number, pid: pid, layer: layer, bounds: WindowBounds(left: x, top: y, width: width, height: height))
        }
        let chrome = [w(48506, 0, 0, 0, 2056, 30), w(48505, 0, 0, 0, 2056, 30), w(47295, 0, 207, 16, 1089, 89), w(47136, 0, 1016, 63, 403, 84),
                      w(45745, 1000, 344, 208, 116, 56), w(45728, 0, 0, 0, 1, 1), w(45727, 0, 0, 31, 2056, 1259), w(38736, 103, 1609, 436, 49, 18),
                      w(38738, 0, 0, 790, 64, 64), w(48131, 0, 0, 31, 2056, 1259, pid: 96713), w(48510, 0, 0, 0, 2056, 30, pid: 96713)]
        let main = WindowBounds(left: 0, top: 31, width: 2056, height: 1259)
        // Its one window followed: nothing else of Chrome's could be a browser window.
        #expect(WindowPairing.unlisted(chrome, followed: [45727]) == [96713: [main]])
        #expect(WindowPairing.unlisted(chrome, followed: []) == [61068: [main], 96713: [main]])
        // A small window that isn't a strip counts: too many only blanks a sidebar.
        #expect(WindowPairing.unlisted([w(1, 0, 10, 10, 320, 240)], followed: []) == [61068: [WindowBounds(left: 10, top: 10, width: 320, height: 240)]])
    }

    // MARK: - Windows coming and going

    /// What tells the caller that a window came or went on the browser's
    /// side: the set of windows the extension reports, not their tabs.
    @Test func theWindowsTheExtensionReportsChangeOnlyWhenOneComesOrGoes() {
        let two = WindowPairing.reported(in: [session("/a", [theirs(1, "Inbox"), theirs(2, "Docs", at: 900)]), session("/b", [theirs(1, "Mail")])])
        #expect(two == [.init(session: "/a", windowId: 1), .init(session: "/a", windowId: 2), .init(session: "/b", windowId: 1)])
        // Another page, another place, the focus: the same windows.
        #expect(WindowPairing.reported(in: [session("/a", [theirs(1, "News", at: 40, focused: true), theirs(2, "Docs", at: 900)]), session("/b", [theirs(1, "Mail")])]) == two)
        // One closed, and a profile's copy of the extension gone.
        #expect(WindowPairing.reported(in: [session("/a", [theirs(1, "Inbox")]), session("/b", [theirs(1, "Mail")])]) != two)
        #expect(WindowPairing.reported(in: [session("/a", [theirs(1, "Inbox"), theirs(2, "Docs", at: 900)])]) != two)
        #expect(WindowPairing.reported(in: []) == [])
    }

    /// A followed window the window server no longer lists is closed. One
    /// that is minimized, hidden or on another Space is still listed, and no
    /// list at all says nothing.
    @Test func aFollowedWindowTheWindowServerNoLongerHasIsClosed() {
        func w(_ number: UInt32, layer: Int = 0, width: Double = 900) -> WindowPairing.ServerWindow {
            .init(number: number, pid: 7, layer: layer, bounds: WindowBounds(left: 0, top: 31, width: width, height: 650))
        }
        #expect(WindowPairing.closed([51401, 51417], in: [w(51401), w(51417), w(3, width: 30)]) == [])
        #expect(WindowPairing.closed([51401, 51417], in: [w(51401), w(3, width: 30)]) == [51417])
        #expect(WindowPairing.closed([51401, 51417], in: []) == [51401, 51417])
        #expect(WindowPairing.closed([51401, 51417], in: nil) == [])
        #expect(WindowPairing.closed([], in: [w(1)]) == [])
    }

    /// Dia answers Accessibility nothing while it closes a window, so the
    /// extension's word that the window closed is the first definite one: it
    /// takes away the sidebar of the window paired with it, and only that.
    @Test func aClosedBrowserWindowNamesTheWindowPairedWithIt() {
        let a = WindowPairing.Hit(session: "dia.sock", windowId: 5)
        let b = WindowPairing.Hit(session: "dia.sock", windowId: 6)
        let found: [Int: WindowPairing.Found] = [1: .window(a), 2: .window(b), 3: .unseen, 4: .waiting]
        #expect(WindowPairing.followed(pairedWith: a, in: found) == 1)
        #expect(WindowPairing.followed(pairedWith: b, in: found) == 2)
        // Another session's window of the same id, or one nobody is paired with.
        #expect(WindowPairing.followed(pairedWith: .init(session: "chrome.sock", windowId: 5), in: found) == nil)
        #expect(WindowPairing.followed(pairedWith: .init(session: "dia.sock", windowId: 9), in: found) == nil)
    }

    // MARK: - Dia: every profile in one window, its title naming the profile shown

    /// Dia (1.60.1, MAC-MINI-24, 2026-12-11) shows all its profiles in one
    /// window at one frame and titles it "<profile>: <tab>". Each profile's
    /// copy of the extension reports a window of its own at that frame.
    private func dia(_ path: String, _ wins: [SnapshotWindow]) -> BrowserSession {
        var s = BrowserSession(socketPath: path)
        s.browserPid = 7
        s.browser = "Dia"
        s.store.apply(snapshot(wins))
        return s
    }
    private func diaWindow(_ title: String, focused: Bool = true) -> WindowPairing.Window {
        .init(id: 100, pid: 7, app: "Dia", frame: WindowBounds(left: 0, top: 31, width: 748, height: 1259), title: title, focused: focused)
    }
    private let diaNames = ["/primary": "Primary", "/uniswap": "Uniswap", "/utility": "UTILITY"]

    /// Nick's report: after Primary was shown, switching the window to
    /// Uniswap (whose copy had reported no window yet) kept the window
    /// paired with Primary's, since the frame never changes and the title
    /// had agreed once; so the sidebar's "Show for" linked Primary's profile.
    @Test func diaSwitchingToAnotherProfileLetsGoOfTheFirstProfilesWindow() {
        let primary = dia("/primary", [theirs(1, "Inbox")]), uniswap = dia("/uniswap", [])
        var p = WindowPairing()
        #expect(p.update([diaWindow("Primary: Inbox")], others: [:], in: [primary, uniswap], now: 0, profileNames: diaNames) == [100: hit("/primary", 1)])
        #expect(p.update([diaWindow("Uniswap: Figma: The coll…")], others: [:], in: [primary, uniswap], now: 1, profileNames: diaNames) == [100: .unseen])
    }

    /// The same with Uniswap's window reported: the window is Uniswap's.
    @Test func diaSwitchingToAnotherProfilePairsThatProfilesWindow() {
        let primary = dia("/primary", [theirs(1, "Inbox")]), uniswap = dia("/uniswap", [theirs(2, "Figma: The collaborative interface design tool")])
        var p = WindowPairing()
        #expect(p.update([diaWindow("Primary: Inbox")], others: [:], in: [primary, uniswap], now: 0, profileNames: diaNames) == [100: hit("/primary", 1)])
        #expect(p.update([diaWindow("Uniswap: Figma: The coll…")], others: [:], in: [primary, uniswap], now: 1, profileNames: diaNames) == [100: hit("/uniswap", 2)])
    }

    /// A profile without the extension ("Simply Automated") has no session:
    /// its title still says the window isn't Primary's, so its sidebar says
    /// it can't see the tabs instead of showing Primary's (and Primary's
    /// Sidebar Profile).
    @Test func diaProfileWithoutTheExtensionIsNobodysWindow() {
        let primary = dia("/primary", [theirs(1, "Inbox")])
        var p = WindowPairing()
        #expect(p.update([diaWindow("Primary: Inbox")], others: [:], in: [primary], now: 0, profileNames: diaNames) == [100: hit("/primary", 1)])
        #expect(p.update([diaWindow("Simply Automated: Inbox")], others: [:], in: [primary], now: 1, profileNames: diaNames) == [100: .unseen])
        // Never paired by the frame alone either, a title being there.
        var q = WindowPairing()
        #expect(q.update([diaWindow("Simply Automated: Inbox")], others: [:], in: [primary], now: 0, profileNames: diaNames) == [100: .unseen])
    }

    /// Hidden Dia profiles keep saying they have the focus (their copy hears
    /// no focus lost; Primary and UTILITY both said focused: true at once on
    /// MAC-MINI-24): the title rules the others out, so the focus decides
    /// between look-alikes again.
    @Test func diaFocusIsTheProfileTheTitleNames() {
        let primary = dia("/primary", [theirs(1, "Docs", focused: true)]), utility = dia("/utility", [theirs(2, "Docs", focused: true)])
        var p = WindowPairing()
        #expect(p.update([diaWindow("UTILITY: Docs")], others: [:], in: [primary, utility], now: 0, profileNames: diaNames) != [100: hit("/primary", 1)])
        #expect(p.update([diaWindow("UTILITY: Docs")], others: [:], in: [primary, utility], now: WindowPairing.moment + 0.01, profileNames: diaNames) == [100: hit("/utility", 2)])
        #expect(p.byFocus == [100: .init(session: "/utility", windowId: 2)])
    }

    /// Profile names not known yet: as before, by title and frame.
    @Test func diaWithoutProfileNamesPairsAsBefore() {
        let primary = dia("/primary", [theirs(1, "Inbox")])
        var p = WindowPairing()
        #expect(p.update([diaWindow("Primary: Inbox")], others: [:], in: [primary], now: 0) == [100: hit("/primary", 1)])
    }

    @Test func whichTitlesNameAnotherProfile() {
        // Dia: anything but "<profile>: " is another profile's.
        #expect(WindowPairing.namesOtherProfile("Uniswap: Figma", app: "Dia", profile: "Primary", others: [], tab: "Figma"))
        #expect(!WindowPairing.namesOtherProfile("Primary: Figma", app: "Dia", profile: "Primary", others: [], tab: "Figma"))
        #expect(WindowPairing.namesOtherProfile("Uniswap: Figma", app: "Dia", profile: "Primary", others: [], tab: "Uniswap: Figma"))
        #expect(!WindowPairing.namesOtherProfile("", app: "Dia", profile: "Primary", others: [], tab: "Figma"))
        // A profile name with ": " in it.
        #expect(!WindowPairing.namesOtherProfile("Work: Home: Inbox", app: "Dia", profile: "Work: Home", others: [], tab: "Inbox"))
        // Chrome starts with the tab's title: only another session's profile
        // name and ": " says no, and never when the tab's title starts it.
        #expect(!WindowPairing.namesOtherProfile("Re: lunch - Google Chrome - Work", app: "Google Chrome", profile: "Work", others: ["Personal"], tab: "Re: lunch"))
        #expect(WindowPairing.namesOtherProfile("Personal: x", app: "Google Chrome", profile: "Work", others: ["Personal"], tab: "Inbox"))
        #expect(!WindowPairing.namesOtherProfile("Personal: x - Google Chrome - Work", app: "Google Chrome", profile: "Work", others: ["Personal"], tab: "Personal: x"))
    }

    /// A Dia window showing a profile with no copy of the extension says so
    /// only when it is certain: Dia named the profile in the title, every
    /// connected copy's profile is known, and none of them is the one shown
    /// (Nick, 2026-12-12: such a profile showed "Sidebar" with the cog greyed).
    @Test func aDiaProfileWithoutTheExtensionIsToldByItsTitle() {
        #expect(WindowPairing.titleProfile("Uniswap: Figma: The coll…", app: "Dia", names: ["Primary"]) == "Uniswap")
        #expect(WindowPairing.titleProfile("Work: Home: Inbox", app: "Dia", names: ["Work: Home", "Work"]) == "Work: Home")
        #expect(WindowPairing.titleProfile("Inbox", app: "Dia", names: []) == nil)
        #expect(WindowPairing.titleProfile(": Inbox", app: "Dia", names: []) == nil)
        #expect(WindowPairing.titleProfile("Personal: Inbox", app: "Google Chrome", names: ["Personal"]) == nil)

        #expect(WindowPairing.profileWithoutExtension(title: "Uniswap: Figma", app: "Dia", sessionProfiles: ["Primary", "Work"]) == "Uniswap")
        // Its own copy is connected (sending its first tabs, or frozen): not missing.
        #expect(WindowPairing.profileWithoutExtension(title: "Uniswap: Figma", app: "Dia", sessionProfiles: ["Primary", "Uniswap"]) == nil)
        // A copy whose profile isn't read yet could be this one.
        #expect(WindowPairing.profileWithoutExtension(title: "Uniswap: Figma", app: "Dia", sessionProfiles: ["Primary", nil]) == nil)
        #expect(WindowPairing.profileWithoutExtension(title: "Uniswap: Figma", app: "Dia", sessionProfiles: []) == nil)
        #expect(WindowPairing.profileWithoutExtension(title: "", app: "Dia", sessionProfiles: ["Primary"]) == nil)
        #expect(WindowPairing.profileWithoutExtension(title: "Personal: x", app: "Google Chrome", sessionProfiles: ["Work"]) == nil)
    }
    // MARK: - Dia Spaces: several Spaces on one profile's data

    /// MAC-MINI-24, Dia 1.61, 2026-12-16: "Montclair Pod" is a Dia Space on
    /// Primary's profile (`Default`); Local State lists no profile by that
    /// name. Dia titles the window "Montclair Pod: <tab>", and Primary's copy
    /// reports the Space's tabs in its own window. Its sidebar said it
    /// couldn't see the window's tabs; the tab's title says whose it is.
    private let diaProfiles: Set<String> = ["Primary", "Uniswap", "UTILITY", "Simply Automated"]

    @Test func aDiaSpaceOnAProfilesDataIsThatProfilesWindow() {
        let primary = dia("/primary", [theirs(1, "So lovely to see you")]), utility = dia("/utility", [theirs(2, "Docs")])
        let all = ["/primary": diaProfiles, "/utility": diaProfiles]
        var p = WindowPairing()
        #expect(p.update([diaWindow("Montclair Pod: So lovely to se…")], others: [:], in: [primary, utility], now: 0,
                         profileNames: diaNames, browserProfiles: all) == [100: hit("/primary", 1)])
        // Without the browser's profile names, as before: nobody's.
        var q = WindowPairing()
        #expect(q.update([diaWindow("Montclair Pod: So lovely to se…")], others: [:], in: [primary, utility], now: 0,
                         profileNames: diaNames) == [100: .unseen])
    }

    /// A Space whose tab title matches no profile's window is nobody's.
    @Test func aDiaSpaceWhoseTabNoCopyReportsIsNobodys() {
        let primary = dia("/primary", [theirs(1, "Inbox")])
        var p = WindowPairing()
        #expect(p.update([diaWindow("Montclair Pod: Ask the Pod")], others: [:], in: [primary], now: 0,
                         profileNames: diaNames, browserProfiles: ["/primary": diaProfiles]) == [100: .unseen])
    }

    /// A real profile without the extension is still nobody's, even when its
    /// active tab's title is the same as another profile's.
    @Test func aDiaProfileWithoutTheExtensionStaysNobodysWithAllNamesKnown() {
        let primary = dia("/primary", [theirs(1, "Inbox")])
        var p = WindowPairing()
        #expect(p.update([diaWindow("Simply Automated: Inbox")], others: [:], in: [primary], now: 0,
                         profileNames: diaNames, browserProfiles: ["/primary": diaProfiles]) == [100: .unseen])
    }

    /// Which Space a Dia window shows, for its sidebar to show the Sidebar
    /// Profile chosen for that Space, not its profile's (Nick, 2026-12-16).
    @Test func theSpaceADiaWindowShows() {
        #expect(WindowPairing.spaceName("Montclair Pod: Gmail", app: "Dia", browserProfiles: diaProfiles, tab: "Gmail") == "Montclair Pod")
        #expect(WindowPairing.spaceName("Montclair Pod: Figma: The coll", app: "Dia", browserProfiles: diaProfiles) == "Montclair Pod")
        #expect(WindowPairing.spaceName("Primary: Gmail", app: "Dia", browserProfiles: diaProfiles) == nil, "a profile, not a Space")
        #expect(WindowPairing.spaceName("Montclair Pod: Gmail", app: "Dia", browserProfiles: []) == nil, "no names to go by")
        #expect(WindowPairing.spaceName("Montclair Pod: Gmail", app: "Google Chrome", browserProfiles: diaProfiles) == nil)
        // A title that is only the tab's ("Re: lunch") names no Space.
        #expect(WindowPairing.spaceName("Re: lunch", app: "Dia", browserProfiles: diaProfiles, tab: "Re: lunch") == nil)
    }

    @Test func whichDiaTitlesNameASpace() {
        #expect(WindowPairing.namesSpace("Montclair Pod: Gmail", app: "Dia", browserProfiles: diaProfiles))
        #expect(!WindowPairing.namesSpace("Simply Automated: Gmail", app: "Dia", browserProfiles: diaProfiles))
        #expect(!WindowPairing.namesSpace("Montclair Pod: Gmail", app: "Dia", browserProfiles: []))
        #expect(!WindowPairing.namesSpace("Gmail", app: "Dia", browserProfiles: diaProfiles))
        #expect(!WindowPairing.namesSpace("Montclair Pod: Gmail", app: "Google Chrome", browserProfiles: diaProfiles))
        // A profile whose name holds ": " is a profile, not a Space named its first part.
        #expect(!WindowPairing.namesSpace("Work: Home: Inbox", app: "Dia", browserProfiles: ["Work: Home"]))

        #expect(!WindowPairing.namesOtherProfile("Montclair Pod: Gmail", app: "Dia", profile: "Primary", others: ["UTILITY"], tab: "Gmail",
                                                 browserProfiles: diaProfiles))
        #expect(WindowPairing.namesOtherProfile("UTILITY: Gmail", app: "Dia", profile: "Primary", others: ["UTILITY"], tab: "Gmail",
                                                browserProfiles: diaProfiles))
        #expect(WindowPairing.namesOtherProfile("Simply Automated: Gmail", app: "Dia", profile: "Primary", others: [], tab: "Gmail",
                                                browserProfiles: diaProfiles))
    }

    /// A Space isn't a profile missing the extension: its profile's copy may
    /// be the one connected.
    @Test func aDiaSpaceIsNotAProfileWithoutTheExtension() {
        #expect(WindowPairing.profileWithoutExtension(title: "Montclair Pod: Gmail", app: "Dia", sessionProfiles: ["Primary", "UTILITY"],
                                                      browserProfiles: diaProfiles) == nil)
        #expect(WindowPairing.profileWithoutExtension(title: "Simply Automated: Gmail", app: "Dia", sessionProfiles: ["Primary", "UTILITY"],
                                                      browserProfiles: diaProfiles) == "Simply Automated")
    }

    // MARK: - Dia Spaces whose profile Dia doesn't name

    /// MAC-MINI-16, Dia 1.60.1, 2026-12-16: Space "Closet AI" runs on
    /// "Profile 15" (Local State name "UTILITY"), which has no copy of the
    /// extension; only Primary's copy is connected. Switched to Closet AI,
    /// the window stayed paired with Primary's window (one frame, and a
    /// title that once agreed) and its sidebar listed Primary's tabs. Dia's
    /// AppleScript names the tab the window shows: no connected copy has a
    /// tab at that address, so the window is nobody's.
    private func diaTab(_ window: Int, _ title: String, _ url: String, focused: Bool = false) -> SnapshotWindow {
        SnapshotWindow(id: window, focused: focused, tabs: [Tab(id: window * 10, windowId: window, title: title, url: url, active: true)],
                       left: 0, top: 31, width: 748, height: 1259)
    }
    private func diaShowing(_ title: String, _ url: String) -> WindowPairing.Window {
        var w = diaWindow(title)
        w.shownURL = url
        return w
    }

    @Test func aDiaSpaceNoCopyHoldsLetsGoOfTheProfileItWasPairedWith() {
        let primary = dia("/primary", [diaTab(1, "Sign up", "https://example.com/signup", focused: true)])
        let all = ["/primary": diaProfiles]
        var p = WindowPairing()
        #expect(p.update([diaShowing("Primary: Sign up", "https://example.com/signup")], others: [:], in: [primary], now: 0,
                         profileNames: diaNames, browserProfiles: all) == [100: hit("/primary", 1)])
        let closet = diaShowing("Closet AI: 1Password", "https://my.1password.com/")
        #expect(p.update([closet], others: [:], in: [primary], now: 1, profileNames: diaNames, browserProfiles: all) == [100: .unseen])
        #expect(p.showsNobodysSpace(closet, browserProfiles: diaProfiles))
        // Back on Primary, paired again.
        #expect(p.update([diaShowing("Primary: Sign up", "https://example.com/signup")], others: [:], in: [primary], now: 2,
                         profileNames: diaNames, browserProfiles: all) == [100: hit("/primary", 1)])
    }

    /// A Space on Primary's data (Montclair Pod, MAC-MINI-24): Primary's copy
    /// has its tab, so it stays Primary's window.
    @Test func aDiaSpaceWhoseTabACopyHoldsIsThatCopysWindow() {
        let primary = dia("/primary", [diaTab(1, "So lovely to see you", "https://mail.google.com/mail/u/0/")])
        let utility = dia("/utility", [diaTab(2, "Docs", "https://docs.example.com/")])
        let w = diaShowing("Montclair Pod: So lovely to see you", "https://mail.google.com/mail/u/0/")
        var p = WindowPairing()
        #expect(p.update([w], others: [:], in: [primary, utility], now: 0, profileNames: diaNames,
                         browserProfiles: ["/primary": diaProfiles, "/utility": diaProfiles]) == [100: hit("/primary", 1)])
        #expect(!p.showsNobodysSpace(w, browserProfiles: diaProfiles))
    }

    /// What was learned holds until Dia says again: a page that changed
    /// address since (a link followed, no word from Dia) leaves the window
    /// its copy's.
    @Test func whatASpaceRunsOnIsLearnedFromDiasFreshWordOnly() {
        let before = dia("/primary", [diaTab(1, "Ask the Pod", "https://pod.example/a")])
        let after = dia("/primary", [diaTab(1, "Ask the Pod", "https://pod.example/b")])
        let w = diaShowing("Montclair Pod: Ask the Pod", "https://pod.example/a")
        var p = WindowPairing()
        let all = ["/primary": diaProfiles]
        #expect(p.update([w], others: [:], in: [before], now: 0, profileNames: diaNames, browserProfiles: all) == [100: hit("/primary", 1)])
        #expect(p.update([w], others: [:], in: [after], now: 1, profileNames: diaNames, browserProfiles: all) == [100: hit("/primary", 1)])
    }

    /// Dia's own pages are named otherwise by Dia and by the extension: they
    /// teach nothing, and what was learned stays.
    @Test func aDiaPageTeachesNothingAboutTheSpace() {
        let primary = dia("/primary", [diaTab(1, "New Tab", "chrome://start-page/1")])
        let w = diaShowing("Montclair Pod: New Tab", "dia://new-tab")
        var p = WindowPairing()
        _ = p.update([w], others: [:], in: [primary], now: 0, profileNames: diaNames, browserProfiles: ["/primary": diaProfiles])
        #expect(!p.showsNobodysSpace(w, browserProfiles: diaProfiles))
    }

    /// Once the Space's profile gets its own copy, the window is that copy's.
    @Test func aSpaceIsItsProfilesOnceThatCopyConnects() {
        let primary = dia("/primary", [diaTab(1, "Sign up", "https://example.com/signup")])
        let closet = dia("/closet", [diaTab(5, "1Password", "https://my.1password.com/")])
        let w = diaShowing("Closet AI: 1Password", "https://my.1password.com/")
        let names = diaNames.merging(["/closet": "UTILITY"]) { a, _ in a }
        var p = WindowPairing()
        #expect(p.update([w], others: [:], in: [primary], now: 0, profileNames: names, browserProfiles: ["/primary": diaProfiles]) == [100: .unseen])
        #expect(p.update([w], others: [:], in: [primary, closet], now: 1, profileNames: names,
                         browserProfiles: ["/primary": diaProfiles, "/closet": diaProfiles]) == [100: hit("/closet", 5)])
    }

    /// A profile, not a Space, is told by its title as before.
    @Test func aDiaProfileIsNotLearnedAsASpace() {
        let primary = dia("/primary", [diaTab(1, "Inbox", "https://mail.google.com/")])
        let w = diaShowing("Primary: Inbox", "https://elsewhere.example/")
        var p = WindowPairing()
        #expect(p.update([w], others: [:], in: [primary], now: 0, profileNames: diaNames, browserProfiles: ["/primary": diaProfiles])
                == [100: hit("/primary", 1)])
        #expect(!p.showsNobodysSpace(w, browserProfiles: diaProfiles))
    }
}
