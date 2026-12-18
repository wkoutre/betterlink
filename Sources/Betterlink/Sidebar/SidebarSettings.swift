import BetterlinkCore
import Foundation
import TabSyncCore

/// The sidebar's settings as saved in betterlink's defaults (the Sidebar page
/// and `betterlink sidebar settings set` both write them). Read all at once:
/// the app applies a change made by the command one setting at a time, and
/// applying one saves every setting the app holds, so a setting read after
/// another was applied came back as the app's old value (`--enabled on`
/// given with `--browsers` was lost).
struct SidebarSettings: Equatable, Sendable {
    /// The browsers it attaches to, or nil when never chosen (every one installed).
    var browsers: Set<String>?
    var enabled: Bool
    var side: SidebarSide
    var takeOverTabs: Bool
    var peekOnEdge: Bool
    /// New tabs open at the top of the list, under the pinned ones (#39).
    var newTabsFirst: Bool
    var switchToOpenTab: Bool
    var shortcut: Shortcut
    var findShortcut: Shortcut
    var favoriteShortcuts: FavoriteShortcuts
    /// Add Tab to Favorites, Previous Tab, Next Tab, Tab Above and Tab Below, where set.
    var picked: [PickedShortcut: Shortcut]
    /// The note a sidebar shows when one of its shortcuts worked.
    var toasts: ShortcutToasts
    /// Previous Tab and Next Tab show the tab switcher with page previews (on until turned off).
    var tabPreviews: Bool

    static let tabPreviewsKey = "sidebar.tabPreviews"
    static func tabPreviews(in d: UserDefaults) -> Bool { d.object(forKey: tabPreviewsKey) as? Bool ?? true }

    static func load(_ d: UserDefaults) -> SidebarSettings {
        SidebarSettings(
            browsers: (d.array(forKey: "sidebar.browsers") as? [String]).map(Browser.sidebarHosts),
            enabled: d.bool(forKey: "sidebar.enabled"),
            side: SidebarSide(rawValue: d.string(forKey: "sidebar.side") ?? "") ?? .right,
            takeOverTabs: d.object(forKey: "sidebar.takeOverTabs") as? Bool ?? true,
            peekOnEdge: d.object(forKey: "sidebar.peek") as? Bool ?? true,
            newTabsFirst: d.bool(forKey: "sidebar.newTabsFirst"),
            switchToOpenTab: RoutedTab.isOn(in: d),
            shortcut: Shortcut.load(d, key: "sidebar.shortcut") ?? .sidebarDefault,
            findShortcut: Shortcut.load(d, key: "sidebar.findShortcut") ?? .findTabDefault,
            favoriteShortcuts: FavoriteShortcuts.load(d),
            picked: PickedShortcut.loadAll(d),
            toasts: ShortcutToasts.load(d),
            tabPreviews: tabPreviews(in: d))
    }
}
