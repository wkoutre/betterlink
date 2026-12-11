import BetterlinkCore
import XCTest

final class KeyFocusTests: XCTestCase {
    let browser: Int32 = 100, betterlink: Int32 = 200, maccy: Int32 = 300

    /// The browser has the keyboard: ⌘2 opens the second Favorite.
    func testBrowserWithTheKeyboardKeepsTheShortcut() {
        XCTAssertEqual(KeyFocus.owner(keyFocus: browser, front: browser, own: betterlink), .betterlink)
    }

    /// Maccy's list over the browser has the keyboard while the browser
    /// stays the front app: ⌘2 is Maccy's (Nick, 2026-12-11).
    func testAnotherAppsPanelOverTheBrowserGetsThePress() {
        XCTAssertEqual(KeyFocus.owner(keyFocus: maccy, front: browser, own: betterlink), .other(pid: maccy))
    }

    /// betterlink's own panel (Find a Tab) has the keyboard: its shortcut
    /// still closes it.
    func testBetterlinksOwnPanelKeepsTheShortcut() {
        XCTAssertEqual(KeyFocus.owner(keyFocus: betterlink, front: browser, own: betterlink), .betterlink)
    }

    /// The window server can't say: the shortcut acts, as before.
    func testUnknownKeyFocusKeepsTheShortcut() {
        XCTAssertEqual(KeyFocus.owner(keyFocus: nil, front: browser, own: betterlink), .betterlink)
        XCTAssertEqual(KeyFocus.owner(keyFocus: 0, front: browser, own: betterlink), .betterlink)
        XCTAssertEqual(KeyFocus.owner(keyFocus: -1, front: nil, own: betterlink), .betterlink)
    }

    /// No front app known, another process has the keyboard: it gets the press.
    func testNoFrontAppAndAnotherProcessFocused() {
        XCTAssertEqual(KeyFocus.owner(keyFocus: maccy, front: nil, own: betterlink), .other(pid: maccy))
    }
}
