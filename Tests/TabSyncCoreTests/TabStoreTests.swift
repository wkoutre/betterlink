import Foundation
import Testing
@testable import TabSyncCore

struct TabStoreTests {
    func decode(_ s: String) -> Inbound { try! JSONDecoder().decode(Inbound.self, from: Data(s.utf8)) }

    func seeded() -> TabStore {
        var s = TabStore()
        s.apply(decode(#"{"type":"snapshot","seq":1,"t":1,"windows":[{"id":1,"focused":true,"tabs":[{"id":10,"windowId":1,"index":0,"title":"A","url":"https://a/","favIconUrl":"","active":true,"pinned":false,"audible":false,"status":"complete"},{"id":11,"windowId":1,"index":1,"title":"B","url":"https://b/","favIconUrl":"","active":false,"pinned":false,"audible":false,"status":"complete"}]}]}"#))
        return s
    }
    func ids(_ s: TabStore, _ w: Int = 1) -> [Int] { s.windows[w]?.tabIds ?? [] }
    func tabJSON(_ id: Int, _ w: Int, _ i: Int, active: Bool = false) -> String {
        #"{"id":\#(id),"windowId":\#(w),"index":\#(i),"title":"T\#(id)","url":"https://t/\#(id)","favIconUrl":"","active":\#(active),"pinned":false,"audible":false,"status":"loading"}"#
    }

    @Test func snapshotLoadsInTabStripOrder() {
        let s = seeded()
        #expect(ids(s) == [10, 11])
        #expect(s.orderedWindows.first?.tabs.map(\.title) == ["A", "B"])
    }

    @Test func createdInsertsAtIndexAndActivates() {
        var s = seeded()
        #expect(s.apply(decode(#"{"type":"event","kind":"tabCreated","seq":2,"tab":\#(tabJSON(12, 1, 1, active: true))}"#)) == .applied)
        #expect(ids(s) == [10, 12, 11])
        #expect(s.tabs[10]?.active == false)
        #expect(s.tabs[12]?.active == true)
    }

    /// Zen's window: an empty tab of its own holds index 0 (or the one after
    /// the pinned tabs) and is never listed.
    func zen(pinned: [Int] = [], _ rest: [Int]) -> TabStore {
        var snap = Inbound(type: "snapshot")
        snap.seq = 1
        let tabs = pinned.enumerated().map { Tab(id: $1, windowId: 1, index: $0, pinned: true) }
            + rest.enumerated().map { Tab(id: $1, windowId: 1, index: pinned.count + 1 + $0) }
        snap.windows = [SnapshotWindow(id: 1, focused: true, tabs: tabs)]
        var s = TabStore()
        s.apply(snap)
        return s
    }

    @Test func aNewTabAtTheTopIsFirstInZen() {
        var s = zen([10, 11])
        s.apply(decode(#"{"type":"event","kind":"tabCreated","seq":2,"tab":\#(tabJSON(12, 1, 1))}"#))
        #expect(ids(s) == [12, 10, 11])
        s.apply(decode(#"{"type":"event","kind":"tabCreated","seq":3,"tab":\#(tabJSON(13, 1, 1))}"#))
        #expect(ids(s) == [13, 12, 10, 11])
        s.apply(decode(#"{"type":"event","kind":"tabRemoved","seq":4,"tabId":12,"windowId":1,"isWindowClosing":false}"#))
        s.apply(decode(#"{"type":"event","kind":"tabCreated","seq":5,"tab":\#(tabJSON(14, 1, 3))}"#))
        #expect(ids(s) == [13, 10, 14, 11])
        s.apply(decode(#"{"type":"event","kind":"tabMoved","seq":6,"tabId":11,"windowId":1,"fromIndex":4,"toIndex":1}"#))
        #expect(ids(s) == [11, 13, 10, 14])
    }

    @Test func zensEmptyTabUnderThePinnedOnes() {
        var s = zen(pinned: [1, 2], [10, 11])
        s.apply(decode(#"{"type":"event","kind":"tabCreated","seq":2,"tab":\#(tabJSON(12, 1, 3))}"#))
        #expect(ids(s) == [1, 2, 12, 10, 11])
        // Pinning 11 puts it behind the pinned ones, and the empty tab after it.
        s.apply(decode(#"{"type":"event","kind":"tabMoved","seq":3,"tabId":11,"windowId":1,"fromIndex":5,"toIndex":2}"#))
        s.apply(decode(#"{"type":"event","kind":"tabCreated","seq":4,"tab":\#(tabJSON(13, 1, 4))}"#))
        #expect(ids(s) == [1, 2, 11, 13, 12, 10])
    }

    @Test func aMoveIsSentAsTheBrowsersIndex() {
        let z = zen(pinned: [1, 2], [10, 11, 12]) // 1:0 2:1 empty:2 10:3 11:4 12:5
        #expect(z.wire(.move(12, to: 2)).index == 3)
        #expect(z.wire(.move(10, to: 4)).index == 5)
        #expect(z.wire(.move(10, to: 3)).index == 4)
        #expect(z.wire(.move(1, to: 1)).index == 1)
        #expect(z.wire(.move(2, to: 0)).index == 0)
        #expect(z.wire(.move(12, to: -1)).index == -1)
        // Every other browser lists all it counts: nothing changes.
        let s = seeded()
        for to in 0...3 { #expect(s.wire(.move(10, to: to)).index == to) }
        #expect(s.wire(.close(10)).index == nil)
    }

    @Test func removedMovedActivated() {
        var s = seeded()
        s.apply(decode(#"{"type":"event","kind":"tabMoved","seq":2,"tabId":10,"windowId":1,"fromIndex":0,"toIndex":1}"#))
        #expect(ids(s) == [11, 10])
        s.apply(decode(#"{"type":"event","kind":"tabActivated","seq":3,"tabId":11,"windowId":1}"#))
        #expect(s.tabs[11]?.active == true)
        #expect(s.tabs[10]?.active == false)
        s.apply(decode(#"{"type":"event","kind":"tabRemoved","seq":4,"tabId":11,"windowId":1,"isWindowClosing":false}"#))
        #expect(ids(s) == [10])
        #expect(s.tabs[11] == nil)
    }

    @Test func detachAttachMovesBetweenWindows() {
        var s = seeded()
        s.apply(decode(#"{"type":"event","kind":"windowCreated","seq":2,"windowId":2,"focused":false}"#))
        s.apply(decode(#"{"type":"event","kind":"tabDetached","seq":3,"tabId":11,"windowId":1,"fromIndex":1}"#))
        s.apply(decode(#"{"type":"event","kind":"tabAttached","seq":4,"tabId":11,"windowId":2,"toIndex":0}"#))
        #expect(ids(s, 1) == [10])
        #expect(ids(s, 2) == [11])
        #expect(s.tabs[11]?.windowId == 2)
    }

    /// Merge windows, live in Chromium: the moved tab was active in its old
    /// window, and the window it lands in keeps the tab it showed.
    @Test func aMergedWindowKeepsOneActiveTab() {
        var s = seeded()
        s.apply(decode(#"{"type":"event","kind":"windowCreated","seq":2,"windowId":2,"focused":false,"incognito":false}"#))
        s.apply(decode(#"{"type":"event","kind":"tabCreated","seq":3,"tab":\#(tabJSON(20, 2, 0, active: true))}"#))
        s.apply(decode(#"{"type":"event","kind":"tabDetached","seq":4,"tabId":20,"windowId":2,"fromIndex":0}"#))
        s.apply(decode(#"{"type":"event","kind":"tabAttached","seq":5,"tabId":20,"windowId":1,"toIndex":2}"#))
        #expect(s.entry(1)?.tabs.filter(\.active).map(\.id) == [10])
        // Dragged out into a window of its own, it is still the one showing.
        s.apply(decode(#"{"type":"event","kind":"tabDetached","seq":6,"tabId":10,"windowId":1,"fromIndex":0}"#))
        s.apply(decode(#"{"type":"event","kind":"tabAttached","seq":7,"tabId":10,"windowId":3,"toIndex":0}"#))
        #expect(s.entry(3)?.tabs.filter(\.active).map(\.id) == [10])
    }

    /// An update made while the tab was between windows, or one that took over
    /// another tab's place, names a window the tab isn't listed in.
    @Test func aTabsWindowIsTheOneItIsListedIn() {
        var s = seeded()
        s.apply(decode(#"{"type":"event","kind":"tabUpdated","seq":2,"changes":["title"],"tab":\#(tabJSON(11, -1, 1))}"#))
        #expect(s.tabs[11]?.windowId == 1)
        s.apply(decode(#"{"type":"event","kind":"tabReplaced","seq":3,"tabId":30,"removedTabId":11}"#))
        s.apply(decode(#"{"type":"event","kind":"tabReplaced","seq":4,"tabId":31,"removedTabId":30,"tab":\#(tabJSON(31, -1, 1))}"#))
        #expect(ids(s) == [10, 31])
        #expect(s.tabs[31]?.windowId == 1)
    }

    /// Zen lists only the workspace in front, and says nothing of a switch but
    /// which tab shows then (Zen 1.28, live).
    @Test func aTabShownThatIsNotListedAsksForTheList() {
        var s = seeded()
        #expect(s.apply(decode(#"{"type":"event","kind":"tabActivated","seq":2,"tabId":77,"windowId":1}"#)) == .needsSnapshot)
        #expect(s.apply(decode(#"{"type":"event","kind":"tabActivated","seq":3,"tabId":11,"windowId":1}"#)) == .applied)
    }

    /// A tab of another workspace changes its title: it isn't put in this
    /// one's list. The list is asked for once, not at every title.
    @Test func anUpdateOfATabNotListedAsksOnceAndListsNothing() {
        var s = seeded()
        let update = { (seq: Int, id: Int) in self.decode(#"{"type":"event","kind":"tabUpdated","seq":\#(seq),"changes":["title"],"tab":\#(self.tabJSON(id, 1, 1))}"#) }
        #expect(s.apply(update(2, 77)) == .needsSnapshot)
        #expect(s.apply(update(3, 77)) == .applied)
        #expect(ids(s) == [10, 11])
        #expect(s.tabs[77] == nil)
        // Zen's own empty tab has no id at all.
        #expect(s.apply(update(4, -1)) == .applied)
        #expect(ids(s) == [10, 11])
    }

    @Test func anUpdateThatShowsATabLeavesOneActive() {
        var s = seeded()
        s.apply(decode(#"{"type":"event","kind":"tabUpdated","seq":2,"changes":["status"],"tab":\#(tabJSON(11, 1, 1, active: true))}"#))
        #expect(s.entry(1)?.tabs.filter(\.active).map(\.id) == [11])
    }

    @Test func updatedKeepsPosition() {
        var s = seeded()
        s.apply(decode(#"{"type":"event","kind":"tabUpdated","seq":2,"tab":{"id":10,"windowId":1,"index":0,"title":"A2","url":"https://a2/","favIconUrl":"","active":true,"pinned":false,"audible":false,"status":"complete"},"changes":["title"]}"#))
        #expect(ids(s) == [10, 11])
        #expect(s.tabs[10]?.title == "A2")
    }

    @Test func replacedSwapsIdInPlace() {
        var s = seeded()
        s.apply(decode(#"{"type":"event","kind":"tabReplaced","seq":2,"tabId":20,"removedTabId":10,"tab":\#(tabJSON(20, 1, 0))}"#))
        #expect(ids(s) == [20, 11])
        #expect(s.tabs[10] == nil)
    }

    @Test func windowRemovedDropsItsTabs() {
        var s = seeded()
        s.apply(decode(#"{"type":"event","kind":"windowRemoved","seq":2,"windowId":1}"#))
        #expect(s.windows.isEmpty)
        #expect(s.tabCount == 0)
    }

    @Test func sequenceGapAsksForSnapshotAndStaleEventsAreIgnored() {
        var s = seeded()
        #expect(s.apply(decode(#"{"type":"event","kind":"tabActivated","seq":5,"tabId":11,"windowId":1}"#)) == .needsSnapshot)
        #expect(s.apply(decode(#"{"type":"event","kind":"tabActivated","seq":3,"tabId":11,"windowId":1}"#)) == .ignored)
    }

    @Test func eventsBeforeFirstSnapshotAreIgnored() {
        var s = TabStore()
        #expect(s.apply(decode(#"{"type":"event","kind":"tabRemoved","seq":1,"tabId":1,"windowId":1}"#)) == .ignored)
    }

    @Test func nativeFramingRoundTripsAcrossChunkBoundaries() {
        let a = Data(#"{"a":1}"#.utf8), b = Data(#"{"b":"two"}"#.utf8)
        let wire = NativeFraming.encode(a) + NativeFraming.encode(b)
        var d = NativeFraming.Decoder()
        var got: [Data] = []
        for byte in wire { got += d.feed(Data([byte])) }
        #expect(got == [a, b])
    }

    @Test func lineDecoderSplitsOnNewlines() {
        var d = LineDecoder()
        #expect(d.feed(Data("{\"a\":1}\n{\"b\"".utf8)) == [Data("{\"a\":1}".utf8)])
        #expect(d.feed(Data(":2}\n".utf8)) == [Data("{\"b\":2}".utf8)])
    }

    @Test func commandEncodesWhatTheExtensionExpects() throws {
        let c = Command.open("https://x.test/")
        let obj = try JSONSerialization.jsonObject(with: JSONEncoder().encode(c)) as! [String: Any]
        #expect(obj["type"] as? String == "cmd")
        #expect(obj["op"] as? String == "open")
        #expect(obj["url"] as? String == "https://x.test/")
    }

    @Test func registrationWritesManifestOnlyIntoAnExistingBrowserFolder() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("bl-tabs-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        // Browser never run: its folder is absent, so nothing is created.
        #expect(throws: (any Error).self) { try HostRegistration.install(dataFolder: "Google/Chrome", hostPath: "/x/host", home: home) }
        #expect(!FileManager.default.fileExists(atPath: home.appendingPathComponent("Library/Application Support/Google/Chrome").path))

        try FileManager.default.createDirectory(at: home.appendingPathComponent("Library/Application Support/Google/Chrome"), withIntermediateDirectories: true)
        #expect(HostRegistration.state(dataFolder: "Google/Chrome", hostPath: "/x/host", home: home) == .notInstalled)
        try HostRegistration.install(dataFolder: "Google/Chrome", hostPath: "/x/host", home: home)
        #expect(HostRegistration.state(dataFolder: "Google/Chrome", hostPath: "/x/host", home: home) == .installed)
        #expect(HostRegistration.state(dataFolder: "Google/Chrome", hostPath: "/moved/host", home: home) == .stale(path: "/x/host"))

        let url = HostRegistration.manifestURL(dataFolder: "Google/Chrome", home: home)
        #expect(url.path.hasSuffix("Google/Chrome/NativeMessagingHosts/com.wkoutre.betterlink.tabs.json"))
        let obj = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as! [String: Any]
        #expect(obj["allowed_origins"] as? [String] == ["chrome-extension://gjjllnebeeegbipppiclhlomdppbnljh/"])
        #expect(obj["type"] as? String == "stdio")

        try HostRegistration.uninstall(dataFolder: "Google/Chrome", home: home)
        #expect(HostRegistration.state(dataFolder: "Google/Chrome", hostPath: "/x/host", home: home) == .notInstalled)
    }

    @Test func braveReadsChromesFolderSoSetUpWritesBoth() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("bl-tabs-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        let support = home.appendingPathComponent("Library/Application Support")
        let brave = "BraveSoftware/Brave-Browser", chrome = "Google/Chrome"
        try FileManager.default.createDirectory(at: support.appendingPathComponent(brave), withIntermediateDirectories: true)
        #expect(HostRegistration.readFolder(dataFolder: brave) == chrome)
        #expect(HostRegistration.readFolder(dataFolder: "Google/Chrome") == chrome)
        #expect(HostRegistration.readFolder(dataFolder: "Microsoft Edge") == "Microsoft Edge")
        #expect(HostRegistration.readFolder(dataFolder: "Vivaldi") == "Vivaldi")

        // Chrome never ran: its folder is made for Brave's sake.
        try HostRegistration.install(dataFolder: brave, hostPath: "/x/host", home: home)
        let own = HostRegistration.manifestURL(dataFolder: brave, home: home), read = HostRegistration.manifestURL(dataFolder: chrome, home: home)
        #expect(FileManager.default.fileExists(atPath: own.path) && FileManager.default.fileExists(atPath: read.path))
        #expect(HostRegistration.state(dataFolder: brave, hostPath: "/x/host", home: home) == .installed)
        // The state is the file Brave reads: without it Brave isn't set up, whatever its own folder holds.
        try FileManager.default.removeItem(at: read)
        #expect(HostRegistration.state(dataFolder: brave, hostPath: "/x/host", home: home) == .notInstalled)

        // An older set-up (own file only) is repaired at launch, once.
        #expect(HostRegistration.repair(dataFolder: brave, hostPath: "/x/host", home: home))
        #expect(HostRegistration.state(dataFolder: brave, hostPath: "/x/host", home: home) == .installed)
        #expect(!HostRegistration.repair(dataFolder: brave, hostPath: "/x/host", home: home))
        // A stale own file (another betterlink) isn't copied over.
        try FileManager.default.removeItem(at: read)
        #expect(!HostRegistration.repair(dataFolder: brave, hostPath: "/moved/host", home: home))
        try HostRegistration.install(dataFolder: brave, hostPath: "/x/host", home: home)

        // Uninstall in Chrome leaves the file while Brave is set up.
        try FileManager.default.createDirectory(at: support.appendingPathComponent(chrome), withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: support.appendingPathComponent(chrome).appendingPathComponent("Local State"))
        let sharers = [brave, chrome, "Dia/User Data"]
        #expect(try HostRegistration.uninstall(dataFolder: chrome, sharers: sharers, home: home) == .keptFor([brave]))
        #expect(FileManager.default.fileExists(atPath: read.path))
        // Uninstall in Brave: Chrome has run here, so the shared file stays for it; Brave's own goes.
        #expect(try HostRegistration.uninstall(dataFolder: brave, sharers: sharers, home: home) == .keptFor([chrome]))
        #expect(!FileManager.default.fileExists(atPath: own.path) && FileManager.default.fileExists(atPath: read.path))
        // Brave reads as uninstalled, as asked, though the file stays for Chrome.
        #expect(HostRegistration.state(dataFolder: brave, hostPath: "/x/host", home: home) == .notInstalled)
        #expect(HostRegistration.state(dataFolder: chrome, hostPath: "/x/host", home: home) == .installed)
        // Then Chrome's Uninstall removes it.
        #expect(try HostRegistration.uninstall(dataFolder: chrome, sharers: sharers, home: home) == .removed)
        #expect(!FileManager.default.fileExists(atPath: read.path))
    }

    @Test func diaReadsChromesFolderSoSetUpWritesBoth() throws {
        // Dia 1.58.2 connects only through Chrome's file (2026-11-29, MAC-MINI-24):
        // with only its own file it never started the helper.
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("bl-tabs-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        let support = home.appendingPathComponent("Library/Application Support")
        let dia = "Dia/User Data", chrome = "Google/Chrome", brave = "BraveSoftware/Brave-Browser"
        try FileManager.default.createDirectory(at: support.appendingPathComponent(dia), withIntermediateDirectories: true)
        #expect(HostRegistration.readFolder(dataFolder: dia) == chrome)

        try HostRegistration.install(dataFolder: dia, hostPath: "/x/host", home: home)
        let own = HostRegistration.manifestURL(dataFolder: dia, home: home), read = HostRegistration.manifestURL(dataFolder: chrome, home: home)
        #expect(FileManager.default.fileExists(atPath: own.path) && FileManager.default.fileExists(atPath: read.path))
        #expect(HostRegistration.state(dataFolder: dia, hostPath: "/x/host", home: home) == .installed)

        // A Dia set up by an older betterlink (its own file only) gets Chrome's at launch.
        try FileManager.default.removeItem(at: read)
        #expect(HostRegistration.state(dataFolder: dia, hostPath: "/x/host", home: home) == .notInstalled)
        #expect(HostRegistration.repair(dataFolder: dia, hostPath: "/x/host", home: home))
        #expect(HostRegistration.state(dataFolder: dia, hostPath: "/x/host", home: home) == .installed)

        // Brave set up too: Uninstall in Dia leaves the shared file for Brave.
        try FileManager.default.createDirectory(at: support.appendingPathComponent(brave), withIntermediateDirectories: true)
        try HostRegistration.install(dataFolder: brave, hostPath: "/x/host", home: home)
        let sharers = [dia, brave, chrome]
        #expect(try HostRegistration.uninstall(dataFolder: dia, sharers: sharers, home: home) == .keptFor([brave]))
        #expect(!FileManager.default.fileExists(atPath: own.path) && FileManager.default.fileExists(atPath: read.path))
        #expect(HostRegistration.state(dataFolder: dia, hostPath: "/x/host", home: home) == .notInstalled)
        #expect(try HostRegistration.uninstall(dataFolder: brave, sharers: sharers, home: home) == .removed)
        #expect(!FileManager.default.fileExists(atPath: read.path))
    }

    @Test func braveAloneRemovesTheSharedFile() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("bl-tabs-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        let brave = "BraveSoftware/Brave-Browser"
        try FileManager.default.createDirectory(at: home.appendingPathComponent("Library/Application Support").appendingPathComponent(brave), withIntermediateDirectories: true)
        try HostRegistration.install(dataFolder: brave, hostPath: "/x/host", home: home)
        #expect(try HostRegistration.uninstall(dataFolder: brave, sharers: [brave, "Google/Chrome"], home: home) == .removed)
        #expect(HostRegistration.state(dataFolder: brave, hostPath: "/x/host", home: home) == .notInstalled)
    }

    @Test func firefoxAndZenShareMozillasFileThatAllowsTheAddOn() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("bl-tabs-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        let support = home.appendingPathComponent("Library/Application Support")
        for f in ["Firefox", "zen"] { try FileManager.default.createDirectory(at: support.appendingPathComponent(f), withIntermediateDirectories: true) }
        #expect(HostRegistration.readFolder(dataFolder: "Firefox") == "Mozilla")
        #expect(HostRegistration.readFolder(dataFolder: "zen") == "Mozilla")
        #expect(HostRegistration.isMozilla(dataFolder: "zen") && !HostRegistration.isMozilla(dataFolder: "Google/Chrome"))

        try HostRegistration.install(dataFolder: "zen", hostPath: "/x/host", home: home)
        let read = HostRegistration.readURL(dataFolder: "zen", home: home)
        #expect(read.path.hasSuffix("Library/Application Support/Mozilla/NativeMessagingHosts/com.wkoutre.betterlink.tabs.json"))
        let obj = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: read)) as? [String: Any])
        #expect(obj["allowed_extensions"] as? [String] == [HostRegistration.geckoId])
        #expect(obj["allowed_origins"] == nil)
        #expect(HostRegistration.state(dataFolder: "zen", hostPath: "/x/host", home: home) == .installed)
        // The mark sits in Mozilla's folder: macOS 27 refuses writes into
        // Firefox's own data folder, so nothing goes there.
        #expect(HostRegistration.markURL(dataFolder: "Firefox", home: home).path.hasSuffix("Mozilla/NativeMessagingHosts/betterlink-setup/Firefox.json"))
        // Firefox reads the same file but has no Set Up of its own yet.
        #expect(HostRegistration.state(dataFolder: "Firefox", hostPath: "/x/host", home: home) == .notInstalled)
        try HostRegistration.install(dataFolder: "Firefox", hostPath: "/x/host", home: home)
        #expect(try HostRegistration.uninstall(dataFolder: "zen", sharers: ["Firefox", "zen", "Google/Chrome"], home: home) == .keptFor(["Firefox"]))
        #expect(HostRegistration.state(dataFolder: "Firefox", hostPath: "/x/host", home: home) == .installed)
        for f in ["Firefox", "zen"] {
            #expect(try FileManager.default.contentsOfDirectory(atPath: support.appendingPathComponent(f).path).isEmpty)
        }
        #expect(try HostRegistration.uninstall(dataFolder: "Firefox", sharers: ["Firefox", "zen"], home: home) == .removed)
        #expect(!FileManager.default.fileExists(atPath: read.path))
        #expect(!FileManager.default.fileExists(atPath: HostRegistration.markURL(dataFolder: "Firefox", home: home).deletingLastPathComponent().path))
    }

    @Test func setUpSaysWhyItFailed() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("bl-tabs-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        #expect(throws: HostRegistration.NeverRun.self) { try HostRegistration.install(dataFolder: "Firefox", hostPath: "/x/host", home: home) }
        #expect(HostRegistration.failureText(browser: "Firefox", HostRegistration.NeverRun(folder: "/f"))
                == "Open Firefox once first, so its folder exists, then set it up.")
        // A refused write is not a browser that was never run, and the
        // reason's own period isn't doubled.
        let refused = CocoaError(.fileWriteNoPermission, userInfo: [NSFilePathErrorKey: "/f/NativeMessagingHosts"])
        let text = HostRegistration.failureText(browser: "Firefox", refused)
        #expect(text.hasPrefix("Couldn't set up Firefox: ") && text.hasSuffix(".") && !text.hasSuffix(".."))
        #expect(!text.contains("once first"))
    }

    @Test func aChromeStyleFileDoesNotSetUpFirefox() throws {
        // An origin means nothing to Firefox: it would refuse the add-on.
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("bl-tabs-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        try FileManager.default.createDirectory(at: home.appendingPathComponent("Library/Application Support/Firefox"), withIntermediateDirectories: true)
        for url in [HostRegistration.markURL(dataFolder: "Firefox", home: home), HostRegistration.readURL(dataFolder: "Firefox", home: home)] {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try HostRegistration.manifest(hostPath: "/x/host").write(to: url)
        }
        #expect(HostRegistration.state(dataFolder: "Firefox", hostPath: "/x/host", home: home) == .stale(path: "/x/host"))
    }

    @Test func aRegistrationForAnotherExtensionIdIsStale() throws {
        // Written before the extension took its Chrome Web Store id: the path is
        // right, but the browser would refuse the extension that asks today.
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("bl-tabs-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        let url = HostRegistration.manifestURL(dataFolder: "Google/Chrome", home: home)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let old: [String: Any] = ["name": HostRegistration.hostName, "path": "/x/host", "type": "stdio",
                                  "allowed_origins": ["chrome-extension://nakiifbonhngpkpekakimjfgkbbbnjoe/"]]
        try JSONSerialization.data(withJSONObject: old).write(to: url)
        #expect(HostRegistration.state(dataFolder: "Google/Chrome", hostPath: "/x/host", home: home) == .stale(path: "/x/host"))

        try HostRegistration.install(dataFolder: "Google/Chrome", hostPath: "/x/host", home: home)
        #expect(HostRegistration.state(dataFolder: "Google/Chrome", hostPath: "/x/host", home: home) == .installed)
    }

    @Test func extensionManifestPinsTheRegisteredId() throws {
        // The id in HostRegistration must be the one Chrome derives from the manifest key.
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let m = try JSONSerialization.jsonObject(with: Data(contentsOf: root.appendingPathComponent("browser-extension/manifest.json"))) as! [String: Any]
        let der = try #require(Data(base64Encoded: m["key"] as! String))
        #expect(chromeExtensionId(publicKeyDER: der) == HostRegistration.extensionId)
    }
}

/// Chrome's id: the first 128 bits of SHA-256 of the DER public key, as a-p.
private func chromeExtensionId(publicKeyDER: Data) -> String {
    let hex = sha256Hex(publicKeyDER).prefix(32)
    return String(hex.map { Character(UnicodeScalar(UInt8(97) + UInt8($0.hexDigitValue!))) })
}

#if canImport(CryptoKit)
import CryptoKit
private func sha256Hex(_ d: Data) -> String { SHA256.hash(data: d).map { String(format: "%02x", $0) }.joined() }
#else
private func sha256Hex(_ d: Data) -> String {
    let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/sha256sum")
    let i = Pipe(), o = Pipe(); p.standardInput = i; p.standardOutput = o
    try! p.run(); i.fileHandleForWriting.write(d); try! i.fileHandleForWriting.close(); p.waitUntilExit()
    return String(String(data: o.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)!.prefix(64))
}
#endif

struct FaviconStoreTests {
    func decode(_ s: String) -> Inbound { try! JSONDecoder().decode(Inbound.self, from: Data(s.utf8)) }

    @Test func inlineIconSticksUntilTheBrowserReportsANewOne() {
        var s = TabStore()
        s.apply(decode(#"{"type":"snapshot","seq":1,"windows":[{"id":1,"focused":true,"tabs":[{"id":10,"windowId":1,"index":0,"title":"A","url":"https://a/","favIconUrl":"https://a/i.png","active":true,"pinned":false,"audible":false,"status":"complete"}]}]}"#))
        s.apply(decode(#"{"type":"event","kind":"tabFavicon","seq":2,"tabId":10,"favicon":"data:image/png;base64,AAAA"}"#))
        #expect(s.tabs[10]?.favIconUrl == "data:image/png;base64,AAAA")
        s.apply(decode(#"{"type":"event","kind":"tabUpdated","seq":3,"changes":["title"],"tab":{"id":10,"windowId":1,"index":0,"title":"A2","url":"https://a/","favIconUrl":"https://a/i.png","active":true,"pinned":false,"audible":false,"status":"complete"}}"#))
        #expect(s.tabs[10]?.favIconUrl == "data:image/png;base64,AAAA")
        #expect(s.tabs[10]?.title == "A2")
        s.apply(decode(#"{"type":"event","kind":"tabUpdated","seq":4,"changes":["favIconUrl"],"tab":{"id":10,"windowId":1,"index":0,"title":"A2","url":"https://b/","favIconUrl":"https://b/i.png","active":true,"pinned":false,"audible":false,"status":"loading"}}"#))
        #expect(s.tabs[10]?.favIconUrl == "https://b/i.png")
    }

    @Test func aPageThatSwapsItsIconKeepsItsPictureUntilTheNewOneComes() {
        func swapped(_ seq: Int, to icon: String) -> Inbound {
            decode(#"{"type":"event","kind":"tabUpdated","seq":\#(seq),"changes":["favIconUrl"],"tab":{"id":10,"windowId":1,"index":0,"title":"A","url":"https://a/","favIconUrl":"\#(icon)","active":true,"pinned":false,"audible":false,"status":"complete"}}"#)
        }
        var s = TabStore()
        s.apply(decode(#"{"type":"snapshot","seq":1,"windows":[{"id":1,"focused":true,"tabs":[{"id":10,"windowId":1,"index":0,"title":"A","url":"https://a/","favIconUrl":"https://a/i.png","active":true,"pinned":false,"audible":false,"status":"complete"}]}]}"#))
        s.apply(decode(#"{"type":"event","kind":"tabFavicon","seq":2,"tabId":10,"favicon":"data:image/png;base64,AAAA"}"#))
        s.apply(swapped(3, to: "https://a/unread.png"))
        #expect(s.tabs[10]?.favIconUrl == "data:image/png;base64,AAAA", "never a letter in between")
        s.apply(decode(#"{"type":"event","kind":"tabFavicon","seq":4,"tabId":10,"favicon":"data:image/png;base64,BBBB"}"#))
        #expect(s.tabs[10]?.favIconUrl == "data:image/png;base64,BBBB")
        // Firefox sends the picture itself; a page may also take its icon away.
        s.apply(swapped(5, to: "data:image/png;base64,CCCC"))
        #expect(s.tabs[10]?.favIconUrl == "data:image/png;base64,CCCC")
        s.apply(swapped(6, to: ""))
        #expect(s.tabs[10]?.favIconUrl == "")
    }
}

/// The browser's own word for each window (`chrome.windows`: normal, popup,
/// app), passed on by the extension since 0.3.2.
struct WindowTypeTests {
    func decode(_ s: String) -> Inbound { try! JSONDecoder().decode(Inbound.self, from: Data(s.utf8)) }
    private func tab(_ id: Int, _ w: Int, _ title: String) -> String {
        #"{"id":\#(id),"windowId":\#(w),"index":0,"title":"\#(title)","url":"https://t/\#(id)","active":true}"#
    }
    /// A normal window, an extension's palette (a popup), and a window from an
    /// extension that sends no type.
    private func seeded() -> TabStore {
        var s = TabStore()
        s.apply(decode(#"{"type":"snapshot","seq":1,"windows":["# + [
            #"{"id":1,"focused":true,"windowType":"normal","left":0,"top":31,"width":748,"height":1259,"tabs":[\#(tab(10, 1, "Inbox"))]}"#,
            #"{"id":2,"focused":false,"windowType":"popup","left":900,"top":31,"width":400,"height":600,"tabs":[\#(tab(20, 2, "Palette"))]}"#,
            #"{"id":3,"focused":false,"left":0,"top":31,"width":748,"height":1259,"tabs":[\#(tab(30, 3, "Docs"))]}"#,
        ].joined(separator: ",") + "]}"))
        return s
    }

    @Test func eachWindowsTypeArrivesInTheSnapshotAndWhenAWindowOpens() {
        var s = seeded()
        #expect(s.windows[1]?.type == "normal")
        #expect(s.windows[2]?.type == "popup")
        #expect(s.windows[3]?.type == nil)
        s.apply(decode(#"{"type":"event","kind":"windowCreated","seq":2,"windowId":4,"focused":true,"windowType":"app"}"#))
        #expect(s.windows[4]?.type == "app")
        // A tab of a window whose own event hasn't come yet.
        s.apply(decode(#"{"type":"event","kind":"tabCreated","seq":3,"tab":\#(tab(50, 5, "New"))}"#))
        #expect(s.windows[5]?.type == nil)
        s.apply(decode(#"{"type":"event","kind":"windowCreated","seq":4,"windowId":5,"focused":true,"windowType":"popup"}"#))
        #expect(s.windows[5]?.type == "popup" && s.windows[5]?.tabIds == [50])
    }

    @Test func onlyAPopupOrAnAppWindowIsNotNormal() {
        let s = seeded()
        #expect(s.windows[1]?.isNormal == true)
        #expect(s.windows[2]?.isNormal == false)
        // An extension older than 0.3.2 says nothing: normal, as before.
        #expect(s.windows[3]?.isNormal == true)
        var other = s.windows[1]!
        for type in ["app", "devtools", "panel"] {
            other.type = type
            #expect(!other.isNormal)
        }
    }
}

struct ProfileTests {
    private func snapshot(_ wins: [SnapshotWindow]) -> Inbound {
        var m = Inbound(type: "snapshot"); m.seq = 1; m.windows = wins; return m
    }

    @Test func windowBoundsArriveInTheSnapshotAndFollowMoves() {
        var s = TabStore()
        s.apply(snapshot([SnapshotWindow(id: 1, focused: true, tabs: [], left: 0, top: 31, width: 748, height: 1259)]))
        #expect(s.windows[1]?.bounds == WindowBounds(left: 0, top: 31, width: 748, height: 1259))
        var e = Inbound(type: "event"); e.kind = "windowBounds"; e.seq = 2; e.windowId = 1
        e.left = 1028; e.top = 31; e.width = 748; e.height = 1259
        s.apply(e)
        #expect(s.windows[1]?.bounds?.left == 1028)
    }

    @Test func theProfileFolderIsFoundByTheExtensionsStoredId() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("bl-prof-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        for (profile, token) in [("Default", "betterlink-instance-aaa"), ("Profile 1", "betterlink-instance-bbb")] {
            let dir = root.appendingPathComponent(profile).appendingPathComponent("Local Extension Settings")
                .appendingPathComponent(HostRegistration.extensionId)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try Data("\u{1}\u{0}junk\"betterlinkInstance\"\"\(token)\"".utf8).write(to: dir.appendingPathComponent("000003.log"))
        }
        #expect(ProfileLocator.directory(instance: "betterlink-instance-bbb", dataFolder: root) == "Profile 1")
        #expect(ProfileLocator.directory(instance: "betterlink-instance-aaa", dataFolder: root) == "Default")
        #expect(ProfileLocator.directory(instance: "betterlink-instance-zzz", dataFolder: root) == nil)
        // Where a copy came from: the browser unpacks the store's under
        // Extensions; one loaded from a folder leaves nothing there.
        let store = root.appendingPathComponent("Profile 1/Extensions/\(HostRegistration.extensionId)/0.9.1_0")
        try FileManager.default.createDirectory(at: store, withIntermediateDirectories: true)
        func fromStore(_ v: String, _ dir: String) -> Bool { ProfileLocator.isStoreCopy(version: v, directory: dir, dataFolder: root) }
        #expect(fromStore("0.9.1", "Profile 1"))
        #expect(!fromStore("0.9.1", "Default"))
        #expect(!fromStore("0.9", "Profile 1") && !fromStore("0.9.10", "Profile 1"), "the whole version, not its start")
    }
}
