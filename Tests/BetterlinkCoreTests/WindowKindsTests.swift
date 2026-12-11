import Foundation
import Testing
@testable import BetterlinkCore

/// Readings taken live on 2026-11-25 with throwaway profiles, Chrome for
/// Testing 158 and Brave 158 alike, and from Dia 1.58.2 read only on
/// 2026-11-28. Every window here is an AXWindow/AXStandardWindow with close,
/// minimize, zoom and full screen buttons. A group of tabs is an AXTabGroup,
/// or an AXList as in Dia; a tab an AXTabButton in one.
@Suite struct WindowKindsTests {
    typealias R = WindowKinds.Reading

    /// A normal window: one tab group, with the tabs across the top, in a
    /// column or the column collapsed.
    let normal = R(tabGroups: 1, tabs: 1)
    /// window.open with "popup" (an extension's palette): a toolbar with an
    /// address field, no tabs.
    let popup = R(tabGroups: 0, tabs: 0)
    /// --app=URL, and DevTools on its own: neither tabs nor toolbar.
    let appWindow = R(tabGroups: 0, tabs: 0)
    /// A window of a browser that shows its tabs in no group the walk knows:
    /// what every Dia window read as while only tab groups counted.
    let untabbed = R(tabGroups: 0, tabs: 0)
    /// Dia's own browser window (bigBrowserWindow_…): its sidebar's tabs are
    /// AXRadioButton/AXTabButton in an AXList/AXCollectionList.
    let dia = R(tabGroups: 1, tabs: 1)

    /// As many looks without tabs as a window gets before it is not one.
    let looks = 1 + WindowKinds.waits.count

    @Test func inABrowserSeenWithTabsOnlyAWindowSeenWithThemIsABrowserWindow() {
        var k = WindowKinds()
        k.saw([1: normal])
        #expect(k.readable)
        #expect(k.kind(of: 1) == .browser)
        k.saw([2: popup])
        #expect(k.kind(of: 2) != .browser)
        k.saw([3: appWindow])
        #expect(k.kind(of: 3) != .browser)
        // A second normal window, tabs there at the first look.
        k.saw([4: normal])
        #expect(k.kind(of: 4) == .browser && k.wait(for: 4) == nil)
    }

    /// betterlink starting beside a browser with a palette open: the windows
    /// come in any order, and all are read before any is judged.
    @Test func aPopupReadInTheSameLookAsANormalWindowIsNeverABrowserWindow() {
        var k = WindowKinds()
        k.saw([2: popup, 1: normal])
        #expect(k.kind(of: 1) == .browser)
        #expect(k.kind(of: 2) == .unknown)
    }

    @Test func aWindowNotKnownYetGetsAFewMoreLooksThenIsNotOne() {
        var k = WindowKinds()
        k.saw([1: normal])
        var waited: TimeInterval = 0
        for look in 1...looks {
            #expect(k.kind(of: 2) == .unknown, "before look \(look)")
            k.saw([2: popup])
            waited += k.wait(for: 2) ?? 0
        }
        #expect(k.kind(of: 2) == .notBrowser)
        #expect(k.wait(for: 2) == nil)
        // Bounded: five more looks over three seconds, then none.
        #expect(looks == 6)
        #expect(abs(waited - 3.0) < 0.001)
    }

    @Test func aWindowStillOpeningIsABrowserWindowOnceItsTabsShowAndStaysOne() {
        var k = WindowKinds()
        k.saw([1: normal])
        k.saw([2: R(tabGroups: 0, tabs: 0)])
        #expect(k.kind(of: 2) == .unknown && k.wait(for: 2) == WindowKinds.waits[0])
        // The group is there before its tabs are: a window meant to hold
        // tabs, so a browser window already (no extension to wait for), and
        // still looked at.
        k.saw([2: R(tabGroups: 1, tabs: 0)])
        #expect(k.kind(of: 2) == .browser && k.wait(for: 2) == WindowKinds.waits[1])
        k.saw([2: normal])
        #expect(k.kind(of: 2) == .browser && k.wait(for: 2) == nil)
        #expect(k.sawTabs(in: 2))
        // Its tabs out of sight later (full screen, the tab strip changing
        // places): still a browser window.
        for _ in 0..<10 { k.saw([2: R(tabGroups: 0, tabs: 0)]) }
        #expect(k.kind(of: 2) == .browser)
    }

