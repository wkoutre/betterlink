import Foundation

/// New tabs at the top of the list (#39): with the sidebar's setting on, a
/// tab you open as a new tab (the browser's ⌘T or + button, or the sidebar's
/// New Tab field) moves to the top of its window's tabs, under the pinned
/// ones, where the New Tab row is. The browser's own order changes, so the
/// sidebar, the tab strip and Close Tabs Below all agree on it.
///
/// A tab a link opened stays beside its page, and a restored window keeps its
/// order: only a blank new tab page counts, and the field's tabs, which the
/// app knows by their command.
public enum NewTabsFirst {
    /// The address a browser gives the tab it opens for ⌘T, before anything
    /// loads. about:blank is none: Firefox gives it to a tab a link opens too.
    /// Safari's is favorites://.
    public static func isNewTabPage(_ url: String) -> Bool {
        if ["about:newtab", "about:privatebrowsing", "favorites://"].contains(url.lowercased()) { return true }
        guard let u = URL(string: url.lowercased()), let scheme = u.scheme, let host = u.host() else { return false }
        let browsers: Set<String> = ["chrome", "brave", "edge", "arc", "dia", "vivaldi"]
        return browsers.contains(scheme) && (host == "newtab" || host == "new-tab-page")
    }

    /// Which events say a new tab page opened. Most browsers give its address
    /// with the tab. Safari creates the tab without one and says favorites://
    /// some 150 ms later (Safari 27, 2027-01-02), so a tab without an address
    /// is waited for: its first address says what it is.
    public struct Watch: Sendable {
        private struct Key: Hashable { let session: String, tab: Int }
        private var unnamed: Set<Key> = []

        public init() {}

        /// The new tab page that opened, when `m` from the browser at `session` says one did.
        public mutating func opened(_ m: Inbound, session: String) -> Tab? {
            if m.type == "hello" { unnamed = unnamed.filter { $0.session != session } }
            guard m.type == "event" else { return nil }
            if m.kind == "tabRemoved", let id = m.tabId { unnamed.remove(Key(session: session, tab: id)) }
            guard let tab = m.tab else { return nil }
            let key = Key(session: session, tab: tab.id)
            switch m.kind {
            case "tabCreated" where tab.url.isEmpty:
                unnamed.insert(key)
                return nil
            case "tabCreated":
                return NewTabsFirst.isNewTabPage(tab.url) ? tab : nil
            case "tabUpdated" where !tab.url.isEmpty && unnamed.remove(key) != nil:
                return NewTabsFirst.isNewTabPage(tab.url) ? tab : nil
            default:
                return nil
            }
        }
    }

    /// Where a new tab goes: under its window's pinned tabs. nil leaves it
    /// where it is: already there, pinned, or in a tab group (moving it out of
    /// the group would take it out of the group).
    public static func index(for tab: Tab, pinnedInWindow pinned: Int) -> Int? {
        guard !tab.pinned, tab.groupId == TabGroup.none, tab.index != pinned else { return nil }
        return pinned
    }

    /// How many pinned tabs a window has: the top of its list is under them.
    public static func pinned(in store: TabStore, window: Int) -> Int {
        store.windows[window]?.tabIds.filter { store.tabs[$0]?.pinned == true }.count ?? 0
    }
}
