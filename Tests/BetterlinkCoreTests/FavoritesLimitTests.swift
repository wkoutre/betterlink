import Foundation
import Testing
@testable import BetterlinkCore

/// A Sidebar Profile holds at most `SidebarProfile.maxFavorites` Favorites
/// (Nick, 2026-12-09): every way in refuses past it, and an import keeps
/// what doesn't fit in the list instead of losing it.
@Suite struct FavoritesLimitTests {
    private let max = SidebarProfile.maxFavorites

    private func link(_ i: Int) -> SavedLink { SavedLink(title: "L\(i)", url: "https://l\(i).example/") }

    private func full() -> SidebarProfile {
        var p = SidebarProfile(name: "Full")
        for i in 0..<max { p.addFavorite(link(i)) }
        return p
    }

    @Test func theLimitIsSixteen() {
        #expect(max == 16)
        #expect(full().favorites.count == 16 && full().favoritesFull)
    }

    @Test func addingAndDroppingANewLinkIsRefusedWhenFull() {
        var p = full()
        p.addFavorite(link(99))
        p.insert(link(98), at: .favorites(0))
        #expect(p.favorites.count == max)
        #expect(!p.allLinks.contains { $0.url == link(99).url || $0.url == link(98).url })
    }

    @Test func aSavedLinkCantMoveIntoAFullGridButFavoritesStillReorder() {
        var p = full()
        let saved = link(50)
        p.addLink(saved)
        #expect(!p.canPlace(saved.id, at: .favorites(0)))
        p.place(saved.id, at: .favorites(0))
        #expect(p.favorites.count == max && p.items.count == 1)
        // Reordering inside a full grid is fine.
        let last = p.favorites[max - 1].id
        p.place(last, at: .favorites(0))
        #expect(p.favorites.first?.id == last && p.favorites.count == max)
        // And a Favorite out to the list makes room again.
        p.place(last, at: .items(parent: nil, index: 0))
        #expect(!p.favoritesFull)
        #expect(p.canPlace(saved.id, at: .favorites(0)))
    }

    @Test func severalAtOnceFillOnlyTheRoomLeftInOrder() {
        var p = SidebarProfile(name: "Almost")
        for i in 0..<(max - 2) { p.addFavorite(link(i)) }
        let a = link(100), b = link(101), c = link(102)
        p.addLink(a); p.addLink(b)
        let moved = p.place([a.id, b.id], adding: [c], at: .favorites(.max))
        #expect(moved == [a.id, b.id])
        #expect(p.favorites.count == max)
        #expect(!p.allLinks.contains { $0.id == c.id })
        // Full: nothing more comes in.
        var q = p
        let none = q.place([], adding: [link(103)], at: .favorites(0))
        #expect(none.isEmpty)
        #expect(q == p)
    }

    @Test func undoPutsARemovedFavoriteInTheListWhenTheGridFilledMeanwhile() throws {
        var p = full()
        let first = p.favorites[0]
        let taken = p.take(first.id)
        let removed = try #require(taken)
        p.addFavorite(link(77))
        p.restore(removed)
        #expect(p.favorites.count == max)
        #expect(p.items.contains { $0.id == first.id })
    }

    @Test func anImportKeepsFavoritesThatDontFitAtTheTopOfItsList() {
        let pinned = (0..<(max + 3)).map(link)
        var lib = SidebarLibrary(profiles: [SidebarProfile(name: "Starter")])
        let imp = ImportedSidebar(name: "Space", favorites: pinned, items: [.link(link(500))])
        let id = lib.addProfiles([imp])[0]
        let p = lib.profiles.first { $0.id == id }!
        #expect(p.favorites.map(\.url) == pinned.prefix(max).map(\.url))
        #expect(p.items.map(\.id) == pinned.suffix(3).map(\.id) + [p.items.last!.id])

        var into = full()
        into.add(ImportedSidebar(name: "More", favorites: [link(600)]), inFolder: "Imported")
        guard case .folder(let f) = into.items.last else { Issue.record("no folder"); return }
        #expect(SidebarProfile.links(in: f.items).map(\.url) == [link(600).url])
    }
}