    /// Safari 27 (2026-12-03, MAC-MINI-24): a window with one tab hides its
    /// tab bar, so it reads as its page area's tab group and no tab, while
    /// its windows with two tabs or more show them. Looks can't tell such a
    /// window from no browser window: the browser's word does. Before this, a
    /// one-tab Safari window was looked out as no browser window, so it got no
    /// sidebar, and so no pairing and no word.
    let oneTabSafari = R(tabGroups: 1, tabs: 0)

    @Test func aWindowWithAnEmptyTabGroupWaitsForTheBrowsersWord() {
        var k = WindowKinds()
        k.listening = true
        k.saw([1: normal])
        k.saw([2: oneTabSafari])
        #expect(k.kind(of: 2) == .unknown)
        #expect(k.awaitsWord(2))
        // However often it is looked at, it is never looked out.
        for _ in 0..<(looks + 4) { k.saw([2: oneTabSafari]); _ = k.wait(for: 2) }
        #expect(k.kind(of: 2) == .unknown)
        #expect(k.wait(for: 2) == nil)
        // The extension calls it normal: a browser window.
        k.said([2: .normal])
        #expect(k.kind(of: 2) == .browser)
        // And that doesn't make tabs untrustworthy in this browser.
        #expect(k.readable)
    }

    @Test func anEmptyTabGroupWithNoWordInTimeIsABrowserWindowAndAPopupWordTakesItAway() {
        var k = WindowKinds()
        k.listening = true
        k.saw([1: normal, 2: oneTabSafari, 3: oneTabSafari])
        k.waited(2)
        #expect(k.kind(of: 2) == .browser)
        k.said([3: .other])
        #expect(k.kind(of: 3) == .notBrowser)
        // Without the extension there is no word to wait for.
        var quiet = WindowKinds()
        quiet.saw([1: normal, 2: oneTabSafari])
        #expect(quiet.kind(of: 2) == .browser)
        #expect(!quiet.awaitsWord(2))
    }

    @Test func aWindowWithNoTabGroupIsStillLookedOut() {
        var k = WindowKinds()
        k.listening = true
        k.saw([1: normal])
        for _ in 0..<looks { k.saw([2: popup]) }
        // Listening: looked out, it waits for the extension's word first.
        #expect(k.kind(of: 2) == .unknown)
        #expect(k.awaitsWord(2))
        k.waited(2)
        #expect(k.kind(of: 2) == .notBrowser)
        #expect(!k.awaitsWord(2))
    }

    /// A browser whose windows show no group of tabs, so none is taken away.
    @Test func aBrowserNeverSeenWithTabsKeepsEveryWindow() {
        var k = WindowKinds()
        for _ in 0..<20 { k.saw([1: untabbed, 2: untabbed]) }
        #expect(!k.readable)
        #expect(k.kind(of: 1) == .browser && k.kind(of: 2) == .browser)
        #expect(k.wait(for: 1) == nil)
        // One not looked at yet, too.
        #expect(k.kind(of: 3) == .browser)
        // A tab group with no tab in it shows nothing about the browser.
        k.saw([4: R(tabGroups: 1, tabs: 0)])
        #expect(!k.readable && k.kind(of: 4) == .browser)
    }

