import Foundation
import Testing
@testable import BetterlinkCore

/// The keys a Command Bar row shows: the sidebar shortcut that does the same,
/// only where one is set and works.
struct CommandBarShortcutsTests {
    typealias E = CommandBar.Entry
    let toggle = Shortcut.sidebarDefault
    let find = Shortcut.findTabDefault
    let cmdShiftC = Shortcut(keyCode: 8, modifiers: Shortcut.command | Shortcut.shift, key: "C")
    let ctrlOptD = Shortcut(keyCode: 2, modifiers: Shortcut.control | Shortcut.option, key: "D")

    func working(picked: [PickedShortcut: Shortcut] = [:], favorites: FavoriteShortcuts = .standard,
                 enabled: Bool = true, pro: Bool = true) -> CommandBar.Keys {
        .working(enabled: enabled, toggle: toggle, find: find, favorites: favorites, picked: picked, pro: pro)
    }

    @Test func anActionShowsTheShortcutPickedForIt() {
        let keys = working(picked: [.copyCleanLink: cmdShiftC, .saveTab: ctrlOptD])
        #expect(CommandBar.shortcut(for: E(id: "tab.copyCleanLink", kind: .action, title: "Copy Clean Link"), keys) == cmdShiftC)
        #expect(CommandBar.shortcut(for: E(id: "tab.favorite", kind: .action, title: "Add Tab to Favorites"), keys) == ctrlOptD)
        #expect(CommandBar.shortcut(for: E(id: "sidebar.hide", kind: .action, title: "Hide Sidebar"), keys) == toggle)
        #expect(CommandBar.shortcut(for: E(id: "sidebar.show", kind: .action, title: "Show Sidebar"), keys) == toggle)
        #expect(CommandBar.shortcut(for: E(id: "bar.shortcut", kind: .action, title: "Change the Command Bar Shortcut"), keys) == find)
    }

    @Test func noShortcutSetShowsNothing() {
        let keys = working()
        #expect(CommandBar.shortcut(for: E(id: "tab.copyCleanLink", kind: .action, title: "Copy Clean Link"), keys) == nil)
        #expect(CommandBar.shortcut(for: E(id: "tab.favorite", kind: .action, title: "Add Tab to Favorites"), keys) == nil)
        // Actions no sidebar shortcut does, tabs and pages never show keys.
        #expect(CommandBar.shortcut(for: E(id: "tab.reload", kind: .action, title: "Reload Tab"), keys) == nil)
        #expect(CommandBar.shortcut(for: E(id: "t", kind: .tab, title: "Inbox"), keys) == nil)
        #expect(CommandBar.shortcut(for: E(id: "setting:sidebar", kind: .setting, title: "Sidebar"), keys) == nil)
    }

    @Test func aFavoriteShowsItsPositionsShortcut() {
        var p = SidebarProfile(name: "Work")
        let mail = SavedLink(title: "Mail", url: "https://mail.example.com/")
        let cal = SavedLink(title: "Calendar", url: "https://cal.example.com/")
        let docs = SavedLink(title: "Docs", url: "https://docs.example.com/")
        p.addFavorite(mail); p.addFavorite(cal); p.addLink(docs)
        let positions = CommandBar.favoritePositions(p)
        let keys = working(favorites: FavoriteShortcuts(modifiers: Shortcut.control))
        func row(_ l: SavedLink) -> E { E(id: "saved:" + l.id.uuidString, kind: .saved, title: l.title) }
        #expect(CommandBar.shortcut(for: row(mail), keys, favorites: positions)?.display == "⌃1")
        #expect(CommandBar.shortcut(for: row(cal), keys, favorites: positions)?.display == "⌃2")
        // A saved link that isn't a Favorite has no shortcut.
        #expect(CommandBar.shortcut(for: row(docs), keys, favorites: positions) == nil)
        // Favorites' shortcuts turned off.
        #expect(CommandBar.shortcut(for: row(mail), working(favorites: .off), favorites: positions) == nil)
    }

    @Test func favoritesShortcutsAreProOnly() {
        #expect(working(pro: false).favorites.isEmpty)
        #expect(working(pro: true).favorites.first??.display == "⌘1")
    }

    @Test func aSidebarThatIsOffHasNoWorkingShortcuts() {
        #expect(working(picked: [.copyCleanLink: cmdShiftC], enabled: false) == .none)
    }

    @Test func aClashingShortcutIsLeftOut() {
        // Copy Clean Link given the Command Bar's keys is never registered.
        let keys = working(picked: [.copyCleanLink: find, .saveTab: ctrlOptD])
        #expect(keys.picked[.copyCleanLink] == nil)
        #expect(keys.picked[.saveTab] == ctrlOptD)
        // A Favorite with the show/hide keys leaves them to show/hide.
        var favs = FavoriteShortcuts.off
        favs.set(0, toggle)
        favs.set(1, ctrlOptD)
        let k = working(favorites: favs)
        #expect(k.favorites[0] == nil)
        #expect(k.favorites[1] == ctrlOptD)
    }

    @Test func capsSplitModifiersFromTheKey() {
        #expect(Shortcut(keyCode: 6, modifiers: Shortcut.control | Shortcut.option | Shortcut.shift, key: "Z").caps == ["⌃", "⌥", "⇧", "Z"])
        #expect(Shortcut(keyCode: 49, modifiers: Shortcut.command, key: "Space").caps == ["⌘", "Space"])
    }
}
