import Testing
@testable import BetterlinkCore

/// Which followed windows the sidebar treats as closed, from Accessibility's
/// answer for each (`WindowGone`).
struct WindowGoneTests {
    /// The bug (Nick, 2026-12-10): Chrome had already called the closing
    /// window an invalid element while the window server still listed it, and
    /// the sidebar stayed beside nothing for up to a second. That answer is
    /// enough: the window is closed.
    @Test func anInvalidElementIsAClosedWindow() {
        #expect(WindowGone.closed([(id: 1, answer: .there), (id: 2, answer: .invalid)]) == [2])
    }

    /// A hung browser answers nothing: its windows are still there.
    @Test func noAnswerIsNotClosed() {
        #expect(WindowGone.closed([(id: 1, answer: .noAnswer), (id: 2, answer: .there)]).isEmpty)
    }

    @Test func everyClosedOneIsNamed() {
        #expect(WindowGone.closed([(id: 4, answer: .invalid), (id: 5, answer: .invalid)]) == [4, 5])
    }

    /// The closing window was asked last, behind windows Chrome answers only
    /// once it is done closing (22 to 77 ms a close, MAC-MINI-16 trace,
    /// 2026-12-11): the window that had the focus is asked first.
    @Test func theWindowThatHadTheFocusIsAskedFirst() {
        #expect(WindowGone.order([1, 2, 3, 4], focused: 4) == [4, 1, 2, 3])
    }

    @Test func withNoFocusedWindowTheOrderStays() {
        #expect(WindowGone.order([1, 2, 3], focused: nil) == [1, 2, 3])
        #expect(WindowGone.order([1, 2, 3], focused: 9) == [1, 2, 3])
    }
}