    /// A browser launched with only an app window, a normal one opened later:
    /// the app window was kept, and goes only after its own looks.
    @Test func aWindowKeptBeforeItsBrowserShowedTabsGetsItsLooksThenIsNotOne() {
        var k = WindowKinds()
        for _ in 0..<10 { k.saw([1: appWindow]) }
        #expect(k.kind(of: 1) == .browser)
        k.saw([2: normal])
        // Looks from before the browser was known don't count against it.
        #expect(k.kind(of: 1) == .unknown && k.wait(for: 1) == 0)
        for _ in 1...looks {
            #expect(k.kind(of: 1) == .unknown)
            k.saw([1: appWindow])
        }
        #expect(k.kind(of: 1) == .notBrowser)
    }

    @Test func anEventStartsAWindowsLooksOver() {
        var k = WindowKinds()
        k.saw([1: normal])
        for _ in 1...looks { k.saw([2: popup]) }
        #expect(k.kind(of: 2) == .notBrowser)
        k.startOver(2)
        #expect(k.kind(of: 2) == .unknown)
        k.saw([2: popup])
        #expect(k.wait(for: 2) == WindowKinds.waits[0])
        // A window that was only slow: its tabs are there at a later look.
        k.saw([2: normal])
        #expect(k.kind(of: 2) == .browser)
        // Starting over never takes back what was seen.
        k.startOver(2)
        #expect(k.kind(of: 2) == .browser)
    }

    /// Live, 2026-11-25, a popup and an app window open: every event that
    /// listed the windows again gave both their six looks afresh, twelve
    /// walks for a switch between two normal windows. A window that has been
    /// judged keeps that until an event names that very window.
    @Test func aWindowThatHasBeenJudgedIsNotLookedAtAgainForBeingListed() {
        var k = WindowKinds()
        #expect(k.needsLook(1))
        k.saw([1: normal])
        // Seen with tabs: never read again.
        #expect(!k.needsLook(1))
        // New, or with looks still to come.
        #expect(k.needsLook(2))
        k.saw([2: popup])
        #expect(k.needsLook(2))
        for _ in 2...looks { k.saw([2: popup]) }
        #expect(k.kind(of: 2) == .notBrowser && !k.needsLook(2))
        // It gets the focus: named, it gets its looks afresh.
        k.startOver(2)
        #expect(k.needsLook(2))
        // In a browser never seen with tabs a new window is read, to
        // learn whether the browser shows them after all.
        var d = WindowKinds()
        d.saw([1: untabbed])
        #expect(d.needsLook(1) && d.needsLook(2))
        #expect(!d.isNew(1) && d.isNew(2))
    }

    @Test func aWindowSeenToCloseIsForgottenThen() {
        var k = WindowKinds()
        k.saw([1: normal, 3: normal])
        for _ in 1...looks { k.saw([2: popup]) }
        #expect(!k.isNew(2))
        k.forget(2)
        #expect(k.isNew(2))
        #expect(k.kind(of: 2) == .unknown && k.needsLook(2))
        k.forget(1)
        #expect(!k.sawTabs(in: 1))
        // What the browser showed stays, and so do its other windows.
        #expect(k.readable && k.sawTabs(in: 3))
    }

    // MARK: - The browser's own word, through the extension

    @Test func aWindowTheExtensionCallsNormalIsABrowserWindowWhateverItShows() {
        var k = WindowKinds()
        k.saw([1: normal])
        for _ in 1...looks { k.saw([2: R(tabGroups: 0, tabs: 0)]) }
        #expect(k.kind(of: 2) == .notBrowser)
        k.said([2: .normal])
        #expect(k.kind(of: 2) == .browser)
        // And at once, before any look.
        k.said([3: .normal])
        #expect(k.kind(of: 3) == .browser)
    }

