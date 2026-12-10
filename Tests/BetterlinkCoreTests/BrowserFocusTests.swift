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
