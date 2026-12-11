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
/// alone for up to a second (Nick, 2026-12-10). Dia answers reads only
/// once it is done closing (80 to 200 ms), but says the window is destroyed
/// before its fade starts. That word, and Chrome's, waited behind reads
/// made on the main thread while the browser was busy closing, which is why
/// the sidebar still lagged (Nick, 2026-12-11): the reads are made off the
/// main thread now (`BrowserWatcher.dropClosed`).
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

    /// The order the followed windows are asked in: the window that had the
    /// focus first. A close moves the focus off the closing window, and while
    /// a browser is busy closing it, it answers for its other windows only
    /// once it is done (9 to 56 ms each, measured on MAC-MINI-16, macOS
    /// 27.2.1, Chrome for Testing, 2026-12-11), but says at once that the
    /// closing one is gone (under 1 ms). Asked last, its answer waited behind
    /// the others' every time: 22 to 77 ms per close.
    public static func order(_ ids: [Int], focused: Int?) -> [Int] {
        guard let f = focused, ids.contains(f) else { return ids }
        return [f] + ids.filter { $0 != f }
    }
}
