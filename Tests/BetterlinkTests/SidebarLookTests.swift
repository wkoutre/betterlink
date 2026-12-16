import BetterlinkCore
import Foundation
import TabSyncCore
import Testing
@testable import Betterlink

@MainActor @Suite struct SidebarLookTests {
    private func session(_ windows: [SnapshotWindow], snapshot: Bool = true) -> BrowserSession {
        var s = BrowserSession(socketPath: "/a")
        s.browserPid = 7
        s.instance = "work"
        guard snapshot else { return s }
        var m = Inbound(type: "snapshot")
        m.seq = 1
        m.windows = windows
        s.store.apply(m)
        return s
    }
    private func window(_ id: Int, _ title: String, focused: Bool = false, left: Double = 0) -> SnapshotWindow {
        SnapshotWindow(id: id, focused: focused, tabs: [Tab(id: id * 10, windowId: id, title: title, active: true)],
                       left: left, top: 31, width: 748, height: 1259)
    }
    private func look(_ found: WindowPairing.Found, _ s: BrowserSession?, profiles: [String: SidebarLook.Profile] = [:],
                      ledger: HoldLedger = HoldLedger()) -> SidebarLook {
        .make(found, pid: 7, app: "Google Chrome", sessions: s.map { [$0] } ?? [], profiles: profiles, ledger: ledger)
    }
    private let first = WindowPairing.Found.window(.init(session: "/a", windowId: 1))

    /// With several sidebars on screen, a tab changing in one window must not
    /// redraw the others.
    @Test func anotherWindowsTabsLeaveThisWindowsLookAsItWas() {
        let before = look(first, session([window(1, "Inbox"), window(2, "Docs")]))
        #expect(before.match?.window?.tabs.map(\.title) == ["Inbox"])
        var busy = session([window(1, "Inbox"), window(2, "Docs (1)")])
        busy.lastEventLatencyMs = 3
        #expect(look(first, busy) == before)
        // Nor does this window moving or taking the focus: neither is shown.
        #expect(look(first, session([window(1, "Inbox", focused: true, left: 300), window(2, "Docs")])) == before)
        #expect(look(first, session([window(1, "Inbox (1)"), window(2, "Docs")])) != before)
    }

    @Test func itsProfileAndHeldTabsAreInTheLook() {
        let s = session([window(1, "Inbox")])
        let plain = look(first, s)
        let work = SidebarLook.Profile(ref: ProfileRef(browser: "com.google.Chrome", directory: "Profile 1"), name: "Work", color: 0x112233)
        let known = look(first, s, profiles: ["work": work])
        #expect(known.match?.profile == work)
        #expect(known != plain)
        var ledger = HoldLedger()
        ledger.hold(10, for: UUID(), in: "work")
        #expect(look(first, s, ledger: ledger) != plain)
    }

    /// A Favorite clicked in a second window of the same profile opens a new
    /// tab in that window; the tab already open in the first window is left
    /// alone, even when the link holds it (Nick, 2026-12-07).
    @Test func aSavedLinkOpensInTheClickedWindowNotAnotherOne() {
        let meet = SavedLink(title: "Meet", url: "https://meet.google.com/")
        let p = SidebarProfile(name: "Work", favorites: [meet])
        let one = SnapshotWindow(id: 1, focused: false, tabs: [Tab(id: 10, windowId: 1, title: "Meet", url: "https://meet.google.com/", active: true)],
                                 left: 0, top: 31, width: 748, height: 1259)
        let two = SnapshotWindow(id: 2, focused: true, tabs: [Tab(id: 20, windowId: 2, title: "Docs", url: "https://docs.example/", active: true)],
                                 left: 800, top: 31, width: 748, height: 1259)
        let s = session([one, two])
        let second = WindowPairing.Found.window(.init(session: "/a", windowId: 2))

        // At its address only, and held by the link: either way, a new tab here.
        #expect(look(second, s).match?.resolving(p).open(meet) == .openHere(windowId: 2))
        var ledger = HoldLedger()
        ledger.hold(10, for: meet.id, in: "work")
        #expect(look(second, s, ledger: ledger).match?.resolving(p).open(meet) == .openHere(windowId: 2))

        // From the first window's sidebar, its own tab.
        let here = look(first, s, ledger: ledger).match?.resolving(p)
        #expect(here?.open(meet) == here?.tab(for: meet).map { .switchTo($0) })
        #expect(here?.tab(for: meet)?.id == 10)
    }