    /// A native tab view reads as a tab group with tabs too. Should a window
    /// of a browser whose real windows show no group of tabs ever show one (a
    /// settings window, a sheet), its real windows must not lose their
    /// sidebars for it.
    @Test func aBrowserWhereANormalWindowShowsNoTabsIsNotOneTabsCanTell() {
        var k = WindowKinds()
        k.saw([1: untabbed, 2: untabbed])
        k.said([1: .normal])
        k.saw([9: R(tabGroups: 1, tabs: 3)])
        // For now it looks like a browser that shows its tabs.
        #expect(k.readable)
        #expect(k.kind(of: 1) == .browser)
        #expect(k.kind(of: 2) == .unknown)
        // The window the extension calls normal gets its looks like any other.
        for look in 1...looks {
            #expect(k.wait(for: 1) != nil, "before look \(look)")
            #expect(k.kind(of: 1) == .browser)
            k.saw([1: untabbed, 2: untabbed])
        }
        // It showed none: tabs don't tell this browser's windows apart.
        #expect(!k.readable)
        #expect(k.kind(of: 1) == .browser && k.kind(of: 2) == .browser)
        #expect(k.wait(for: 1) == nil && k.wait(for: 2) == nil)
        // And the window with the tab view can't say otherwise again.
        k.saw([9: R(tabGroups: 1, tabs: 3)])
        #expect(!k.readable && k.kind(of: 2) == .browser)
    }

    @Test func theSameHoldsWhenTheWordComesAfterTheLooks() {
        var k = WindowKinds()
        k.saw([9: R(tabGroups: 1, tabs: 3)])
        for _ in 1...looks { k.saw([1: untabbed, 2: untabbed]) }
        #expect(k.kind(of: 1) == .notBrowser && k.kind(of: 2) == .notBrowser)
        k.said([1: .normal])
        #expect(!k.readable)
        #expect(k.kind(of: 1) == .browser && k.kind(of: 2) == .browser)
    }

    /// A browser whose windows show no group of tabs, with the extension: the
    /// palette is a popup to the browser, and that is all there is to tell it by.
    @Test func aWindowTheExtensionCallsAPopupIsNotABrowserWindow() {
        var k = WindowKinds()
        k.saw([1: untabbed, 2: untabbed])
        #expect(k.kind(of: 1) == .browser && k.kind(of: 2) == .browser)
        k.said([1: .normal, 2: .other])
        #expect(k.kind(of: 1) == .browser)
        #expect(k.kind(of: 2) == .notBrowser)
        // With no sidebar it is no longer paired: the word it was given stays.
        k.said([1: .normal])
        #expect(k.kind(of: 2) == .notBrowser)
        // A later word replaces an earlier one.
        k.said([2: .normal])
        #expect(k.kind(of: 2) == .browser)
        // Tabs seen in the window itself outweigh a pairing that says popup.
        var c = WindowKinds()
        c.saw([3: normal])
        c.said([3: .other])
        #expect(c.kind(of: 3) == .browser)
        // In a browser that shows its tabs, a popup's word only confirms.
        c.saw([4: popup])
        c.said([4: .other])
        #expect(c.kind(of: 4) == .notBrowser && c.wait(for: 4) == nil)
    }

    /// A word that a window is a popup came from one pairing, and a window
    /// without a sidebar is paired no more: an event that can change what the
    /// window shows (a resize, a return from the Dock) lets it be judged
    /// afresh, by a new word or by its looks, so one wrong pairing is not for
    /// good (review G1).
    @Test func anEventThatStartsAWindowOverForgetsAWordThatItIsAPopup() {
        var k = WindowKinds()
        k.listening = true
        k.saw([1: untabbed])
        k.said([1: .other])
        #expect(k.kind(of: 1) == .notBrowser)
        k.startOver(1)
        #expect(k.kind(of: 1) == .unknown && k.awaitsWord(1))
        k.said([1: .normal])
        #expect(k.kind(of: 1) == .browser)
        // A word that it is a browser window is kept: tabs or not, that is what it is.
        k.startOver(1)
        #expect(k.kind(of: 1) == .browser)
        // Where tabs tell, it gets its looks again.
        var c = WindowKinds()
        c.saw([3: normal])
        c.saw([4: popup])
        c.said([4: .other])
        #expect(c.kind(of: 4) == .notBrowser && c.wait(for: 4) == nil)
        c.startOver(4)
        #expect(c.kind(of: 4) == .unknown && c.wait(for: 4) == 0)
    }

