import Foundation
import Testing
@testable import BetterlinkCore

struct ShortcutToastsTests {
    /// Nick, 2026-12-16: on by default, off per shortcut or for all.
    @Test func onAtTheTopForEveryShortcutUntilChanged() throws {
        let d = try #require(UserDefaults(suiteName: "bl-toasts-\(UUID().uuidString)"))
        let t = ShortcutToasts.load(d)
        #expect(t.on)
        #expect(t.position == .top)
        for k in ShortcutToasts.kinds { #expect(t.shows(k)) }
    }

    @Test func offForAllOrForOne() {
        var t = ShortcutToasts()
        t.set(ShortcutToasts.kind(.copyCleanLink), shown: false)
        #expect(!t.shows(ShortcutToasts.kind(.copyCleanLink)))
        #expect(t.shows(ShortcutToasts.favorites))
        t.on = false
        #expect(!t.shows(ShortcutToasts.favorites))
        // Turning all back on keeps the one turned off.
        t.on = true
        #expect(!t.shows(ShortcutToasts.kind(.copyCleanLink)))
        t.set(ShortcutToasts.kind(.copyCleanLink), shown: true)
        #expect(t.shows(ShortcutToasts.kind(.copyCleanLink)))
    }

    @Test func everyPickedShortcutAndTheFavoritesHaveAKindByTheirCommandName() {
        #expect(ShortcutToasts.kinds.map(\.name) == ["favoriteShortcuts"] + PickedShortcut.all.map(\.name))
        #expect(Set(ShortcutToasts.kinds.map(\.name)).count == ShortcutToasts.kinds.count)
        // Labelled as the Sidebar page's rows are.
        #expect(ShortcutToasts.kinds.map(\.label) == ["Go to a Favorite", "Add tab to Favorites", "Previous tab", "Next tab",
                                                     "Tab above", "Tab below", "Undo", "Redo", "Copy clean link"])
    }

    @Test func itRoundTripsAndDropsUnknownNames() throws {
        let d = try #require(UserDefaults(suiteName: "bl-toasts-\(UUID().uuidString)"))
        let t = ShortcutToasts(on: false, position: .bottom, off: ["undoShortcut"])
        t.save(d)
        #expect(ShortcutToasts.load(d) == t)
        d.set(["undoShortcut", "nonsense"], forKey: ShortcutToasts.offKey)
        d.set("sideways", forKey: ShortcutToasts.positionKey)
        #expect(ShortcutToasts.load(d).off == ["undoShortcut"])
        #expect(ShortcutToasts.load(d).position == .top)
    }

    @Test func parseOffReadsNamesOrNone() {
        #expect(ShortcutToasts.parseOff("none") == [])
        #expect(ShortcutToasts.parseOff("copyCleanLinkShortcut, favoriteShortcuts") == ["copyCleanLinkShortcut", "favoriteShortcuts"])
        #expect(ShortcutToasts.parseOff("copyCleanLinkShortcut,banana") == nil)
    }

    @Test func theNoteSaysWhatToWhatAndTheKeys() {
        let t = ShortcutToast(title: "Clean link copied", detail: "2 trackers taken off", keys: "⌘C")
        #expect(t.spoken == "Clean link copied: 2 trackers taken off, ⌘C")
        #expect(ShortcutToast(title: "Undo", detail: "", keys: "⌃⌥Z").detail == nil)
        #expect(ShortcutToast(title: "Undo", keys: "⌃⌥Z").spoken == "Undo, ⌃⌥Z")
        // A Command Bar pick of an action with no shortcut says what happened alone.
        #expect(ShortcutToast(title: "Tab above", detail: "Inbox", keys: "").spoken == "Tab above: Inbox")
    }
}
