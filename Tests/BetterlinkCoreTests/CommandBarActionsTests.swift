import Foundation
import Testing
import TabSyncCore
@testable import BetterlinkCore

/// What the Command Bar's actions send to the browser, and the pages of
/// choices some open, against a fake browser that records every command.
struct CommandBarActionsTests {
    typealias A = CommandBarActions

    /// Records what is sent and answers from `answers` by action (or ok).
    final class Fake: @unchecked Sendable {
        var sent: [Command] = []
        var copied: [String] = []
        var answers: [String: A.Ack] = [:]
        var driver: A.Driver {
            A.Driver(send: { [self] c in sent.append(c); return answers[c.action ?? c.op] ?? A.Ack(ok: true) },
                     copy: { [self] t in copied.append(t) })
        }
    }

    static func place(tabs: [Tab], front: Int, groups: [TabGroup] = [], otherWindow: [Tab] = []) -> A.Place {
        var s = BrowserSession(socketPath: "/tmp/x.sock")
        var m = Inbound(type: "snapshot")
        m.windows = [SnapshotWindow(id: 1, focused: true, incognito: false, tabs: tabs)]
        if !otherWindow.isEmpty { m.windows!.append(SnapshotWindow(id: 2, focused: false, incognito: false, tabs: otherWindow)) }
        m.groups = groups
        _ = s.store.apply(m)
        return A.Place(session: s, windowId: 1, tab: tabs.first { $0.id == front })
    }

    let tabs = [Tab(id: 1, windowId: 1, index: 0, url: "https://a.test/", pinned: true),
                Tab(id: 2, windowId: 1, index: 1, title: "B", url: "https://b.test/x", active: true),
                Tab(id: 3, windowId: 1, index: 2, url: "https://www.b.test/y"),
                Tab(id: 4, windowId: 1, index: 3, url: "https://a.test/", groupId: 9)]

