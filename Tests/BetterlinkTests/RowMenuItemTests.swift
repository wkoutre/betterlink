import AppKit
import BetterlinkCore
import Testing
@testable import Betterlink

/// A sidebar row's menu is data turned into an `NSMenu` when it opens, and
/// the menu, not SwiftUI, owns what its items call (issue 240): once the
/// menu is gone, nothing it held is left.
@MainActor
struct RowMenuItemTests {
    private func titles(_ menu: NSMenu) -> [String] {
        menu.items.map { $0.isSeparatorItem ? "---" : $0.title }
    }

    @Test func keepsTitlesOrderDividersAndSubmenus() {
        let menu = RowMenuItem.nsMenu([
            .button("Rename") {},
            .menu("Move to…", [.button("Favorites") {}, .divider, .button("Top Level") {}]),
            .divider,
            .button("Remove") {},
        ])
        #expect(titles(menu) == ["Rename", "Move to…", "---", "Remove"])
        let sub = menu.items[1].submenu
        #expect(sub.map(titles) == ["Favorites", "---", "Top Level"])
        #expect(sub?.title == "Move to…")
    }

    @Test func dropsSeparatorsAtTheEndsAndTwiceInARow() {
        // As when the optional items around them are left out.
        let menu = RowMenuItem.nsMenu([.divider, .button("Copy Link") {}, .divider, .divider, .button("Close Tab") {}, .divider])
        #expect(titles(menu) == ["Copy Link", "---", "Close Tab"])
        #expect(RowMenuItem.nsMenu([.divider]).items.isEmpty)
        // A submenu whose only other item is left out keeps no separator either.
        let sub = RowMenuItem.nsMenu([.menu("Add to Group", [.button("New Group") {}, .divider])]).items[0].submenu
        #expect(sub.map(titles) == ["New Group"])
    }

    @Test func disabledItemsStayDisabled() {
        let menu = RowMenuItem.nsMenu([.button("Move Up", enabled: false) {}, .button("Move Down") {}])
        // AppKit would otherwise enable an item whose target answers its action.
        #expect(!menu.autoenablesItems)
        #expect(menu.items.map(\.isEnabled) == [false, true])
    }

    @Test func carriesASwatchImage() {
        let dot = NSImage(size: NSSize(width: 10, height: 10))
        let menu = RowMenuItem.nsMenu([.button("Blue ✓", image: dot) {}])
        #expect(menu.items[0].image === dot)
    }

    @Test func choosingAnItemRunsItsActionAfterTheMenuCloses() async {
        var ran = 0
        let menu = RowMenuItem.nsMenu([.button("Copy Link") { ran += 1 }])
        // What AppKit does when the item is chosen: send its action to its target.
        let item = menu.items[0]
        _ = (item.target as? NSObject)?.perform(item.action)
        // Not inside the menu's tracking: on the next turn of the main queue.
        #expect(ran == 0)
        await withCheckedContinuation { done in DispatchQueue.main.async { done.resume() } }
        #expect(ran == 1)
    }

    @Test func nothingTheMenuCalledOutlivesIt() {
        final class Sidebar {}
        weak var held: Sidebar?
        weak var target: AnyObject?
        weak var gone: NSMenu?
        autoreleasepool {
            let sidebar = Sidebar()
            held = sidebar
            let menu = RowMenuItem.nsMenu([.menu("Icon", [.button("Remove Icon") { _ = sidebar }]), .button("Rename") { _ = sidebar }])
            target = menu.items[1].target
            gone = menu
            #expect(target != nil)
            // The item keeps its own target: AppKit holds `target` weakly.
            #expect(menu.items[1].representedObject as AnyObject? === target)
        }
        #expect(gone == nil)
        #expect(target == nil)
        #expect(held == nil)
    }
}

/// A right-click opens the menu of the row whose place holds the point, so
/// the menu is the clicked row's whatever hover last saw (after a rename,
/// hover stopped being reported and another row's menu opened).
struct RowMenuPlacesTests {
    private let a = UUID(), b = UUID(), c = UUID()

    private func list() -> RowMenuPlaces {
        let places = RowMenuPlaces()
        places.set(.folder(a), CGRect(x: 8, y: 0, width: 260, height: 30))
        places.set(.link(b), CGRect(x: 8, y: 31, width: 260, height: 30))
        places.set(.tab(7), CGRect(x: 8, y: 62, width: 260, height: 30))
        return places
    }

    @Test func findsTheRowUnderThePoint() {
        let places = list()
        #expect(places.row(at: CGPoint(x: 100, y: 15)) == .folder(a))
        #expect(places.row(at: CGPoint(x: 100, y: 45)) == .link(b))
        #expect(places.row(at: CGPoint(x: 100, y: 80)) == .tab(7))
        // Between two rows, and beside them: none, so the list's own menu.
        #expect(places.row(at: CGPoint(x: 100, y: 30.5)) == nil)
        #expect(places.row(at: CGPoint(x: 2, y: 15)) == nil)
    }

    @Test func aRowSlidingOverAnotherGoesToTheShorterThenTheNearer() {
        let places = RowMenuPlaces()
        // A folder with its open contents measured as one tall place, a row inside it.
        places.set(.folder(a), CGRect(x: 0, y: 0, width: 200, height: 90))
        places.set(.link(b), CGRect(x: 0, y: 30, width: 200, height: 30))
        #expect(places.row(at: CGPoint(x: 10, y: 40)) == .link(b))
        // Two rows of one height overlapping mid-animation: the one whose middle is nearer.
        places.set(.link(c), CGRect(x: 0, y: 50, width: 200, height: 30))
        #expect(places.row(at: CGPoint(x: 10, y: 56)) == .link(c))
        #expect(places.row(at: CGPoint(x: 10, y: 52)) == .link(b))
    }

    @Test func forgetsRowsThatAreGone() {
        let places = list()
        // The folder closed over its link: its place must not open a menu.
        places.keep([.folder(a), .tab(7)])
        #expect(places.row(at: CGPoint(x: 100, y: 45)) == nil)
        #expect(places.frames.count == 2)
    }

    @Test func theNewTabRowOpensNoMenu() {
        let places = list()
        places.excluded = CGRect(x: 8, y: 93, width: 260, height: 30)
        #expect(places.isExcluded(CGPoint(x: 100, y: 100)))
        #expect(!places.isExcluded(CGPoint(x: 100, y: 80)))
    }
}
