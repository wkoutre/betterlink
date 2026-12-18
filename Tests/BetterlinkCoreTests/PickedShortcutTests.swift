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
        #expect(PickedShortcut.loadAll(d) == [.saveTab: cmdD,
                                              .undo: PickedShortcut.undo.standard!, .redo: PickedShortcut.redo.standard!])
        PickedShortcut.saveTab.save(nil, d)
        #expect(PickedShortcut.saveTab.load(d) == nil)
    }

    /// Tab Above and Tab Below are none until picked (Nick, 2026-12-11: ⌘↑
    /// and ⌘↓ by default were intrusive), also on a Mac that saved none
    /// while they had keys; keys a person picked, ⌘↑ included, stay.
    @Test func tabAboveAndBelowAreNoneUntilPicked() throws {
        let d = try #require(UserDefaults(suiteName: "bl-picked-\(UUID().uuidString)"))
        #expect(PickedShortcut.tabAbove.standard == nil && PickedShortcut.tabBelow.standard == nil)
        #expect(PickedShortcut.tabAbove.load(d) == nil)
        #expect(PickedShortcut.tabBelow.load(d) == nil)
        // A Mac that set them to none while they started as ⌘↑ and ⌘↓.
        d.set("none", forKey: "sidebar.tabAboveShortcut")
        #expect(PickedShortcut.tabAbove.load(d) == nil)
        let cmdUp = try #require(Shortcut.parseAny("cmd+up"))
        PickedShortcut.tabAbove.save(cmdUp, d)
        #expect(PickedShortcut.tabAbove.load(d)?.display == "⌘↑")
        PickedShortcut.tabAbove.save(nil, d)
        #expect(PickedShortcut.tabAbove.load(d) == nil)
        #expect(d.object(forKey: "sidebar.tabAboveShortcut") == nil)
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
            #expect(p.standard?.isValid == true)
            #expect(p.problem(p.standard, toggle: .sidebarDefault, find: .findTabDefault, favorites: .standard,
                              picked: PickedShortcut.loadAll(d)) == nil)
        }
    }

    @Test func arrowsAreReadAsWordsOrGlyphs() {
        #expect(PickedShortcut.parse("cmd+up") == .some(Shortcut(keyCode: 126, modifiers: Shortcut.command, key: "↑")))
        #expect(PickedShortcut.parse("⌘↓") == .some(Shortcut(keyCode: 125, modifiers: Shortcut.command, key: "↓")))
        #expect(PickedShortcut.parse("ctrl+left")??.key == "←")
        #expect(PickedShortcut.parse("cmd+right")??.keyCode == 124)
        // An arrow alone moves the caret.
        #expect(PickedShortcut.parse("up") == nil)
    }

    /// Control-Tab and Control-Shift-Tab, the tab switcher's usual keys.
    @Test func tabIsReadAsAWordOrGlyph() {
        #expect(PickedShortcut.parse("ctrl+tab") == .some(Shortcut(keyCode: 48, modifiers: Shortcut.control, key: "⇥")))
        #expect(PickedShortcut.parse("ctrl+shift+tab") == .some(Shortcut(keyCode: 48, modifiers: Shortcut.control | Shortcut.shift, key: "⇥")))
        #expect(PickedShortcut.parse("⌃⇧⇥")??.display == "⌃⇧⇥")
        // Tab alone moves between fields.
        #expect(PickedShortcut.parse("tab") == nil)
    }

    @Test func takesCommandOrControlWithAKey() throws {
        #expect(PickedShortcut.parse("none") == .some(nil))
        #expect(PickedShortcut.parse("off") == .some(nil))
        #expect(PickedShortcut.parse("cmd+d")??.keyCode == 2)
        #expect(PickedShortcut.parse("⌃⌥S")??.key == "S")
        // A key alone types, and macOS refuses Shift alone. Quit and copy
        // are a person's choice (Nick, 2026-12-16).
        #expect(PickedShortcut.parse("d") == nil)
        #expect(PickedShortcut.parse("shift+d") == nil)
        #expect(PickedShortcut.parse("cmd+q")??.display == "⌘Q")
        #expect(PickedShortcut.parse("cmd+c")??.display == "⌘C")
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
        #expect(p(.findTabDefault)?.contains("Command Bar") == true)
        #expect(p(.sidebarDefault)?.contains("Show and hide") == true)
        #expect(p(ctrlJ)?.contains("Previous Tab") == true)
    }
}
