import BetterlinkCore
import Testing

// Swift Testing, like every other suite: XCTest isn't in the Command Line
// Tools, so `make test` didn't build on a Mac without Xcode (MAC-MINI-16).
struct KeyFocusTests {
    let browser: Int32 = 100, betterlink: Int32 = 200, maccy: Int32 = 300

    /// The browser has the keyboard: ⌘2 opens the second Favorite.
    @Test func browserWithTheKeyboardKeepsTheShortcut() {
        #expect(KeyFocus.owner(keyFocus: browser, front: browser, own: betterlink) == .betterlink)
    }

    /// Maccy's list over the browser has the keyboard while the browser
    /// stays the front app: ⌘2 is Maccy's (Nick, 2026-12-11).
    @Test func anotherAppsPanelOverTheBrowserGetsThePress() {
        #expect(KeyFocus.owner(keyFocus: maccy, front: browser, own: betterlink) == .other(pid: maccy))
    }

    /// betterlink's own panel (Find a Tab) has the keyboard: its shortcut
    /// still closes it.
    @Test func betterlinksOwnPanelKeepsTheShortcut() {
        #expect(KeyFocus.owner(keyFocus: betterlink, front: browser, own: betterlink) == .betterlink)
    }

    /// The window server can't say: the shortcut acts, as before.
    @Test func unknownKeyFocusKeepsTheShortcut() {
        #expect(KeyFocus.owner(keyFocus: nil, front: browser, own: betterlink) == .betterlink)
        #expect(KeyFocus.owner(keyFocus: 0, front: browser, own: betterlink) == .betterlink)
        #expect(KeyFocus.owner(keyFocus: -1, front: nil, own: betterlink) == .betterlink)
    }

    /// No front app known, another process has the keyboard: it gets the press.
    @Test func noFrontAppAndAnotherProcessFocused() {
        #expect(KeyFocus.owner(keyFocus: maccy, front: nil, own: betterlink) == .other(pid: maccy))
    }
}
