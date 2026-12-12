import Foundation

/// Which of the extension's words that a browser window is closing are the
/// first for that window. Closing a window with tabs sends one `tabRemoved`
/// with `isWindowClosing` per tab, then one `windowRemoved` (Chrome for
/// Testing 158, MAC-MINI-16, 2026-12-11: a 15-tab window sent 16), and each
/// woke the main thread to let the same window go. Only the first one does.
/// A window's last word (`windowRemoved`) forgets it, so nothing is kept.
public struct WindowClosings: Equatable, Sendable {
    private var closing: Set<Key> = []
    private struct Key: Hashable, Sendable { let session: String; let windowId: Int }

    public init() {}

    /// Whether this word that `windowId` of `session` is closing is the first.
    /// `last`: the word is `windowRemoved`, after which the window says nothing more.
    public mutating func first(session: String, windowId: Int, last: Bool) -> Bool {
        let key = Key(session: session, windowId: windowId)
        if last { return closing.remove(key) == nil }
        return closing.insert(key).inserted
    }

    /// How many windows are between their first word and their last.
    public var count: Int { closing.count }
}
