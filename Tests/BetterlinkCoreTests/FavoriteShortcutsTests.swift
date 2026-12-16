import Foundation
import Testing
@testable import BetterlinkCore

struct FavoriteShortcutsTests {
    @Test func theStandardOnesAreCommandAndTheDigits() {
        #expect(FavoriteShortcuts.standard.displays == (1...9).map { "⌘\($0)" })
        #expect(FavoriteShortcuts.standard.digitModifiers == Shortcut.command)
        // Each digit's own key code, 5 and 6 included (kVK_ANSI_5 is 23, kVK_ANSI_6 22).
        #expect(FavoriteShortcuts.standard[4]?.keyCode == 23)
        #expect(FavoriteShortcuts.standard[5]?.keyCode == 22)
        #expect(FavoriteShortcuts.standard[8]?.keyCode == 25)
        #expect(FavoriteShortcuts.off.isOff)
        #expect(FavoriteShortcuts.off.digitModifiers == nil)
    }

    @Test func anyCommandOrControlShortcutCanVisitAFavorite() {
        var s = FavoriteShortcuts.off
        let quit = s.set(0, Shortcut(keyCode: 12, modifiers: Shortcut.command, key: "Q"))
        let nextTab = s.set(1, Shortcut(keyCode: 48, modifiers: Shortcut.control, key: "⇥"))
        let shift = s.set(2, Shortcut(keyCode: 18, modifiers: Shortcut.shift, key: "1"))
        let bare = s.set(2, Shortcut(keyCode: 18, modifiers: 0, key: "1"))
        let option = s.set(2, Shortcut(keyCode: 18, modifiers: Shortcut.option, key: "1"))
        #expect(quit && nextTab && !shift && !bare && option)
        #expect(s.displays.prefix(3) == ["⌘Q", "⌃⇥", "⌥1"])
    }

    @Test func onlyFavoritesThatExistInTheWindowInFrontAreRegistered() {
        let s = FavoriteShortcuts.standard
        #expect(s.registered(favorites: nil) == [])
        #expect(s.registered(favorites: 0) == [])
        #expect(s.registered(favorites: 3) == [0, 1, 2])
        #expect(s.registered(favorites: 20) == Array(0..<9))
        var some = s
        some.set(1, nil)
        #expect(some.registered(favorites: 3) == [0, 2])
    }

    @Test func setRefusesADuplicateOrAKeyNoFavoriteCanUse() {
        var s = FavoriteShortcuts.standard
        let set1 = s.set(0, FavoriteShortcuts.standard[1])
        #expect(!set1)
        let set2 = s.set(0, Shortcut(keyCode: 18, modifiers: Shortcut.shift, key: "1"))
        #expect(!set2)
        let set3 = s.set(9, nil)
        #expect(!set3)
        #expect(s == .standard)
        let k = Shortcut(keyCode: 40, modifiers: Shortcut.control | Shortcut.option, key: "K")
        let set4 = s.set(2, k)
        #expect(set4)
        #expect(s[2] == k)
        #expect(s.digitModifiers == nil)
    }

    @Test func parseReadsOffModifiersOrAList() {
        #expect(FavoriteShortcuts.parse("off") == .off)
        #expect(FavoriteShortcuts.parse("cmd") == .standard)
        #expect(FavoriteShortcuts.parse("⌘") == .standard)
        #expect(FavoriteShortcuts.parse("ctrl+opt") == FavoriteShortcuts(modifiers: Shortcut.control | Shortcut.option))
        #expect(FavoriteShortcuts.parse("⌃⌥")?.displays.first == "⌃⌥1")
        let list = FavoriteShortcuts.parse("cmd+1, none, ctrl+opt+k")
        #expect(list?.displays == ["⌘1", "none", "⌃⌥K"] + Array(repeating: "none", count: 6))
        // Shift alone types capitals; a key twice; ten of them. ⌘Q is allowed.
        #expect(FavoriteShortcuts.parse("shift") == nil)
        #expect(FavoriteShortcuts.parse("cmd+q")?.displays.first == "⌘Q")
        #expect(FavoriteShortcuts.parse("cmd+1,cmd+1") == nil)
        #expect(FavoriteShortcuts.parse(Array(repeating: "none", count: 10).joined(separator: ",")) == nil)
        #expect(FavoriteShortcuts.parse("banana") == nil)
    }

    @Test func itClashesWithTheSidebarsOtherShortcuts() {
        let s = FavoriteShortcuts(modifiers: Shortcut.control | Shortcut.option)
        #expect(s.problem(toggle: .sidebarDefault, find: .findTabDefault) == nil)
        let clash = Shortcut(keyCode: 18, modifiers: Shortcut.control | Shortcut.option, key: "1")
        #expect(s.problem(toggle: clash, find: .findTabDefault)?.contains("⌃⌥1") == true)
        #expect(FavoriteShortcuts.standard.problem(toggle: .sidebarDefault, find: .findTabDefault) == nil)
    }

    @Test func itRoundTripsThroughDefaultsAndDropsWhatItCantUse() throws {
        let d = try #require(UserDefaults(suiteName: "bl-favkeys-\(UUID().uuidString)"))
        #expect(FavoriteShortcuts.load(d) == .standard)
        var s = FavoriteShortcuts.off
        s.set(3, Shortcut(keyCode: 40, modifiers: Shortcut.command, key: "K"))
        s.save(d)
        #expect(FavoriteShortcuts.load(d) == s)
        FavoriteShortcuts.off.save(d)
        #expect(FavoriteShortcuts.load(d).isOff)
        // Stored by an older or edited file: too short, Shift alone, a duplicate.
        let q = Shortcut(keyCode: 12, modifiers: Shortcut.shift, key: "Q")
        let one = FavoriteShortcuts.standard[0]
        let raw = try JSONEncoder().encode(["slots": [one, q, one]])
        d.set(raw, forKey: FavoriteShortcuts.defaultsKey)
        #expect(FavoriteShortcuts.load(d).displays == ["⌘1"] + Array(repeating: "none", count: 8))
    }
}
