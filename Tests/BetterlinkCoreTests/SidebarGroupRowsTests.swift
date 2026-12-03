import Foundation
import Testing
@testable import BetterlinkCore

/// Chrome's tab groups among the sidebar's rows (#34): a group's header is a
/// row the arrow keys stop on, and stands for nothing when rows are picked.
@Suite struct SidebarGroupRowsTests {
    @Test func groupHeadersComeWithTheTabsInTheirPlace() {
        let fav = SavedLink(title: "F", url: "https://f.example")
        var p = SidebarProfile(name: "P")
        p.addFavorite(fav)
        let rows = SidebarRows.visible(p, active: [], tabRows: [.tab(1), .group(7), .tab(2), .tab(3)])
        #expect(rows == [.favorite(fav.id), .tab(1), .group(7), .tab(2), .tab(3)])
        #expect(SidebarRows.move(.tab(1), by: 1, in: rows) == .group(7))
        // The plain list of tab ids is the same as tab rows.
        #expect(SidebarRows.visible(p, active: [], tabs: [1, 2]) == SidebarRows.visible(p, active: [], tabRows: [.tab(1), .tab(2)]))
    }

    @Test func aPickedGroupHeaderPicksNothingOfItsOwn() {
        let p = SidebarProfile(name: "P")
        let rows: [SidebarRowID] = [.group(7), .tab(2), .tab(3)]
        var picked = SidebarSelection()
        // Shift-click from the header to the last tab: the header is in the range.
        picked.click(.group(7))
        picked.extend(to: .tab(3), current: nil, in: rows)
        #expect(picked.count == 3)
        let parts = picked.parts(in: rows, of: p)
        #expect(parts.tabs == [2, 3])
        #expect(parts.saved.isEmpty)
        #expect(SidebarRows.current(in: rows, activeTab: 3, activeLinks: []) == .tab(3))
    }
}
