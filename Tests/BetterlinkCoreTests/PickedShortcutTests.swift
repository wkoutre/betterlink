import Foundation
import Testing
@testable import BetterlinkCore

/// The shortcuts that are none until picked: Add Tab to Favorites (#30),
/// Previous and Next Tab (#46).
struct PickedShortcutTests {
    @Test func noneUntilPicked() throws {
        let d = try #require(UserDefaults(suiteName: "bl-picked-\(UUID().uuidString)"))
        for p in PickedShortcut.all { #expect(p.load(d) == nil) }
        let cmdD = try #require(Shortcut.parseAny("cmd+d"))
        PickedShortcut.saveTab.save(cmdD, d)
        #expect(PickedShortcut.saveTab.load(d) == cmdD)
        #expect(PickedShortcut.recentBack.load(d) == nil)
        #expect(PickedShortcut.loadAll(d) == [.saveTab: cmdD])
        PickedShortcut.saveTab.save(nil, d)
        #expect(PickedShortcut.saveTab.load(d) == nil)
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
