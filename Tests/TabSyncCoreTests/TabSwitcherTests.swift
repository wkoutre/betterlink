import Foundation
import Testing
@testable import TabSyncCore

struct TabSwitcherTests {
    @Test func recencyPutsEachTabInFrontAtTheHead() {
        var r = TabRecency()
        for id in [1, 2, 3, 2, 4] { r.visited(id) }
        #expect(r.tabs == [4, 2, 3, 1])
        r.visited(4)
        #expect(r.tabs == [4, 2, 3, 1], "the tab already in front changes nothing")
    }

    /// Unlike TabHistory, going back to an older tab drops nothing.
    @Test func goingBackKeepsEveryTab() {
        var r = TabRecency()
        for id in [1, 2, 3, 1] { r.visited(id) }
        #expect(r.tabs == [1, 3, 2])
    }

    @Test func recencyKeepsItsCapacity() {
        var r = TabRecency()
        for id in 0..<(TabRecency.capacity + 5) { r.visited(id) }
        #expect(r.tabs.count == TabRecency.capacity)
        #expect(r.tabs.first == TabRecency.capacity + 4)
        #expect(!r.tabs.contains(4) && r.tabs.contains(5))
    }

    @Test func orderIsTheTabInFrontThenMostRecentThenTheRestInWindowOrder() {
        var r = TabRecency()
        // Tabs of another window (90) and closed tabs (77) are left out.
        for id in [77, 30, 90, 10, 20] { r.visited(id) }
        #expect(r.order(window: [10, 20, 30, 40, 50], active: 20) == [20, 10, 30, 40, 50])
        // The browser says a tab is in front that the list hasn't heard of yet.
        #expect(r.order(window: [10, 20, 30, 40, 50], active: 50) == [50, 20, 10, 30, 40])
        // No tab in front known.
        #expect(r.order(window: [10, 20, 40], active: nil) == [20, 10, 40])
        #expect(TabRecency().order(window: [3, 1, 2], active: 1) == [1, 3, 2])
    }

    @Test func nextGoesToTheTabBeforeAndOnward() throws {
        var s = try #require(TabSwitcher(tabs: [5, 6, 7, 8], forward: true))
        #expect(s.chosen == 6, "a quick press of Next Tab is the tab you were on before")
        s.step(forward: true)
        #expect(s.chosen == 7)
        s.step(forward: true); s.step(forward: true)
        #expect(s.chosen == 5, "it wraps round to the tab in front")
        s.step(forward: false)
        #expect(s.chosen == 8, "and back")
    }

    @Test func previousStartsAtTheTabUsedLongestAgo() throws {
        var s = try #require(TabSwitcher(tabs: [5, 6, 7], forward: false))
        #expect(s.chosen == 7)
        s.step(forward: false)
        #expect(s.chosen == 6)
        s.step(forward: false); s.step(forward: false)
        #expect(s.chosen == 7)
    }

    @Test func twoTabsFlipBetweenEachOther() throws {
        var s = try #require(TabSwitcher(tabs: [1, 2], forward: true))
        #expect(s.chosen == 2)
        s.step(forward: true)
        #expect(s.chosen == 1)
        #expect(TabSwitcher(tabs: [1, 2], forward: false)?.chosen == 2)
    }

    @Test func aWindowWithOneTabHasNoSwitcher() {
        #expect(TabSwitcher(tabs: [1], forward: true) == nil)
        #expect(TabSwitcher(tabs: [], forward: false) == nil)
    }

    @Test func aClickChoosesItsCard() throws {
        var s = try #require(TabSwitcher(tabs: [1, 2, 3], forward: true))
        let three = s.choose(3)
        #expect(three && s.chosen == 3)
        let nine = s.choose(9)
        #expect(!nine && s.chosen == 3)
    }

    /// Carbon masks: command 256, shift 512, option 2048, control 4096.
    @Test func theKeysHeldAreTheShortcutsLessShift() {
        let control: UInt32 = 4096, shift: UInt32 = 512, option: UInt32 = 2048, command: UInt32 = 256
        #expect(TabSwitcher.held(by: control) == control)
        #expect(TabSwitcher.held(by: control | shift) == control, "⌃⇧⇥ and ⌃⇥ share ⌃")
        #expect(TabSwitcher.held(by: command | option) == command | option)
    }

    @Test func itSwitchesOnlyOnceEveryHeldKeyIsUp() {
        let control: UInt32 = 4096, shift: UInt32 = 512, option: UInt32 = 2048, command: UInt32 = 256
        #expect(!TabSwitcher.letGo(down: control, hold: control))
        #expect(!TabSwitcher.letGo(down: control | shift, hold: control))
        #expect(TabSwitcher.letGo(down: shift, hold: control), "Shift alone doesn't keep it open")
        #expect(TabSwitcher.letGo(down: 0, hold: control))
        #expect(!TabSwitcher.letGo(down: option, hold: command | option), "one of ⌘⌥ still down")
        #expect(TabSwitcher.letGo(down: 0, hold: command | option))
    }
}

/// A page picture reaches the app: `image` is read off the `preview` line
/// (it was missing from Inbound's coding keys, so every picture decoded as nil).
@Suite struct TabPreviewMessageTests {
    @Test func aPreviewLineKeepsItsPicture() throws {
        let line = #"{"type":"preview","tabId":7,"windowId":2,"image":"data:image/jpeg;base64,/9j/4AAQ"}"#
        let m = try JSONDecoder().decode(Inbound.self, from: Data(line.utf8))
        #expect(m.type == "preview")
        #expect(m.tabId == 7)
        #expect(m.windowId == 2)
        #expect(m.image == "data:image/jpeg;base64,/9j/4AAQ")
    }
}

/// ⌃← and ⌃→ while ⌃⇥ holds it open (Nick, 2026-12-18). macOS takes those
/// keys for its Space shortcuts before any registered hot key, so the app
/// reads them from an event tap while the switcher is open and asks this.
@Suite struct TabSwitcherArrowTests {
    let control: UInt32 = 4096, shift: UInt32 = 512, option: UInt32 = 2048

    @Test func leftGoesBackAndRightGoesOn() {
        #expect(TabSwitcher.arrow(keyCode: 123, down: control, hold: control) == false)
        #expect(TabSwitcher.arrow(keyCode: 124, down: control, hold: control) == true)
    }

    @Test func shiftMayComeAndGo() {
        #expect(TabSwitcher.arrow(keyCode: 124, down: control | shift, hold: control) == true)
    }

    @Test func otherKeysAndOtherModifiersAreLeftAlone() {
        #expect(TabSwitcher.arrow(keyCode: 125, down: control, hold: control) == nil, "↓")
        #expect(TabSwitcher.arrow(keyCode: 0, down: control, hold: control) == nil)
        #expect(TabSwitcher.arrow(keyCode: 124, down: control | option, hold: control) == nil)
        #expect(TabSwitcher.arrow(keyCode: 124, down: 0, hold: control) == nil, "keys already let go")
    }
}
