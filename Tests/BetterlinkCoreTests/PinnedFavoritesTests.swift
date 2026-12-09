import Testing
@testable import BetterlinkCore

@Suite struct PinnedFavoritesTests {
    @Test func aGridThatFitsShowsWholeAndDoesNotScroll() {
        #expect(PinnedFavorites.height(grid: 100, room: 600) == 100)
        #expect(!PinnedFavorites.scrolls(grid: 100, room: 600))
    }

    @Test func aGridExactlyAtTheLimitShowsWhole() {
        #expect(PinnedFavorites.height(grid: 300, room: 600) == 300)
        #expect(!PinnedFavorites.scrolls(grid: 300, room: 600))
    }

    /// However many Favorites there are, the folders and tabs keep half the sidebar.
    @Test func aTallGridStopsAtHalfTheRoomAndScrolls() {
        #expect(PinnedFavorites.height(grid: 2000, room: 600) == 300)
        #expect(PinnedFavorites.scrolls(grid: 2000, room: 600))
    }

    @Test func noFavoritesOrNoRoomTakeNothing() {
        #expect(PinnedFavorites.height(grid: 0, room: 600) == 0)
        #expect(PinnedFavorites.height(grid: 100, room: 0) == 0)
        #expect(PinnedFavorites.height(grid: 100, room: -5) == 0)
        #expect(PinnedFavorites.height(grid: -1, room: 600) == 0)
    }
}