    /// What opens a page and what acts: every action marked `opens` opens one,
    /// and a choice on a page (`do:`, a group) acts.
    @Test func whatOpensAPage() {
        for id in ["tabs.closeOthers", "data.clear", "data.clear/history", "data.clear/history/3600", "ext:abc", "privacy:network/x/1/this", "site:camera/ask/0/allow,block", "group.add"] {
            #expect(CommandBarActions.opensPage(id), "\(id)")
        }
        for id in ["do:data.clear/history/3600", "tab.pin", "group.to/3", "group.new", "cancel", "ext.options/abc", "do:privacy.flip/network/x"] {
            #expect(!CommandBarActions.opensPage(id), "\(id)")
        }
        var full = CommandBar.Context()
        full.hasTab = true; full.hasWindow = true; full.grouped = true
        full.ops = Set(Command.Op.allCases.map(\.rawValue))
        full.acts = ["pin", "hardReload", "back", "forward", "zoom", "discardBackground", "bookmark", "readLater", "restoreClosed",
                     "newWindow", "windowState", "closeWindow", "downloads", "deleteData", "extensions", "privacy", "site"]
        let opening = CommandBar.actions(full).filter(\.opens).map(\.id)
        #expect(!opening.isEmpty)
        for id in opening { #expect(CommandBarActions.opensPage(id), "\(id)") }
    }

    /// Twelve copies of one page leave exactly one: the one in front, not
    /// the first as well (MAC-MINI-16, 2026-12-16: "Close 10" for 12 copies).
    @Test func duplicatesLeaveOneTabPerAddress() {
        let copies = (0..<12).map { i in Tab(id: 10 + i, windowId: 1, index: i, url: "https://dup.test/", active: i == 4) }
        let closing = CommandBarActions.duplicates(in: [copies])
        #expect(closing.count == 11 && !closing.contains(14))
        // Without one in front, a pinned copy stays, and pinned copies never close.
        let pinned = [Tab(id: 1, windowId: 1, index: 0, url: "https://p.test/"),
                      Tab(id: 2, windowId: 1, index: 1, url: "https://p.test/", pinned: true),
                      Tab(id: 3, windowId: 2, index: 0, url: "https://p.test/", pinned: true)]
        #expect(CommandBarActions.duplicates(in: [Array(pinned[0...1]), [pinned[2]]]) == [1])
        #expect(CommandBarActions.duplicates(in: [[Tab(id: 9, windowId: 1, index: 0, url: "https://one.test/")]]).isEmpty)
    }

    @Test func pagesNameTheActTheyNeed() {
        #expect(CommandBarActions.requiredAct("data.clear") == "deleteData")
        #expect(CommandBarActions.requiredAct("do:data.clear/cache/3600") == "deleteData")
        #expect(CommandBarActions.requiredAct("ext:abc") == "extensions")
        #expect(CommandBarActions.requiredAct("do:ext.set/abc/0") == "setExtension")
        #expect(CommandBarActions.requiredAct("do:privacy.flip/network/x") == "flipPrivacy")
        #expect(CommandBarActions.requiredAct("site.permissions") == "site")
        #expect(CommandBarActions.requiredAct("do:site.reset/camera") == "resetSite")
        #expect(CommandBarActions.requiredAct("dl.clear") == "downloads")
        #expect(CommandBarActions.requiredAct("do:win.close") == "closeWindow")
        #expect(CommandBarActions.requiredAct("tabs.closeDuplicates") == nil)
        #expect(CommandBarActions.requiredAct("tab.pin") == nil)
    }

    /// The browser in front decides where the bar acts; with no focused
    /// window, its only normal window does, and two leave no window.
    @Test func whereTheBarActsWithoutASidebar() {
        func session(_ path: String, pid: Int, windows: [(Int, Bool)]) -> BrowserSession {
            var s = BrowserSession(socketPath: path)
            s.browserPid = pid
            var m = Inbound(type: "snapshot")
            m.windows = windows.map { id, focused in
                SnapshotWindow(id: id, focused: focused, tabs: [Tab(id: id * 10, windowId: id, url: "https://\(id).test/", active: true)]) }
            _ = s.store.apply(m)
            return s
        }
        let chrome = session("/chrome", pid: 1, windows: [(1, true)])
        let dia = session("/dia", pid: 2, windows: [(5, false)])
        // Dia in front, none of its windows focused: its only window, not Chrome's focused one.
        let p = CommandBarActions.front([chrome, dia], frontPid: 2)
        #expect(p?.session.socketPath == "/dia" && p?.windowId == 5 && p?.tab?.id == 50)
        // Two Dia windows, neither focused: no guess.
        let two = session("/dia", pid: 2, windows: [(5, false), (6, false)])
        let q = CommandBarActions.front([chrome, two], frontPid: 2)
        #expect(q?.session.socketPath == "/dia" && q?.windowId == nil && q?.tab == nil)
        // Another app in front: a focused window anywhere.
        #expect(CommandBarActions.front([dia, chrome], frontPid: 99)?.windowId == 1)
        #expect(CommandBarActions.front([], frontPid: 2) == nil)
    }

    @Test func tabActionsSendTheTab() async {
        let f = Fake(), p = Self.place(tabs: tabs, front: 2)
        #expect(await A.run("tab.pin", at: p, f.driver) == .close)
        #expect(await A.run("tab.hardReload", at: p, f.driver) == .close)
        #expect(await A.run("tab.back", at: p, f.driver) == .close)
        #expect(await A.run("tab.mute", at: p, f.driver) == .close)
        #expect(f.sent.map { $0.action ?? $0.op } == ["pin", "hardReload", "back", "mute"])
        #expect(f.sent[0].args == ["tabId": 2, "pinned": true])
        #expect(f.sent[3].tabId == 2 && f.sent[3].muted == true)
    }

    @Test func copiesLinks() async {
        let f = Fake(), p = Self.place(tabs: tabs, front: 2)
        #expect(await A.run("tab.copyMarkdown", at: p, f.driver) == .keep("Copied Markdown link"))
        #expect(f.copied == ["[B](https://b.test/x)"])
        #expect(f.sent.isEmpty)
    }

    @Test func zoomSaysTheNewSize() async {
        let f = Fake(), p = Self.place(tabs: tabs, front: 2)
        f.answers["zoom"] = A.Ack(ok: true, result: ["percent": 110])
        #expect(await A.run("tab.zoomIn", at: p, f.driver) == .keep("Zoom 110%"))
        #expect(f.sent[0].args == ["tabId": 2, "by": 0.1])
    }

    @Test func aBrowserErrorIsShownNotSwallowed() async {
        let f = Fake(), p = Self.place(tabs: tabs, front: 2)
        f.answers["bookmark"] = A.Ack(ok: false, error: "Can't bookmark this page")
        #expect(await A.run("tab.bookmark", at: p, f.driver) == .failed("Can't bookmark this page"))
    }

    @Test func withNoTabTabActionsRefuse() async {
        let f = Fake()
        var p = Self.place(tabs: tabs, front: 2)
        p.tab = nil
        #expect(await A.run("tab.pin", at: p, f.driver) == .failed("No tab in front"))
        #expect(await A.run("tab.reopen", at: p, f.driver) == .close)
        #expect(f.sent.map { $0.action ?? $0.op } == ["restoreClosed"])
    }

    @Test func closingManyAsksFirstThenClosesTheRightTabs() async throws {
        let f = Fake(), p = Self.place(tabs: tabs, front: 2)
        let others = try await A.page("tabs.closeOthers", at: p, f.driver)
        #expect(others.entries.map(\.title) == ["Close 2 other tabs", "Cancel"])
        #expect(others.entries[0].id == "do:tabs.closeOthers" && others.entries[0].danger)
        #expect(await A.run("do:tabs.closeOthers", at: p, f.driver) == .close)
        #expect(f.sent.last?.tabIds == [3, 4]) // the pinned one stays
        _ = await A.run("do:tabs.closeRight", at: p, f.driver)
        #expect(f.sent.last?.tabIds == [3, 4])
        // Tab 4 has tab 1's address; 1 is pinned and stays, 4 goes.
        #expect(try await A.page("tabs.closeDuplicates", at: p, f.driver).entries[0].title == "Close 1 duplicate tab")
        #expect(await A.run("do:tabs.closeDuplicates", at: p, f.driver) == .reset("Closed 1 duplicate tab"))
        #expect(f.sent.last?.tabIds == [4])
    }

    @Test func deleteBrowsingDataIsThreeStepsThenTheBrowser() async throws {
        let f = Fake(), p = Self.place(tabs: tabs, front: 2)
        let types = try await A.page("data.clear", at: p, f.driver)
        #expect(types.entries.map(\.id).first == "data.clear/cache" && types.entries.allSatisfy(\.opens))
        let ranges = try await A.page("data.clear/history", at: p, f.driver)
        #expect(ranges.entries.map(\.title) == ["Last hour", "Last 24 hours", "Last 7 days", "Last 4 weeks", "All time"])
        let last = try await A.page(ranges.entries[4].id, at: p, f.driver)
        #expect(last.entries.map(\.title) == ["Delete browsing history, all time", "Cancel"])
        #expect(await A.run(last.entries[0].id, at: p, f.driver) == .reset("Deleted browsing history"))
        #expect(f.sent.last?.action == "deleteData" && f.sent.last?.args == ["types": ["history"], "since": 0])
        let hour = try await A.page(ranges.entries[0].id, at: p, f.driver)
        _ = await A.run(hour.entries[0].id, at: p, f.driver)
        let since = f.sent.last?.args?["since"]?.number ?? 0
        #expect(abs(since - (Date().timeIntervalSince1970 - 3600) * 1000) < 5000)
    }

    @Test func manageExtensionsListsThenTurnsOneOff() async throws {
        let f = Fake(), p = Self.place(tabs: tabs, front: 2)
        f.answers["extensions"] = A.Ack(ok: true, result: ["extensions": [
            ["id": "a", "name": "Ad blocker", "enabled": true, "mayDisable": true, "optionsUrl": "chrome-extension://a/o.html"],
            ["id": "z", "name": "Zed", "enabled": false, "mayDisable": true, "optionsUrl": ""],
        ]])
        let list = try await A.page("ext.manage", at: p, f.driver)
        #expect(list.entries.map(\.title) == ["Ad blocker", "Zed"] && list.entries.map(\.detail) == ["On", "Off"])
        let one = try await A.page("ext:a", at: p, f.driver)
        #expect(one.entries.map(\.title) == ["Turn off Ad blocker", "Open its options", "Open its details page", "Cancel"])
        #expect(await A.run(one.entries[0].id, at: p, f.driver) == .pop("Turned off"))
        #expect(f.sent.last?.args == ["id": "a", "enabled": false])
        #expect(await A.extensionPage("ext.options/a", on: p.session, f.driver) == "chrome-extension://a/o.html")
        #expect(await A.extensionPage("ext.details/z", on: p.session, f.driver) == "chrome://extensions/?id=z")
    }

    /// Live in Firefox 162: it refuses to turn an extension off and to open
    /// its own extensions page, and deletes site data only all at once. Its
    /// extension before 0.9.2 says it can.
    @Test(arguments: ["Firefox", "Zen"]) func firefoxOffersOnlyWhatItDoes(name: String) async throws {
        let f = Fake()
        var p = Self.place(tabs: tabs, front: 2)
        p.session.browser = name
        f.answers["extensions"] = A.Ack(ok: true, result: ["extensions": [
            ["id": "a", "name": "Ad blocker", "enabled": true, "mayDisable": true, "optionsUrl": "moz-extension://a/o.html"],
            ["id": "z", "name": "Zed", "enabled": false, "mayDisable": true, "optionsUrl": ""],
        ]])
        let one = try await A.page("ext:a", at: p, f.driver)
        #expect(one.entries.map(\.title) == ["Open its options", "Turn it off on \(name)'s Add-ons page (about:addons)"])
        let off = try await A.page("ext:z", at: p, f.driver)
        #expect(off.entries.map(\.id) == ["cancel"])
        #expect(await A.run("do:ext.set/a/0", at: p, f.driver) == .failed("\(name) lets only you turn extensions on or off, on its Add-ons page (about:addons)"))
        #expect(await A.extensionPage("ext.details/a", on: p.session, f.driver) == nil)
        let cookies = try await A.page("data.clear/cookies", at: p, f.driver)
        #expect(cookies.entries.map(\.title) == ["All time"])
        #expect(try await A.page("data.clear/cache", at: p, f.driver).entries.count == 5)
    }

    /// `bar run` with an id the extension's own page lists.
    @Test func anExtensionsOptionsAndDetailsOpen() async throws {
        let f = Fake(), p = Self.place(tabs: tabs, front: 2)
        f.answers["extensions"] = A.Ack(ok: true, result: ["extensions": [
            ["id": "a", "name": "Ad blocker", "enabled": true, "mayDisable": true, "optionsUrl": "chrome-extension://a/o.html"],
        ]])
        #expect(await A.run("ext.options/a", at: p, f.driver) == .close)
        #expect(f.sent.last?.op == "open" && f.sent.last?.url == "chrome-extension://a/o.html" && f.sent.last?.windowId == 1)
        #expect(await A.run("ext.details/a", at: p, f.driver) == .close)
        #expect(f.sent.last?.url == "chrome://extensions/?id=a")
        #expect(await A.run("ext.options/gone", at: p, f.driver) == .failed("That extension has no options page, or is gone"))
    }

    @Test func privacySwitchesAskThenFlip() async throws {
        let f = Fake(), p = Self.place(tabs: tabs, front: 2)
        f.answers["privacy"] = A.Ack(ok: true, result: ["switches": [
            ["ns": "websites", "key": "doNotTrackEnabled", "value": false, "control": "free"],
            ["ns": "websites", "key": "topicsEnabled", "value": true, "control": "locked"],
        ]])
        let list = try await A.page("privacy.toggles", at: p, f.driver)
        #expect(list.entries.map(\.detail) == ["Off", "On \u{00B7} managed elsewhere"])
        let dnt = try await A.page(list.entries[0].id, at: p, f.driver)
        #expect(dnt.entries.map(\.title) == ["Turn on: Send \u{201C}Do Not Track\u{201D} requests", "Cancel"])
        f.answers["flipPrivacy"] = A.Ack(ok: true, result: ["value": true])
        #expect(await A.run(dnt.entries[0].id, at: p, f.driver) == .pop("Send \u{201C}Do Not Track\u{201D} requests is on"))
        let locked = try await A.page(list.entries[1].id, at: p, f.driver)
        #expect(locked.entries.map(\.id) == ["cancel"])
    }

    @Test func sitePermissionsOfferTheOtherValuesAndAReset() async throws {
        let f = Fake(), p = Self.place(tabs: tabs, front: 2)
        f.answers["site"] = A.Ack(ok: true, result: ["site": "b.test", "pattern": "https://b.test/*", "settings": [
            ["key": "camera", "current": "ask", "values": ["allow", "ask", "block"], "held": true],
        ]])
        let list = try await A.page("site.permissions", at: p, f.driver)
        #expect(list.title == "Site Permissions for b.test")
        #expect(list.entries[0].detail == "Ask on b.test \u{00B7} set by betterlink")
        let camera = try await A.page(list.entries[0].id, at: p, f.driver)
        #expect(camera.entries.map(\.title) == ["Allow camera on b.test", "Block camera on b.test", "Reset camera on b.test to the browser's setting", "Cancel"])
        #expect(camera.entries[0].danger && !camera.entries[1].danger)
        #expect(await A.run(camera.entries[1].id, at: p, f.driver) == .pop("Camera: Block"))
        #expect(f.sent.last?.args == ["key": "camera", "url": "https://b.test/x", "value": "block"])
    }

    @Test func groupsBySiteAndAddsToAGroup() async throws {
        let f = Fake(), p = Self.place(tabs: tabs, front: 2, groups: [TabGroup(id: 9, windowId: 1, title: "", color: "blue")])
        #expect(A.bySite(tabs).map(\.site) == ["b.test"]) // a.test's tabs: one pinned, one in a group
        #expect(await A.run("group.byDomain", at: p, f.driver) == .keep("Made 1 group"))
        #expect(f.sent.last?.tabIds == [2, 3] && f.sent.last?.title == "b.test")
        let page = try await A.page("group.add", at: p, f.driver)
        #expect(page.entries.map(\.title) == ["New Group", "Untitled blue group"])
        _ = await A.run(page.entries[1].id, at: p, f.driver)
        #expect(f.sent.last?.groupId == 9 && f.sent.last?.tabIds == [2])
    }

    @Test func mergeMovesEveryOtherWindowsTabsHere() async {
        let f = Fake(), p = Self.place(tabs: tabs, front: 2, otherWindow: [Tab(id: 8, windowId: 2), Tab(id: 9, windowId: 2, index: 1)])
        #expect(await A.run("win.merge", at: p, f.driver) == .keep("Moved 2 tabs"))
        #expect(f.sent.map(\.tabId) == [8, 9] && f.sent.allSatisfy { $0.windowId == 1 && $0.index == -1 })
    }

    @Test func theAppsOwnActionsAreNotRunHere() async {
        let f = Fake(), p = Self.place(tabs: tabs, front: 2)
        for id in ["tab.favorite", "sidebar.show", "bar.shortcut", "do:bar.clearLearned", "tab.send.0"] {
            #expect(await A.run(id, at: p, f.driver) == .notHere, "\(id)")
        }
        #expect(f.sent.isEmpty)
    }
}
