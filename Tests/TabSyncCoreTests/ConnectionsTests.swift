import Foundation
import Testing
@testable import TabSyncCore

struct ConnectionsTests {
    @Test func aBrowserThatIsntOpenSaysNothing() {
        let c = ExtensionConnections(running: false, sessions: [], folderVersion: "0.3.4")
        #expect(c.state == .notRunning)
        #expect(c.line(browser: "Google Chrome", helperSetUp: true) == nil)
    }

    @Test func openWithNoExtensionSaysWhatToCheck() {
        let c = ExtensionConnections(running: true, sessions: [], folderVersion: "0.3.4")
        #expect(c.state == .none)
        #expect(c.line(browser: "Google Chrome", helperSetUp: true)?.contains("Developer mode") == true)
        // Without the helper file nothing could connect; the row's own badge says Not set up.
        #expect(c.line(browser: "Google Chrome", helperSetUp: false) == nil)
    }

    @Test func connectedProfilesAreNamedInOrderWithTheirVersion() {
        let c = ExtensionConnections(running: true, sessions: [("Work", "0.3.4"), ("Claude", "0.3.4"), (nil, "0.3.4")], folderVersion: "0.3.4")
        #expect(c.state == .connected)
        #expect(c.line(browser: "Google Chrome", helperSetUp: true) == "Connected: Claude (0.3.4), Work (0.3.4), Unnamed profile (0.3.4).")
    }

    @Test func anOlderCopySaysToReloadIt() {
        let c = ExtensionConnections(running: true, sessions: [("Work", "0.3.4"), ("Personal", "0.2.0")], folderVersion: "0.3.4")
        #expect(c.state == .outdated)
        #expect(c.profiles.map(\.needsReload) == [false, true] || c.profiles.map(\.needsReload) == [true, false])
        let line = c.line(browser: "Google Chrome", helperSetUp: true) ?? ""
        #expect(line.hasPrefix("Connected: Personal (0.2.0), Work (0.3.4)."))
        #expect(line.hasSuffix("Reload the Tabs extension in chrome://extensions for Personal (0.2.0), which runs an older copy than betterlink's, or load the folder Show in Finder opens."))
    }

    /// The browser updates a store copy on its own, some time after
    /// betterlink's update: nothing for the person to do, so nothing is said.
    @Test func anOlderStoreCopyIsLeftToTheBrowser() {
        let c = ExtensionConnections(running: true, sessions: [("Work", "0.9.1"), ("Personal", "0.9.1")], folderVersion: "0.9.2",
                                     fromStore: [true, false])
        #expect(c.profiles.map(\.name) == ["Personal", "Work"])
        #expect(c.profiles.map(\.needsReload) == [true, false])
        let store = ExtensionConnections(running: true, sessions: [("Work", "0.9.1")], folderVersion: "0.9.2", fromStore: [true])
        #expect(store.state == .connected)
        #expect(store.line(browser: "Google Chrome", helperSetUp: true) == "Connected: Work (0.9.1).")
        #expect(store.moveToStoreLine == nil)
    }

    /// Until the profile is found, an older copy may be the store's, which
    /// reloading doesn't update. Firefox's origin is never known.
    @Test func anOlderCopyOfUnknownOriginIsNotOutdatedWhereTheStoreServes() {
        func c(_ storeServes: Bool, _ store: Bool?) -> ExtensionConnections.State {
            ExtensionConnections(running: true, sessions: [("Work", "0.9.1")], folderVersion: "0.9.2", fromStore: [store], storeServes: storeServes).state
        }
        #expect(c(true, nil) == .connected)
        #expect(c(true, true) == .connected)
        #expect(c(true, false) == .outdated)
        #expect(c(false, nil) == .outdated)
    }

