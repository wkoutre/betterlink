import Foundation

/// Who a press of one of betterlink's shortcuts is for.
///
/// The shortcuts are registered hot keys, held while an attached browser is
/// the front app. macOS gives a registered hot key the press before any
/// window sees it, so while the browser is in front the press used to be
/// betterlink's even when the keyboard was another app's: a non-activating
/// panel (Maccy's clipboard list, a launcher) takes the keyboard without
/// becoming the front app, and its own ⌘2 never arrived (Nick, 2026-12-11:
/// ⌘2 in Maccy over the browser opened the second Favorite instead of pasting
/// the second clipboard item).
///
/// The window server knows which process has the keyboard (its key focus).
/// The press is betterlink's when that is the front app (the browser) or
/// betterlink itself (its own panels, such as Find a Tab). Any other process
/// has the keyboard: the press goes on to it, as it would have without the
/// hot key.
public enum KeyFocus {
    public enum Owner: Equatable, Sendable {
        /// The browser, or betterlink, has the keyboard: the shortcut acts.
        case betterlink
        /// Another process has the keyboard: the press is handed to it.
        case other(pid: Int32)
    }

    /// `keyFocus`: the process the window server says has the keyboard, nil
    /// when it can't say. `front`: the front app. `own`: betterlink's process.
    public static func owner(keyFocus: Int32?, front: Int32?, own: Int32) -> Owner {
        // Nothing to go by: the shortcut acts, as it did before this was asked.
        guard let k = keyFocus, k > 0 else { return .betterlink }
        if k == own || k == front { return .betterlink }
        return .other(pid: k)
    }
}
