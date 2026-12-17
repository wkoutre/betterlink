import Testing
@testable import BetterlinkCore

/// Which followed window Accessibility's side says has the browser's focus,
/// the word the window pairing pairs windows by.
struct BrowserFocusTests {
    private typealias R = BrowserFocus.Read

    @Test func aFollowedWindowInFrontHasIt() {
        #expect(BrowserFocus.answer(focused: R(followed: 3, judged: true), main: R(followed: 3, judged: true)) == .followed(3))
    }

    /// A bubble or menu of the browser has the focus: the window it belongs
    /// to, still the main one, keeps it.
    @Test func aBubbleLeavesItWithItsWindow() {
        #expect(BrowserFocus.answer(focused: R(followed: nil, judged: false), main: R(followed: 3, judged: true)) == .followed(3))
    }

    /// The bug (Nick, 2026-12-10, read on a Mac mini with Chrome): a document
    /// Picture-in-Picture window floats, so it is never followed or judged,
    /// and is both the focused and the main window. The window that had the
    /// focus kept it, and was paired with the Picture-in-Picture window's
    /// tabs, another profile's. No followed window has the focus.
    @Test func aPictureInPictureWindowTakesItFromEveryFollowedWindow() {
        let pip = R(followed: nil, judged: false)
        #expect(BrowserFocus.answer(focused: pip, main: pip) == .elsewhere)
    }

    /// An extension's palette or an app window, judged not to be a browser
    /// window: nobody followed has the focus.
    @Test func aJudgedWindowThatIsntFollowedTakesIt() {
        #expect(BrowserFocus.answer(focused: R(followed: nil, judged: true), main: nil) == .elsewhere)
    }

    /// A popup or panel with no main window reported: nothing to go by.
    @Test func withNothingToGoByTheLastOneKeepsIt() {
        #expect(BrowserFocus.answer(focused: R(followed: nil, judged: false), main: nil) == .kept)
        #expect(BrowserFocus.answer(focused: nil, main: nil) == .kept)
    }
}

/// Which window the sidebar acts for, as the focus moves and windows get
/// their sidebars.
struct BrowserFocusStateTests {
    /// The bug (MAC-MINI-16, 2026-12-17): betterlink started with Dia open.
    /// Dia's window had the focus while it waited for the extension's word,
    /// so it had no sidebar and was not the one in front. The word came and
    /// it got its sidebar, but nothing made it the one in front: every
    /// sidebar shortcut stayed off until another Dia window took the focus.
    @Test func aWindowWithTheFocusThatGetsItsSidebarIsTheOneInFront() {
        var s = BrowserFocus.State()
        let c1 = s.moved(to: 7, sidebar: false)
        #expect(c1)
        #expect(s.has == 7 && s.shown == nil)
        let c2 = s.gotSidebar(7)
        #expect(c2)
        #expect(s.shown == 7)
        // Said once: the same word again changes nothing.
        let c3 = s.gotSidebar(7)
        #expect(!c3)
    }

    /// A window that gets its sidebar in the background leaves the one in
    /// front as it is.
    @Test func aWindowInTheBackgroundThatGetsItsSidebarChangesNothing() {
        var s = BrowserFocus.State()
        let c4 = s.moved(to: 1, sidebar: true)
        #expect(c4)
        let c5 = s.gotSidebar(2)
        #expect(!c5)
        #expect(s.has == 1 && s.shown == 1)
    }

    @Test func theFocusMovingBetweenWindowsWithSidebars() {
        var s = BrowserFocus.State()
        let c6 = s.moved(to: 1, sidebar: true)
        #expect(c6)
        let c7 = s.moved(to: 1, sidebar: true)
        #expect(!c7)
        let c8 = s.moved(to: 2, sidebar: true)
        #expect(c8)
        #expect(s.has == 2 && s.shown == 2)
    }

    /// A palette or app window takes the focus: no followed window has it,
    /// and the window with a sidebar that had it last stays the one.
    @Test func aWindowNotFollowedKeepsTheLastWindowWithASidebar() {
        var s = BrowserFocus.State()
        _ = s.moved(to: 1, sidebar: true)
        let c9 = s.moved(to: nil, sidebar: false)
        #expect(c9)
        #expect(s.has == nil && s.shown == 1)
        // A window still awaiting its word takes the focus: the same.
        let c10 = s.moved(to: 3, sidebar: false)
        #expect(c10)
        #expect(s.has == 3 && s.shown == 1)
    }

    @Test func aWindowLetGoIsForgotten() {
        var s = BrowserFocus.State()
        _ = s.moved(to: 1, sidebar: true)
        s.removed(1)
        #expect(s.has == nil && s.shown == nil)
        let c11 = s.gotSidebar(1)
        #expect(!c11)
    }
}
