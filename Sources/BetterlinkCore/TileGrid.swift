import Foundation

/// Where the sidebar's Favorites tiles go: as many columns as fit at the
/// tiles' smallest width, the width shared out between them up to their
/// largest, the way SwiftUI's adaptive grid columns do. Pure, so it is unit
/// tested; the app's `TileGridLayout` places the tiles with it.
///
/// The Favorites used a `LazyVGrid`, which builds a tile only once it is near
/// the visible part of the list. Scrolled far below, the tiles at the top
/// didn't exist, so the list could not scroll the keyboard's cursor to one
/// (#122). Laid out here, every tile is built with the list, as the rows are.
public struct TileGrid: Equatable, Sendable {
    public var columns: Int
    public var tileWidth: Double
    /// Space before the first column: the leftover width when the tiles have
    /// reached their largest, split on both sides (the grid is centered).
    public var inset: Double
    public var spacing: Double

    public init(width: Double, minimum: Double, maximum: Double, spacing: Double) {
        let width = max(0, width)
        let minimum = max(1, minimum)
        let maximum = max(minimum, maximum)
        let columns = max(1, Int(((width + spacing) / (minimum + spacing)).rounded(.down)))
        let shared = (width - spacing * Double(columns - 1)) / Double(columns)
        let tile = min(maximum, max(0, shared))
        let used = tile * Double(columns) + spacing * Double(columns - 1)
        self.columns = columns
        self.tileWidth = tile
        self.inset = max(0, (width - used) / 2)
        self.spacing = spacing
    }

    /// The column and row of the tile at `index`, in reading order.
    public func cell(_ index: Int) -> (column: Int, row: Int) {
        (index % columns, index / columns)
    }

    /// How many rows `count` tiles take.
    public func rows(_ count: Int) -> Int { count == 0 ? 0 : (count + columns - 1) / columns }

    /// The left edge of a column.
    public func x(column: Int) -> Double { inset + Double(column) * (tileWidth + spacing) }
}
