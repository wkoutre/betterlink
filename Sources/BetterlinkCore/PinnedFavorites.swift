import Foundation

/// How tall the sidebar's Favorites are, held at the top of the list while
/// the folders and tabs scroll under them, as Dia holds its own.
///
/// They take as much height as their grid needs, up to `share` of the room
/// below the header. With at most `SidebarProfile.maxFavorites` that is a few
/// rows, well under it; only a very short or narrow sidebar, very large text,
/// or a profile saved with more Favorites before the limit reaches it. There
/// the grid stops and scrolls on its own, so the folders and tabs always keep
/// at least the other part of the sidebar. Pure, so it is unit tested; the
/// app's `PinnedTopLayout` sizes the Favorites with it.
public enum PinnedFavorites {
    /// The most of the room below the header the Favorites take.
    public static let share = 0.5

    /// The Favorites' height: the grid's whole height when it fits in
    /// `share` of `room`, or that share when it doesn't.
    public static func height(grid: Double, room: Double) -> Double {
        min(max(0, grid), max(0, room) * share)
    }

    /// Whether the grid is too tall to show whole, and scrolls on its own.
    public static func scrolls(grid: Double, room: Double) -> Bool {
        grid > height(grid: grid, room: room)
    }
}
