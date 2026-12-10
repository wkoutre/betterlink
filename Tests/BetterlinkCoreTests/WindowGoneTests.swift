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
}
