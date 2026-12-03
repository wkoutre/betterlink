import Foundation
import TabSyncCore

/// The sidebar's settings as saved in betterlink's defaults (the Sidebar page
/// and `betterlink sidebar settings set` both write them). Read all at once:
/// the app applies a change made by the command one setting at a time, and
/// applying one saves every setting the app holds, so a setting read after
/// another was applied came back as the app's old value (`--enabled on`
/// given with `--browsers` was lost).
public struct SidebarSettings: Equatable, Sendable {
    /// The browsers it attaches to, or nil when never chosen (every one installed).
    public var browsers: Set<String>?
    public var enabled: Bool
    public var side: SidebarSide
    public var takeOverTabs: Bool
    public var peekOnEdge: Bool
    public var switchToOpenTab: Bool
    public var shortcut: Shortcut
    public var findShortcut: Shortcut
    public var favoriteShortcuts: FavoriteShortcuts

    public static func load(_ d: UserDefaults) -> SidebarSettings {
        SidebarSettings(
            browsers: (d.array(forKey: "sidebar.browsers") as? [String]).map(Browser.sidebarHosts),
            enabled: d.bool(forKey: "sidebar.enabled"),
            side: SidebarSide(rawValue: d.string(forKey: "sidebar.side") ?? "") ?? .right,
            takeOverTabs: d.object(forKey: "sidebar.takeOverTabs") as? Bool ?? true,
            peekOnEdge: d.object(forKey: "sidebar.peek") as? Bool ?? true,
            switchToOpenTab: RoutedTab.isOn(in: d),
            shortcut: Shortcut.load(d, key: "sidebar.shortcut") ?? .sidebarDefault,
            findShortcut: Shortcut.load(d, key: "sidebar.findShortcut") ?? .findTabDefault,
            favoriteShortcuts: FavoriteShortcuts.load(d))
    }
}
