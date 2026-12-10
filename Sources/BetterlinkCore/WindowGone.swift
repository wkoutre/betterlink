import Foundation

/// Which followed windows are closed, from what Accessibility answers when
/// each is asked for anything: the earliest word there is that a window has
/// begun to close.
///
/// Measured on a Mac mini (macOS 27.2.1, Chrome 158, Dia 1.60, 2026-12-10):
/// closing a window, macOS fades it out over about 170 ms, and the window
/// server lets it go 90 to 480 ms after that. Chrome's windows answer
/// "invalid element" about 40 ms into the fade, as Chrome says the focus
/// moved, while the window server still lists the window. The sidebar waited
/// for the window server and then faded on its own, so it stayed on screen
/// alone for up to a second (Nick, 2026-12-10). Dia answers nothing at all
/// while it closes a window, and the window server's own notifications about
/// it come only when it is gone, so for Dia that moment stays the first word.
public enum WindowGone {
    /// What Accessibility answered for one window.
    public enum Answer: Equatable, Sendable {
        /// It answered: the window is there.
        case there
        /// "Invalid element": the window no longer exists.
        case invalid
        /// No answer in time: a hung or busy browser, whose window is still
        /// there as far as anyone can tell.
        case noAnswer
    }

    /// The windows, by id, that are closed. Only an answer that the window is
    /// gone counts: a browser that doesn't answer still has its windows.
    public static func closed(_ answers: [(id: Int, answer: Answer)]) -> [Int] {
        answers.filter { $0.answer == .invalid }.map(\.id)
    }
}