    @Test func whereTabsCantTellANewWindowWaitsForTheExtensionsWordWhileItIsConnected() {
        var k = WindowKinds()
        k.listening = true
        k.saw([1: untabbed])
        #expect(k.kind(of: 1) == .unknown && k.awaitsWord(1))
        // Waiting for a word is not looking again.
        #expect(k.wait(for: 1) == nil)
        k.said([1: .other])
        #expect(k.kind(of: 1) == .notBrowser && !k.awaitsWord(1))
        // No word in time: a browser window, as before. A late word still counts.
        k.saw([2: untabbed])
        k.waited(2)
        #expect(k.kind(of: 2) == .browser && !k.awaitsWord(2))
        k.said([2: .other])
        #expect(k.kind(of: 2) == .notBrowser)
        // A browser started with only an app window, the extension connected:
        // the window never counts as a browser window.
        var a = WindowKinds()
        a.listening = true
        a.saw([1: appWindow])
        #expect(a.kind(of: 1) == .unknown)
        a.said([1: .other])
        #expect(a.kind(of: 1) == .notBrowser)
        // Without the extension nothing is waited for.
        var d = WindowKinds()
        d.saw([1: untabbed])
        #expect(d.kind(of: 1) == .browser && !d.awaitsWord(1))
        // Where tabs do tell, the word is waited for while the looks go on.
        var c = WindowKinds()
        c.listening = true
        c.saw([1: normal])
        c.saw([2: popup])
        #expect(c.awaitsWord(2) && c.kind(of: 2) == .unknown && c.wait(for: 2) == WindowKinds.waits[0])
        // Its wait over before its looks: still not known, and looked at.
        c.waited(2)
        #expect(!c.awaitsWord(2) && c.kind(of: 2) == .unknown && c.wait(for: 2) == WindowKinds.waits[0])
    }

    /// A window that closes, by whichever path, leaves nothing behind: not
    /// the word it was given, nor that its wait for one was over.
    @Test func aClosedWindowLeavesNeitherItsWordNorItsWaitBehind() {
        var k = WindowKinds()
        k.listening = true
        k.saw([1: untabbed, 2: untabbed, 3: untabbed])
        k.said([1: .other])
        k.waited(2)
        #expect(k.kind(of: 1) == .notBrowser && k.kind(of: 2) == .browser && k.awaitsWord(3))
        // Seen to close (Accessibility, or a look that finds it gone).
        k.forget(1)
        k.forget(2)
        #expect(k.isNew(1) && k.isNew(2))
        #expect(k.kind(of: 1) == .unknown && k.awaitsWord(1) && k.awaitsWord(2))
        // Forgetting twice changes nothing more.
        let once = k
        k.forget(1)
        #expect(k == once)
        // The window server's list without it (a palette judged and never followed).
        k.said([3: .other])
        k.keep([])
        #expect(k.isNew(3) && k.listening)
    }

    @Test func closedWindowsAreForgottenAndWhatTheBrowserShowedIsNot() {
        var k = WindowKinds()
        k.saw([1: normal])
        for _ in 1...looks { k.saw([2: popup]) }
        k.keep([2])
        #expect(k.readable)
        #expect(!k.sawTabs(in: 1))
        #expect(k.kind(of: 2) == .notBrowser)
        k.keep([])
        #expect(k.kind(of: 2) == .unknown)
    }

