import Foundation
import Testing
@testable import BetterlinkCore

struct RoutedTabTests {
    typealias W = RoutedTab.Window
    typealias T = RoutedTab.Tab
    let mail = SavedLink(title: "Mail", url: "https://mail.example/")

    func pick(_ link: String, _ windows: [W], saved: [SavedLink] = [], holds: LinkHolds = LinkHolds()) -> Int? {
        RoutedTab.find(link: link, windows: windows, savedLinks: saved, holds: holds)?.tab
    }

    @Test func noTabAtThePageOpensAsUsual() {
        #expect(pick("https://a.example/x", [W(id: 1, focused: true, tabs: [T(id: 10, url: "https://a.example/y")])]) == nil)
        #expect(pick("https://a.example/x", []) == nil)
    }

    /// The same page by the sidebar's comparison: fragment, trailing slash and
    /// the case of the host don't matter; the query does.
    @Test func aTabAtTheSamePageIsFound() {
        let w = [W(id: 1, focused: true, tabs: [T(id: 10, url: "https://A.example/x/#top"), T(id: 11, url: "https://a.example/x?q=1")])]
        #expect(pick("https://a.example/x", w) == 10)
        #expect(pick("https://a.example/x?q=1", w) == 11)
        #expect(pick("https://a.example/x?q=2", w) == nil)
    }

    @Test func theTabInFrontWinsThenTheFocusedWindowThenWindowOrder() {
        let back = W(id: 1, focused: false, tabs: [T(id: 10, url: "https://a.example/")])
        let front = W(id: 2, focused: true, tabs: [T(id: 20, url: "https://b.example/", active: true), T(id: 21, url: "https://a.example/")])
        #expect(pick("https://a.example/", [back, front]) == 21)
        let shown = W(id: 3, focused: false, tabs: [T(id: 30, url: "https://a.example/", active: true)])
        #expect(pick("https://a.example/", [back, front, shown]) == 30)
        #expect(pick("https://a.example/", [back, W(id: 4, focused: false, tabs: [T(id: 40, url: "https://a.example/")])]) == 10)
    }

    @Test func privateWindowsAndPopupsAreNeverUsed() {
        let priv = W(id: 1, focused: true, isPrivate: true, tabs: [T(id: 10, url: "https://a.example/", active: true)])
        let popup = W(id: 2, focused: false, isNormal: false, tabs: [T(id: 20, url: "https://a.example/", active: true)])
        #expect(pick("https://a.example/", [priv, popup]) == nil)
        var holds = LinkHolds()
        holds.hold(10, for: mail.id)
        #expect(pick("https://mail.example/", [priv], saved: [mail], holds: holds) == nil)
    }

    /// A saved page that moved on by itself is still found through the tab
    /// its saved link holds, as a click on the saved link would.
    @Test func aSavedLinksHeldTabStandsForItsPage() {
        var holds = LinkHolds()
        holds.hold(10, for: mail.id)
        let w = [W(id: 1, focused: true, tabs: [T(id: 10, url: "https://mail.example/u/0/inbox")])]
        #expect(pick("https://mail.example", w, saved: [mail], holds: holds) == 10)
        // Another page of the site is not the saved link's page.
        #expect(pick("https://mail.example/settings", w, saved: [mail], holds: holds) == nil)
        // A tab really at the page comes before the held one.
        let both = [W(id: 1, focused: true, tabs: [T(id: 10, url: "https://mail.example/u/0/inbox"), T(id: 11, url: "https://mail.example/")])]
        #expect(pick("https://mail.example/", both, saved: [mail], holds: holds) == 11)
    }

    /// Holds are kept per browser profile, but a held tab that is not in the
    /// windows given (closed, or reported late) is never switched to.
    @Test func aHeldTabThatIsGoneIsSkipped() {
        var holds = LinkHolds()
        holds.hold(99, for: mail.id)
        #expect(pick("https://mail.example/", [W(id: 1, focused: true, tabs: [])], saved: [mail], holds: holds) == nil)
    }

    @Test func offUnlessTurnedOn() {
        let d = UserDefaults(suiteName: "RoutedTabTests-\(UUID().uuidString)")!
        #expect(!RoutedTab.isOn(in: d))
        d.set(true, forKey: RoutedTab.defaultsKey)
        #expect(RoutedTab.isOn(in: d))
    }
}
