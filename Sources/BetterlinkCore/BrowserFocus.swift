import Foundation

/// Which of a browser's followed windows has its focus, from what
/// Accessibility says the browser's focused window and its main window are.
/// What the window pairing takes as this side's word on the focus
/// (`WindowPairing`): it pairs the window named here with the browser window
/// the extension says has the focus, so naming a window that doesn't have it
/// pairs that window with another window's tabs.
///
/// A window the browser keeps for itself (a bubble, a menu) can have the
/// focus while the window it belongs to stays the main one: that window keeps
/// the focus. A window the browser doesn't show tabs in but treats as one of
/// its own (an extension's palette, an app window, a document
/// Picture-in-Picture window) takes it away from every followed window. The
/// last is main itself, and floats above the rest, so it is never followed
/// or judged: before, a followed window kept the focus while it had it, and
/// was paired with the Picture-in-Picture window, which the extension lists
/// as a normal window of its profile (Nick, 2026-12-10: a Brave Work
/// profile's Google Meet in Picture-in-Picture turned a Personal window's
/// sidebar into the Work Sidebar Profile).
public enum BrowserFocus {
    /// One window as Accessibility names it.
    public struct Read: Equatable, Sendable {
        /// The followed window it is, if it is one.
        public var followed: Int?
        /// Judged already (`WindowKinds`): a standard window seen not to be
        /// a browser window, or one still being looked at.
        public var judged: Bool

        public init(followed: Int?, judged: Bool) {
            self.followed = followed; self.judged = judged
        }
    }

    public enum Answer: Equatable, Sendable {
        /// This followed window has the focus.
        case followed(Int)
        /// A window of the browser that isn't followed has it.
        case elsewhere
        /// Nothing to go by: the window that had the focus keeps it.
        case kept
    }

    /// `focused`, `main`: the browser's focused and main windows, nil where
    /// Accessibility names none.
    public static func answer(focused: Read?, main: Read?) -> Answer {
        if let id = focused?.followed { return .followed(id) }
        if let id = main?.followed { return .followed(id) }
        // The main window is the document the browser is on: one that isn't
        // followed is a window of its own, never part of a followed one.
        if main != nil || focused?.judged == true { return .elsewhere }
        return .kept
    }
}
