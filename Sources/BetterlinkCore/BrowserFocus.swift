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

extension BrowserFocus {
    /// Which followed window has a browser's focus, and which window with a
    /// sidebar last had it: the one the sidebar shortcuts, the Command Bar
    /// and the tab takeover act for (`WindowTracker.frontWindow`). Each
    /// change is one the sidebar must hear of, since it registers the
    /// shortcuts only while a window in front has a sidebar.
    ///
    /// A window can have the focus while it waits for the browser's word on
    /// whether it is a browser window (`WindowKinds.awaitsWord`), with no
    /// sidebar yet. It becomes the one with the sidebar when the word comes,
    /// not only on the next focus move: before, nothing said so, and every
    /// sidebar shortcut stayed off after betterlink started with Dia open
    /// until another window took the focus (MAC-MINI-16, 2026-12-17). The
    /// watcher also reads the focus again when a later look at a window
    /// starts following it, since at launch the window is still unknown when
    /// the focus is first read.
    public struct State: Equatable, Sendable {
        /// The followed window that has the browser's focus now.
        public private(set) var has: Int?
        /// The window with a sidebar that last had the focus, whether or not
        /// the browser is in front.
        public private(set) var shown: Int?

        public init() {}

        /// The focus is on `has` (nil: on a window that isn't followed).
        /// `sidebar`: it has a sidebar, not only awaiting the browser's word.
        /// True when anything changed.
        public mutating func moved(to has: Int?, sidebar: Bool) -> Bool {
            let shown = sidebar ? has ?? self.shown : self.shown
            guard has != self.has || shown != self.shown else { return false }
            self.has = has
            self.shown = shown
            return true
        }

        /// Window `id` got its sidebar. True when it has the focus, and so is
        /// now the one the sidebar acts for.
        public mutating func gotSidebar(_ id: Int) -> Bool {
            guard has == id, shown != id else { return false }
            shown = id
            return true
        }

        /// Window `id` is no longer followed.
        public mutating func removed(_ id: Int) {
            if has == id { has = nil }
            if shown == id { shown = nil }
        }
    }
}
