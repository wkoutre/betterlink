import Foundation
import Testing
@testable import BetterlinkCore

/// The shortcuts that are none until picked: Add Tab to Favorites (#30),
/// Previous and Next Tab (#46).
struct PickedShortcutTests {
    @Test func noneUntilPicked() throws {
        let d = try #require(UserDefaults(suiteName: "bl-picked-\(UUID().uuidString)"))
        for p in PickedShortcut.all { #expect(p.load(d) == p.standard) }
        let cmdD = try #require(Shortcut.parseAny("cmd+d"))
        PickedShortcut.saveTab.save(cmdD, d)
        #expect(PickedShortcut.saveTab.load(d) == cmdD)
        #expect(PickedShortcut.recentBack.load(d) == nil)
        #expect(PickedShortcut.loadAll(d) == [.saveTab: cmdD, .tabAbove: PickedShortcut.tabAbove.standard!,
                                              .tabBelow: PickedShortcut.tabBelow.standard!,
                                              .undo: PickedShortcut.undo.standard!, .redo: PickedShortcut.redo.standard!])
        PickedShortcut.saveTab.save(nil, d)
        #expect(PickedShortcut.saveTab.load(d) == nil)
    }

    /// Tab Above and Tab Below are ⌘↑ and ⌘↓ until changed, and stay none
    /// once set to none.
    @Test func tabAboveAndBelowStartAsCommandArrows() throws {
        let d = try #require(UserDefaults(suiteName: "bl-picked-\(UUID().uuidString)"))
        #expect(PickedShortcut.tabAbove.load(d)?.display == "⌘↑")
        #expect(PickedShortcut.tabBelow.load(d)?.display == "⌘↓")
        PickedShortcut.tabAbove.save(nil, d)
        #expect(PickedShortcut.tabAbove.load(d) == nil)
        let ctrlUp = try #require(Shortcut.parseAny("ctrl+opt+up"))
        PickedShortcut.tabAbove.save(ctrlUp, d)
        #expect(PickedShortcut.tabAbove.load(d)?.display == "⌃⌥↑")
        PickedShortcut.tabAbove.save(PickedShortcut.tabAbove.standard, d)
        #expect(PickedShortcut.tabAbove.load(d) == PickedShortcut.tabAbove.standard)
        // Its standard keys clash with nothing else the sidebar has.
        for p in [PickedShortcut.tabAbove, .tabBelow] {
            #expect(p.problem(p.standard, toggle: .sidebarDefault, find: .findTabDefault, favorites: .standard,
                              picked: PickedShortcut.loadAll(d)) == nil)
        }
    }

    /// Undo and Redo in the sidebar with the browser in front: ⌃⌥Z and
    /// ⌃⌥⇧Z, which clash with none of the sidebar's other keys.
    @Test func undoAndRedoStartAsControlOptionZ() throws {
        let d = try #require(UserDefaults(suiteName: "bl-picked-\(UUID().uuidString)"))
        #expect(PickedShortcut.undo.load(d)?.display == "⌃⌥Z")
        #expect(PickedShortcut.redo.load(d)?.display == "⌃⌥⇧Z")
        #expect(PickedShortcut.parse("ctrl+opt+z") == .some(PickedShortcut.undo.standard))
        #expect(PickedShortcut.parse("ctrl+opt+shift+z") == .some(PickedShortcut.redo.standard))
        for p in [PickedShortcut.undo, .redo] {
            #expect(p.standard?.canVisitFavorite == true)
            #expect(p.problem(p.standard, toggle: .sidebarDefault, find: .findTabDefault, favorites: .standard,
                              picked: PickedShortcut.loadAll(d)) == nil)
        }
    }

    @Test func arrowsAreReadAsWordsOrGlyphs() {
        #expect(PickedShortcut.parse("cmd+up") == .some(PickedShortcut.tabAbove.standard))
        #expect(PickedShortcut.parse("⌘↓") == .some(PickedShortcut.tabBelow.standard))
        #expect(PickedShortcut.parse("ctrl+left")??.key == "←")
        #expect(PickedShortcut.parse("cmd+right")??.keyCode == 124)
        // An arrow alone moves the caret.
        #expect(PickedShortcut.parse("up") == nil)
    }

    @Test func takesCommandOrControlWithAKey() throws {
        #expect(PickedShortcut.parse("none") == .some(nil))
        #expect(PickedShortcut.parse("off") == .some(nil))
        #expect(PickedShortcut.parse("cmd+d")??.keyCode == 2)
        #expect(PickedShortcut.parse("⌃⌥S")??.key == "S")
        // A key alone types; quit and copy every app needs.
        #expect(PickedShortcut.parse("d") == nil)
        #expect(PickedShortcut.parse("shift+d") == nil)
        #expect(PickedShortcut.parse("cmd+q") == nil)
        #expect(PickedShortcut.parse("cmd+c") == nil)
        #expect(PickedShortcut.parse("nonsense") == nil)
    }

    @Test func clashesWithTheOtherSidebarShortcutsAreNamed() throws {
        let cmd1 = try #require(Shortcut.parseAny("cmd+1"))
        let cmdD = try #require(Shortcut.parseAny("cmd+d"))
        let ctrlJ = try #require(Shortcut.parseAny("ctrl+j"))
        let p = { (s: Shortcut?) in
            PickedShortcut.saveTab.problem(s, toggle: .sidebarDefault, find: .findTabDefault, favorites: .standard,
                                           picked: [.saveTab: cmdD, .recentBack: ctrlJ])
        }
        #expect(p(nil) == nil)
        #expect(p(cmdD) == nil) // its own
        #expect(p(cmd1)?.contains("Favorite 1") == true)
        #expect(p(.findTabDefault)?.contains("Find a Tab") == true)
        #expect(p(.sidebarDefault)?.contains("Show and hide") == true)
        #expect(p(ctrlJ)?.contains("Previous Tab") == true)
    }
}
