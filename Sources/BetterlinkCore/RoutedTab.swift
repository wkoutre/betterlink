import Foundation

/// Which open tab a routed link should switch to instead of opening a second
/// copy of its page (Sidebar page › Options › "Switch to a tab that has the
/// link"). Pure: the app hands it one browser profile's windows as the Tabs
/// extension last reported them.
///
/// Only the browser profile the router chose is ever looked in, so routing
/// decides where a link goes exactly as before; this only decides whether it
/// needs a new tab there. With the Tabs extension not connected there is
/// nothing to look in, and the link opens the usual way.
public enum RoutedTab {
    /// A browser window as far as this needs it.
    public struct Window: Equatable, Sendable {
        public var id: Int
        public var focused: Bool
        /// Private (incognito) windows are never switched to: a link from
        /// another app was not meant for them.
        public var isPrivate: Bool
        /// A normal window, not a popup or an app window.
        public var isNormal: Bool
        /// Its tabs, in tab order, with the one in front marked.
        public var tabs: [Tab]

        public init(id: Int, focused: Bool, isPrivate: Bool = false, isNormal: Bool = true, tabs: [Tab]) {
            self.id = id; self.focused = focused; self.isPrivate = isPrivate; self.isNormal = isNormal; self.tabs = tabs
        }
    }

    public struct Tab: Equatable, Sendable {
        public var id: Int
        public var url: String
        public var active: Bool

        public init(id: Int, url: String, active: Bool = false) { self.id = id; self.url = url; self.active = active }
    }

    public static let defaultsKey = "sidebar.switchToOpenTab"

    /// Off unless turned on.
    public static func isOn(in defaults: UserDefaults) -> Bool { defaults.bool(forKey: defaultsKey) }

    /// The tab to switch to.
    public struct Hit: Equatable, Sendable {
        public var tab: Int
        /// The address to load in it, when the link names a place in the page
        /// (its #fragment) the tab isn't at; nil to only switch to it.
        public var load: String?

        public init(tab: Int, load: String? = nil) { self.tab = tab; self.load = load }
    }

    /// The tab to switch to for `link`, or nil to open it as usual.
    ///
    /// - Parameters:
    ///   - link: the address the browser would be handed.
    ///   - windows: the chosen browser profile's windows, front window first.
    ///   - savedLinks: every saved link in the sidebar.
    ///   - holds: the tabs saved links hold in this browser profile.
    ///
    /// A tab at the link's page comes first: among those, one already at the
    /// link's #fragment, then the active one, then one in the focused window,
    /// then the first in window order. A tab elsewhere in the page is sent to
    /// the fragment at its own address, so the page isn't loaded again.
    /// Failing that, a saved link of the same page that holds a tab gets that
    /// tab, since a saved page that moves on by itself (mail.google.com to its
    /// inbox) is never at its saved address but is still the tab for it, as a
    /// click on the saved link in the sidebar would find it. Not for a link to
    /// another place in the page: nobody knows whether that tab can show it.
    public static func find(link: String, windows: [Window], savedLinks: [SavedLink], holds: LinkHolds) -> Hit? {
        let key = SavedLink.key(link), place = fragment(link)
        let usable = windows.filter { $0.isNormal && !$0.isPrivate }
        let ordered = usable.filter(\.focused) + usable.filter { !$0.focused }
        let atPage = ordered.flatMap { w in w.tabs.filter { SavedLink.key($0.url) == key } }
        let atPlace = place == nil ? atPage : atPage.filter { fragment($0.url) == place }
        if let t = atPlace.first(where: \.active) ?? atPlace.first { return Hit(tab: t.id) }
        if let place, let t = atPage.first(where: \.active) ?? atPage.first {
            return Hit(tab: t.id, load: String(t.url.prefix { $0 != "#" }) + "#" + place)
        }

        let present = Set(ordered.flatMap { $0.tabs.map(\.id) })
        for saved in savedLinks where SavedLink.key(saved.url) == key && (place == nil || fragment(saved.url) == place) {
            if let t = holds.tabs(heldBy: saved.id).first(where: present.contains) { return Hit(tab: t) }
        }
        return nil
    }

    /// What follows "#", nil when nothing does.
    private static func fragment(_ url: String) -> Substring? {
        guard let hash = url.firstIndex(of: "#") else { return nil }
        let f = url[url.index(after: hash)...]
        return f.isEmpty ? nil : f
    }
}
