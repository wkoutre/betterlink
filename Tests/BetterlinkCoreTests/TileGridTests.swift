import Testing
@testable import BetterlinkCore

@Suite struct TileGridTests {
    @Test func asManyColumnsAsFitAtTheSmallestWidth() {
        // 5 × 44 + 4 × 6 = 244 fits in 250; a sixth needs 294.
        let g = TileGrid(width: 250, minimum: 44, maximum: 64, spacing: 6)
        #expect(g.columns == 5)
        #expect(g.tileWidth == 45.2)
        #expect(g.inset == 0)
    }

    @Test func tilesStopGrowingAtTheLargestAndTheGridIsCentered() {
        // One column fits in 100 and would be 100 wide: it stops at 64.
        let g = TileGrid(width: 100, minimum: 60, maximum: 64, spacing: 6)
        #expect(g.columns == 1)
        #expect(g.tileWidth == 64)
        #expect(g.inset == 18)
    }

    @Test func alwaysOneColumnEvenWhenNarrowerThanATile() {
        let g = TileGrid(width: 20, minimum: 44, maximum: 64, spacing: 6)
        #expect(g.columns == 1)
        #expect(g.tileWidth == 20)
    }

    @Test func tilesFillRowsInReadingOrder() {
        let g = TileGrid(width: 250, minimum: 44, maximum: 64, spacing: 6)
        #expect(g.cell(0) == (0, 0))
        #expect(g.cell(4) == (4, 0))
        #expect(g.cell(5) == (0, 1))
        #expect(g.rows(0) == 0)
        #expect(g.rows(5) == 1)
        #expect(g.rows(14) == 3)
        #expect(g.x(column: 1) == g.tileWidth + 6)
    }
}
