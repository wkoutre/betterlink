import Foundation
import Testing
@testable import BetterlinkCore

/// Saved rows dragged back among the tabs (`unsave`): they leave, the links
/// they held come back in order for their tabs, and Undo puts them back.
struct SidebarUnsaveTests {
    @Test func unsavingGivesTheLinksInOrderAndUndoPutsThemBack() {
        var p = SidebarProfile(name: "P")
        let fav = SavedLink(title: "Fav", url: "https://fav.example")
        p.addFavorite(fav)
        let folder = p.addFolder("F")
        let a = SavedLink(title: "A", url: "https://a.example"), b = SavedLink(title: "B", url: "https://b.example")
        p.addLink(a, in: folder)
        let inner = p.addFolder("Inner", in: folder)
        p.addLink(b, in: inner)
        let loose = SavedLink(title: "L", url: "https://l.example")
        p.addLink(loose)
        let before = p

        let out = p.unsave([fav.id, folder, b.id])
        #expect(out.links.map(\.id) == [fav.id, a.id, b.id], "b once, inside its folder")
        #expect(p.favorites.isEmpty)
        #expect(p.items.map(\.id) == [loose.id])
        p.restore(out.removed)
        #expect(p == before)
    }

    @Test func nothingToUnsave() {
        var p = SidebarProfile(name: "P")
        let out = p.unsave([UUID()])
        #expect(out.removed.isEmpty && out.links.isEmpty)
    }
}