    @Test func aWindowWithNoTabsToShowSaysWhy() {
        #expect(look(.notConnected, nil) == .notConnected)
        #expect(look(.unseen, session([window(1, "Inbox")])) == .unseen)
        #expect(look(.unseen, session([], snapshot: false)) == .connecting)
        // Which window it is is being settled: nothing is said for that moment.
        #expect(look(.waiting, session([window(1, "Inbox")])) == .connecting)
        // The browser window closed between the pairing and now.
        #expect(look(.window(.init(session: "/gone", windowId: 1)), session([window(1, "Inbox")])) == .unseen)
    }

    /// Dia shows every profile in its one window. One without the Tabs
    /// extension said only "Sidebar" with the cog greyed, waiting for good
    /// whenever another profile's copy had sent no tabs yet (Nick, 2026-12-12).
    /// It now says the extension isn't installed there, and only when the
    /// title and every connected copy's profile make that certain.
    @Test func aDiaProfileWithoutTheExtensionSaysSo() {
        func dia(_ instance: String, snapshot: Bool = true) -> BrowserSession {
            var s = session([window(1, "Inbox")], snapshot: snapshot)
            s.socketPath = "/\(instance)"
            s.browser = "Dia"
            s.instance = instance
            return s
        }
        func profile(_ name: String) -> SidebarLook.Profile {
            SidebarLook.Profile(ref: ProfileRef(browser: "company.thebrowser.dia", directory: name), name: name)
        }
        let names = ["primary": profile("Primary"), "uniswap": profile("Uniswap")]
        func look(_ title: String, _ sessions: [BrowserSession], _ profiles: [String: SidebarLook.Profile] = names) -> SidebarLook {
            .make(.unseen, pid: 7, app: "Dia", title: title, sessions: sessions, profiles: profiles, ledger: HoldLedger())
        }
        #expect(look("Work: Figma: The coll…", [dia("primary")]) == .missingExtension(profile: "Work"))
        // Uniswap's copy is connected but has sent no tabs (frozen on Nick's
        // Mac mini): Work's window is still Work's, not waiting on it.
        #expect(look("Work: Figma", [dia("primary"), dia("uniswap", snapshot: false)]) == .missingExtension(profile: "Work"))
        // Uniswap's own window waits on its copy.
        #expect(look("Uniswap: Figma", [dia("primary"), dia("uniswap", snapshot: false)]) == .connecting)
        // A copy whose profile isn't read yet could be Work's.
        #expect(look("Work: Figma", [dia("primary"), dia("other", snapshot: false)]) == .connecting)
        #expect(look("Work: Figma", [dia("primary"), dia("other")]) == .unseen)
        // No title yet: nothing to go by.
        #expect(look("", [dia("primary")]) == .unseen)
    }

    /// MAC-MINI-16, 2026-12-16: Dia's "Closet AI" Space runs on a profile
    /// with no copy of the extension, and its sidebar listed Primary's tabs.
    /// Unpaired now (`WindowPairing.showsNobodysSpace`), it says the
    /// extension isn't installed in that Space's profile.
    @Test func aDiaSpaceNoCopyHoldsSaysSo() {
        var primary = session([window(1, "Sign up")])
        primary.socketPath = "/primary"
        primary.browser = "Dia"
        primary.instance = "primary"
        let profiles = ["primary": SidebarLook.Profile(ref: ProfileRef(browser: "company.thebrowser.dia", directory: "Profile 12"), name: "Primary")]
        let names: [String: Set<String>] = ["company.thebrowser.dia": ["Primary", "UTILITY"]]
        func look(_ title: String, nobodys: Bool, _ sessions: [BrowserSession]) -> SidebarLook {
            .make(.unseen, pid: 7, app: "Dia", title: title, sessions: sessions, profiles: profiles, browserProfiles: names,
                  ledger: HoldLedger(), showsNobodysSpace: { _ in nobodys })
        }
        #expect(look("Closet AI: 1Password", nobodys: true, [primary]) == .spaceWithoutExtension(space: "Closet AI"))
        // Not learned to be nobody's: no claim.
        #expect(look("Closet AI: 1Password", nobodys: false, [primary]) == .unseen)
        // A profile's name is a profile, told as before.
        #expect(look("UTILITY: Docs", nobodys: true, [primary]) == .missingExtension(profile: "UTILITY"))
    }
}