    /// Where tabs are kept: a tab group, a list (Dia), or an opaque provider
    /// group (Safari 27's tab bar). Nothing else of a window's chrome counts,
    /// a toolbar with an address field included (a popup has one).
    @Test func tabsAreKeptInATabGroupAListOrSafarisTabBar() {
        #expect(R.holdsTabs(role: "AXTabGroup"))
        #expect(R.holdsTabs(role: "AXList"))
        #expect(R.holdsTabs(role: "AXOpaqueProviderGroup"))
        for role in ["AXToolbar", "AXGroup", "AXScrollArea", "AXWebArea", "AXUnknown", "AXWindow"] {
            #expect(!R.holdsTabs(role: role))
        }
    }

    /// Nick, 2026-11-28: in Dia a sidebar attached to Traveler's palette, a
    /// popup window. Read as tab groups alone, no Dia window showed tabs, so
    /// a popup only the extension's word could tell, and none came. Read with
    /// lists, Dia's browser window shows its tabs, and a palette beside it
    /// gets none of its looks' worth and no sidebar, with or without the
    /// extension.
    @Test func inDiaAPaletteBesideABrowserWindowGetsNoSidebar() {
        for listening in [false, true] {
            var k = WindowKinds()
            k.listening = listening
            k.saw([1: dia, 2: popup])
            #expect(k.readable)
            #expect(k.kind(of: 1) == .browser && !k.awaitsWord(1))
            // With the extension it waits for a word that could call it
            // normal (a new Dia window reads the same), still without a
            // sidebar, from its first look.
            #expect(k.kind(of: 2) == .unknown && k.awaitsWord(2) == listening)
            for _ in 1..<looks { k.saw([2: popup]) }
            #expect(k.kind(of: 2) == (listening ? .unknown : .notBrowser))
            #expect(k.awaitsWord(2) == listening)
            // No word ever came for the palette: it stays one.
            k.waited(2)
            #expect(k.kind(of: 2) == .notBrowser)
        }
    }

    /// Dia 1.60.1 (MAC-MINI-16, 2026-12-11): a new window with one tab shows
    /// it to Accessibility as AXUnknown rows, no tab, until it has had a
    /// second. It was looked out and never got a sidebar, and the word that
    /// would have saved it never came: only a window waiting for its word is
    /// paired. With the extension connected it now waits for that word from
    /// its first look, not only once its looks are over (3.5 s, live).
    @Test func aNewDiaWindowWhoseTabDoesNotShowWaitsForTheWordFromItsFirstLook() {
        var k = WindowKinds()
        k.listening = true
        k.saw([1: dia])
        k.saw([2: untabbed])
        #expect(k.kind(of: 2) == .unknown && k.awaitsWord(2))
        // Its word comes before its looks are over: a browser window at once.
        var early = k
        early.said([2: .normal])
        #expect(early.kind(of: 2) == .browser)
        for _ in 2...looks { k.saw([2: untabbed]) }
        #expect(k.kind(of: 2) == .unknown && k.awaitsWord(2))
        #expect(k.wait(for: 2) == nil)
        // Dia calls it normal: a browser window, and tabs no longer decide.
        k.said([2: .normal])
        #expect(k.kind(of: 2) == .browser && !k.readable)
        // A popup looked out the same way and called one is not.
        var p = WindowKinds()
        p.listening = true
        p.saw([1: dia])
        for _ in 1...looks { p.saw([3: popup]) }
        #expect(p.awaitsWord(3))
        p.said([3: .other])
        #expect(p.kind(of: 3) == .notBrowser)
        // No word in time: not one, as before.
        var n = WindowKinds()
        n.listening = true
        n.saw([1: dia])
        for _ in 1...looks { n.saw([4: popup]) }
        n.waited(4)
        #expect(n.kind(of: 4) == .notBrowser && !n.awaitsWord(4))
        // Without the extension nothing is waited for.
        var d = WindowKinds()
        d.saw([1: dia])
        for _ in 1...looks { d.saw([5: untabbed]) }
        #expect(d.kind(of: 5) == .notBrowser && !d.awaitsWord(5))
    }
}
