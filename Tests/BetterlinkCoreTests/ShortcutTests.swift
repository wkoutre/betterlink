import Foundation
import Testing
@testable import BetterlinkCore

struct ShortcutTests {
    @Test func theDefaultIsControlOptionS() {
        #expect(Shortcut.sidebarDefault.display == "⌃⌥S")
        #expect(Shortcut.sidebarDefault.isValid)
    }

    @Test func displayFollowsTheMenuOrder() {
        let s = Shortcut(keyCode: 0, modifiers: Shortcut.command | Shortcut.shift | Shortcut.control | Shortcut.option, key: "A")
        #expect(s.display == "⌃⌥⇧⌘A")
    }

    /// Only a key alone or with only Shift is refused: it would take that
    /// letter from typing in the browser. macOS registers every one of these
    /// (measured on macOS 27.2.1), so Option alone is a person's choice.
    @Test func onlyAKeyAloneOrWithShiftOrNoKeyAreRefused() {
        #expect(!Shortcut(keyCode: 0, modifiers: Shortcut.shift, key: "A").isValid)
        #expect(!Shortcut(keyCode: 0, modifiers: 0, key: "A").isValid)
        #expect(!Shortcut(keyCode: 0, modifiers: Shortcut.control, key: "").isValid)
        #expect(Shortcut(keyCode: 1, modifiers: Shortcut.option, key: "S").isValid)
        #expect(Shortcut(keyCode: 1, modifiers: Shortcut.option | Shortcut.shift, key: "S").isValid)
        #expect(Shortcut(keyCode: 1, modifiers: Shortcut.control | Shortcut.shift, key: "S").isValid)
    }

    /// Nick, 2026-12-16: "if that's what I want, then that's what I want".
    /// Command shortcuts, the browser's and every app's too, can be picked.
    @Test func commandShortcutsAndTheBrowsersOwnAreAllowed() {
        #expect(Shortcut(keyCode: 40, modifiers: Shortcut.command, key: "K").isValid)
        #expect(Shortcut(keyCode: 17, modifiers: Shortcut.command, key: "T").isValid)
        #expect(Shortcut(keyCode: 34, modifiers: Shortcut.command | Shortcut.option, key: "I").isValid)
        #expect(Shortcut(keyCode: 12, modifiers: Shortcut.command, key: "Q").isValid)
        #expect(Shortcut(keyCode: 8, modifiers: Shortcut.command, key: "C").isValid)
        #expect(Shortcut(keyCode: 6, modifiers: Shortcut.command | Shortcut.shift, key: "Z").isValid)
        #expect(Shortcut(keyCode: 48, modifiers: Shortcut.control, key: "⇥").isValid)
        #expect(Shortcut(keyCode: 3, modifiers: Shortcut.control | Shortcut.command, key: "F").isValid)
    }

    @Test func keysOthersUseGetANoteNamingWhatTheyReplace() {
        let front = "While a browser window with a sidebar is in front"
        #expect(Shortcut(keyCode: 8, modifiers: Shortcut.command, key: "C").takeover(does: "Copy Clean Link")
                == "\(front), ⌘C is Copy Clean Link, not Copy.")
        #expect(Shortcut(keyCode: 12, modifiers: Shortcut.command, key: "Q").usualUse == "Quit")
        #expect(Shortcut(keyCode: 6, modifiers: Shortcut.command | Shortcut.shift, key: "Z").usualUse == "Redo")
        #expect(Shortcut(keyCode: 19, modifiers: Shortcut.command, key: "2").usualUse == "the browser's tab 2")
        #expect(Shortcut(keyCode: 25, modifiers: Shortcut.command, key: "9").usualUse == "the browser's last tab")
        #expect(Shortcut(keyCode: 48, modifiers: Shortcut.control, key: "⇥").usualUse == "the browser's next tab")
        #expect(Shortcut(keyCode: 3, modifiers: Shortcut.control | Shortcut.command, key: "F").usualUse == "Enter Full Screen")
        // Any other Command key may be the browser's or a page's.
        #expect(Shortcut(keyCode: 40, modifiers: Shortcut.command, key: "K").takeover(does: "Command Bar")
                == "\(front), ⌘K is Command Bar, even where the browser or a page uses it.")
        // Control keys nobody else uses get no note, the defaults included.
        #expect(Shortcut.sidebarDefault.takeover(does: "x") == nil)
        #expect(Shortcut.findTabDefault.takeover(does: "x") == nil)
        #expect(PickedShortcut.undo.standard?.takeover(does: "x") == nil)
        #expect(Shortcut(keyCode: 1, modifiers: Shortcut.control, key: "S").takeover(does: "x") == nil)
        // Option alone types a character.
        #expect(Shortcut(keyCode: 1, modifiers: Shortcut.option, key: "S").takeover(does: "Command Bar")
                == "\(front), ⌥S is Command Bar, so it no longer types a character or moves the text cursor there.")
    }

    @Test func specialKeysGetReadableLabels() {
        #expect(Shortcut.label(keyCode: 49, typed: " ") == "Space")
        #expect(Shortcut.label(keyCode: 122, typed: "\u{F704}") == "F1")
        #expect(Shortcut.label(keyCode: 126, typed: "\u{F700}") == "↑")
        #expect(Shortcut.label(keyCode: 1, typed: "s") == "S")
        #expect(Shortcut.label(keyCode: 200, typed: "\u{F750}") == "")
    }

    @Test func itRoundTripsThroughDefaultsAndIgnoresJunk() throws {
        let d = try #require(UserDefaults(suiteName: "bl-shortcut-\(UUID().uuidString)"))
        let s = Shortcut(keyCode: 11, modifiers: Shortcut.control | Shortcut.option, key: "B")
        s.save(d, key: "k")
        #expect(Shortcut.load(d, key: "k") == s)
        d.set(Data("nope".utf8), forKey: "k")
        #expect(Shortcut.load(d, key: "k") == nil)
    }

    @Test func parseReadsWordsAndGlyphs() {
        #expect(Shortcut.parse("ctrl+opt+f") == .findTabDefault)
        #expect(Shortcut.parse("Control + Option + F") == .findTabDefault)
        #expect(Shortcut.parse("⌃⌥F") == .findTabDefault)
        #expect(Shortcut.parse("⌃⌥S") == .sidebarDefault)
        #expect(Shortcut.parse("ctrl+shift+1")?.display == "⌃⇧1")
        #expect(Shortcut.parse("ctrl+space")?.display == "⌃Space")
        #expect(Shortcut.parse("cmd+k")?.display == "⌘K")
        #expect(Shortcut.parse("⇧⌘S")?.display == "⇧⌘S")
        #expect(Shortcut.parse("opt+f")?.display == "⌥F")
    }

    @Test func parseRefusesWhatCantBeAShortcut() {
        #expect(Shortcut.parse("shift+f") == nil)        // no Command, Control or Option
        #expect(Shortcut.parse("ctrl+hyper+f") == nil)   // unknown modifier
        #expect(Shortcut.parse("ctrl+f13") == nil)       // unknown key
        #expect(Shortcut.parse("f") == nil)
        #expect(Shortcut.parse("") == nil)
    }
}