    @Test func aCopyFromTheFolderIsToldHowToSwitch() {
        func c(_ s: [(name: String?, version: String?)], _ store: [Bool?]) -> ExtensionConnections {
            ExtensionConnections(running: true, sessions: s, folderVersion: "0.9.1", fromStore: store)
        }
        let one = c([("Work", "0.9.1"), ("Home", "0.9.1")], [false, true])
        #expect(one.state == .connected, "it still works")
        #expect(one.loadedFromFolder == ["Work"])
        #expect(one.moveToStoreLine?.hasPrefix("Work runs a copy loaded from a folder, which still works. ") == true)
        #expect(c([("C", "0.9.1"), ("A", "0.9.1"), ("B", "0.9.1")], [false, false, false]).moveToStoreLine?
            .hasPrefix("A, B and C run copies loaded from a folder") == true)
        // Not known yet (its profile isn't found), or Firefox: nothing to switch.
        #expect(c([("Work", "0.9.1")], [nil]).moveToStoreLine == nil)
        #expect(c([("Work", "0.9.1")], []).moveToStoreLine == nil)
    }

    /// MAC-MINI-24, 2026-12-17: Dia's "Uniswap" copy said hello and never
    /// sent its tabs, and `tabs helpers` called it connected like the rest.
    @Test func aCopyThatSentNoTabsSaysWhatItWaitsFor() {
        let stall = BrowserCall(step: "windows.getAll", since: 1_765_900_000_000)
        let c = ExtensionConnections(running: true, sessions: [("Uniswap", "0.7.0"), ("Primary", "0.7.0"), ("UTILITY", "0.7.0"), ("Work", "0.7.0")],
                                     folderVersion: "0.7.0", waiting: [.browser(stall), nil, .noAnswer, .tabs])
        #expect(c.profiles.map(\.name) == ["Primary", "Uniswap", "UTILITY", "Work"])
        #expect(c.profiles.map(\.waiting) == [nil, .browser(stall), .noAnswer, .tabs], "each keeps its own, sorted with it")
        let line = c.line(browser: "Dia", helperSetUp: true) ?? ""
        #expect(line.hasPrefix("Connected: Primary (0.7.0), Uniswap (0.7.0), UTILITY (0.7.0), Work (0.7.0). "
                               + "Uniswap (0.7.0) hasn't sent its tabs: Dia hasn't answered the extension's windows.getAll since "))
        #expect(line.hasSuffix(" UTILITY (0.7.0) hasn't sent its tabs and doesn't answer: Dia may have stopped the extension in that profile."
                               + " Work (0.7.0) hasn't sent its tabs yet."))
    }

    /// The extension's words, as they come over the wire.
    @Test func stalledAndPingAnswersAreRead() throws {
        let d = JSONDecoder()
        let stalled = try d.decode(Inbound.self, from: Data(#"{"type":"stalled","step":"windows.getAll","since":1000,"t":6000}"#.utf8))
        #expect(stalled.step == "windows.getAll" && stalled.since == 1000 && stalled.answered == nil)
        let ack = try d.decode(Inbound.self, from: Data(#"{"type":"ack","id":"p","ok":true,"t":6000,"waitingOn":[{"step":"tabGroups.query","since":5}]}"#.utf8))
        #expect(ack.waitingOn == [BrowserCall(step: "tabGroups.query", since: 5)])
        #expect(Command.ping().op == "ping")
    }

    @Test func aNewerCopyOrNoFolderIsNotOutdated() {
        #expect(ExtensionConnections(running: true, sessions: [("Work", "0.4.0")], folderVersion: "0.3.4").state == .connected)
        #expect(ExtensionConnections(running: true, sessions: [("Work", "0.2.0")], folderVersion: nil).state == .connected)
        #expect(ExtensionConnections(running: true, sessions: [("Work", nil)], folderVersion: "0.3.4").state == .connected)
    }

    @Test func aCheckWaitsAMinuteAfterConnectingAndBetweenChecks() {
        var p = RefreshPacer()
        func inFront(_ id: String, _ t: TimeInterval) -> Bool { p.browserInFront(id, now: t) }
        p.connected("a", now: 0)
        #expect(inFront("a", 10) == false, "its first snapshot is fresh")
        #expect(inFront("a", 61) == true)
        #expect(inFront("a", 90) == false)
        #expect(inFront("a", 122) == true)
        // A connection seen again doesn't restart its minute.
        p.connected("a", now: 200)
        #expect(inFront("a", 200) == true)
        // One never told of is checked the first time.
        #expect(inFront("b", 0) == true)
        p.keep(["b"])
        p.connected("a", now: 300)
        #expect(inFront("a", 301) == false, "forgotten, so connecting again counts as fresh")
    }

    @Test func aRefreshIsASnapshotWithoutIcons() throws {
        let j = try JSONSerialization.jsonObject(with: JSONEncoder().encode(Command.refresh())) as! [String: Any]
        #expect(j["op"] as? String == "snapshot")
        #expect(j["icons"] as? Bool == false)
        let plain = try JSONSerialization.jsonObject(with: JSONEncoder().encode(Command.snapshot())) as! [String: Any]
        #expect(plain["icons"] == nil)
    }

    @Test func aSnapshotKeepsATabsIconWhileItsAddressIsTheSame() {
        func decode(_ s: String) -> Inbound { try! JSONDecoder().decode(Inbound.self, from: Data(s.utf8)) }
        func snap(_ seq: Int, _ urlB: String) -> Inbound {
            decode(#"{"type":"snapshot","seq":\#(seq),"t":1,"windows":[{"id":1,"focused":true,"tabs":[{"id":10,"windowId":1,"index":0,"title":"A","url":"https://a/","favIconUrl":"https://a/i.png","active":true,"pinned":false,"audible":false,"status":"complete"},{"id":11,"windowId":1,"index":1,"title":"B","url":"\#(urlB)","favIconUrl":"https://b/i.png","active":false,"pinned":false,"audible":false,"status":"complete"}]}]}"#)
        }
        var s = TabStore()
        s.apply(snap(1, "https://b/"))
        s.apply(decode(#"{"type":"event","kind":"tabFavicon","seq":2,"tabId":10,"favicon":"data:image/png;base64,AA=="}"#))
        s.apply(decode(#"{"type":"event","kind":"tabFavicon","seq":3,"tabId":11,"favicon":"data:image/png;base64,BB=="}"#))
        s.apply(snap(4, "https://b/other"))
        #expect(s.tabs[10]?.favIconUrl == "data:image/png;base64,AA==")
        #expect(s.tabs[11]?.favIconUrl == "https://b/i.png", "another page: its old icon is not its icon")
    }

    /// A replacement played after a snapshot that already shows the new tab
    /// (the extension couldn't read it, so the event carries none) keeps it.
    @Test func aReplacementWithoutItsTabKeepsTheOneTheSnapshotShows() {
        func decode(_ s: String) -> Inbound { try! JSONDecoder().decode(Inbound.self, from: Data(s.utf8)) }
        var s = TabStore()
        s.apply(decode(#"{"type":"snapshot","seq":1,"t":1,"windows":[{"id":1,"focused":true,"tabs":[{"id":20,"windowId":1,"index":0,"title":"T20","url":"https://t/20","favIconUrl":"","active":true,"pinned":false,"audible":false,"status":"complete"}]}]}"#))
        s.apply(decode(#"{"type":"event","kind":"tabReplaced","seq":2,"tabId":20,"removedTabId":19}"#))
        #expect(s.tabs[20]?.title == "T20")
        #expect(s.tabs[20]?.windowId == 1)
        #expect(s.windows[1]?.tabIds == [20])
    }

    /// Seen live: two copies loaded under another id, so neither name is found.
    @Test func unnamedProfilesAreToldApart() {
        let c = ExtensionConnections(running: true, sessions: [(nil, "0.2.0"), (nil, "0.3.4")], folderVersion: "0.3.4")
        #expect(c.line(browser: "Google Chrome", helperSetUp: true)
            == "Connected: Unnamed profile 1 (0.2.0), Unnamed profile 2 (0.3.4). Reload the Tabs extension in chrome://extensions for Unnamed profile 1 (0.2.0), which runs an older copy than betterlink's, or load the folder Show in Finder opens.")
    }

    /// Firefox and Zen install the add-on from a file: no chrome://extensions.
    @Test func firefoxIsToldToInstallTheAddOn() {
        let none = ExtensionConnections(running: true, sessions: [], folderVersion: "0.4.0")
        #expect(none.line(browser: "Zen", helperSetUp: true, addOn: true)
            == "No Tabs add-on is connected in Zen. Install it in each profile from the setup guide.")
        let old = ExtensionConnections(running: true, sessions: [("Work", "0.3.0")], folderVersion: "0.4.0")
        #expect(old.line(browser: "Firefox", helperSetUp: true, addOn: true)
            == "Connected: Work (0.3.0). Install the add-on again from the setup guide for Work (0.3.0), which runs an older copy than betterlink's.")
    }
}
