import AppKit
import BetterlinkCore
import Combine
import SwiftUI
import TabSyncCore
import Testing
@testable import Betterlink

/// A settings folder of the test run's own, never the real one
/// (CONTRIBUTING.md). Made before any of the app's singletons is first used:
/// each reads BETTERLINK_HOME once, when it is made.
@MainActor
enum TestHome {
    static let folder: URL = {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("betterlink-tests-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        setenv("BETTERLINK_HOME", dir.path, 1)
        // Gone again when the tests are over.
        made = dir.path
        atexit { if let made { try? FileManager.default.removeItem(atPath: made) } }
        return dir
    }()
}

private nonisolated(unsafe) var made: String?

/// The whole sidebar, drawn offscreen with fixed content and no app running.
/// Starting a drag must change only the two lines that turn into drop zones:
/// when the zones were rows of their own, every row below moved 76 pt under
/// the pointer (#71).
@MainActor @Suite(.serialized) struct SidebarLayoutTests {
    private let size = CGSize(width: 280, height: 560)
    private let watcher: BrowserWatcher
    private let window: TrackedWindow
    private let instance: SidebarInstance

    init() throws {
        let home = TestHome.folder
        try #require(SettingsFolder.resolve().directory.path == home.path)
        try #require(MenuBarIcon.defaults() !== UserDefaults.standard)
        // Also if something made the library before the folder was set.
        SidebarLibraryModel.shared.reload(folder: SettingsFolder(directory: home))
        let controller = SidebarController.shared
        // A window of this process, followed by nothing: only its id is used.
        watcher = BrowserWatcher(.current, tracker: controller.tracker)
        window = TrackedWindow(element: AXUIElementCreateApplication(getpid()), number: 0, watcher: watcher)
        instance = SidebarInstance(window: window, sidebar: controller, hidden: false, width: size.width)
    }

    private let tabs = (0..<4).map {
        BrowserTab(id: 100 + $0, windowId: 1, index: $0, title: "Tab \($0)", url: "https://tab\($0).example/", active: $0 == 0)
    }
    private let inFolder = SavedLink(title: "Saved in a folder", url: "https://folder.example/")

    /// A folder with two links, and a link beside it.
    private func profile(favorites: Int) -> SidebarProfile {
        var p = SidebarProfile(name: "Layout")
        for i in 0..<favorites { p.addFavorite(SavedLink(title: "Favorite \(i)", url: "https://favorite\(i).example/")) }
        let folder = p.addFolder("Folder")
        p.addLink(inFolder, in: folder)
        p.addLink(SavedLink(title: "Another in the folder", url: "https://another.example/"), in: folder)
        p.addLink(SavedLink(title: "Beside the folder", url: "https://beside.example/"))
        return p
    }

    private func show(_ profile: SidebarProfile) throws {
        let lib = SidebarLibraryModel.shared
        // Chosen for the window's browser profile: nothing shows a Sidebar
        // Profile until it is (Nick, 2026-12-16).
        var profile = profile
        profile.browserProfiles = [shownRef]
        lib.change { $0 = SidebarLibrary(profiles: [profile]) }
        try #require(lib.problem == nil && lib.library.profiles == [profile])
        var session = BrowserSession(socketPath: "/layout-test")
        var snapshot = Inbound(type: "snapshot")
        snapshot.seq = 1
        snapshot.windows = [SnapshotWindow(id: 1, focused: true, tabs: tabs, left: 0, top: 0, width: 1000, height: 800)]
        session.store.apply(snapshot)
        instance.show(.window(.init(session: session, window: session.store.entry(1),
                                    profile: shownBrowserProfile)))
        try #require(instance.look.match?.window?.tabs.count == tabs.count)
        try #require(instance.shelf.profile?.id == profile.id)
    }

    /// The sidebar as drawn while `key` is dragged (nil: nothing is).
    private func drawn(dragging key: String?) throws -> NSBitmapImageRep {
        try drawing(hosted(dragging: key))
    }

    private func hosted(dragging key: String? = nil) -> NSView {
        let host = NSHostingView(rootView: SidebarView(dragging: key).environmentObject(instance))
        host.sizingOptions = []
        host.appearance = NSAppearance(named: .aqua)
        host.frame = CGRect(origin: .zero, size: size)
        return host
    }

    private func drawing(_ host: NSView) throws -> NSBitmapImageRep {
        // Lazy rows and measured sizes arrive over a few turns of the run loop.
        for _ in 0..<3 {
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        let image = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: image)
        return image
    }

    private func row(_ y: Int, of image: NSBitmapImageRep) -> UnsafeRawBufferPointer {
        UnsafeRawBufferPointer(start: image.bitmapData! + y * image.bytesPerRow, count: image.pixelsWide * image.bitsPerPixel / 8)
    }

    /// Where two drawings differ, as bands of points from the top. Pixel rows
    /// less than 8 pt apart are one band: a drop zone's dashes leave gaps.
    private func bands(_ a: NSBitmapImageRep, _ b: NSBitmapImageRep) throws -> [ClosedRange<CGFloat>] {
        try #require(a.pixelsHigh == b.pixelsHigh && a.pixelsWide == b.pixelsWide && a.bitsPerPixel == b.bitsPerPixel)
        let scale = CGFloat(a.pixelsHigh) / size.height
        var bands: [ClosedRange<CGFloat>] = []
        for y in 0..<a.pixelsHigh where !row(y, of: a).elementsEqual(row(y, of: b)) {
            let top = CGFloat(y) / scale, bottom = CGFloat(y + 1) / scale
            if let last = bands.last, top - last.upperBound < 8 {
                bands[bands.count - 1] = last.lowerBound...bottom
            } else {
                bands.append(top...bottom)
            }
        }
        return bands
    }

    /// How many pixel rows between `top` and `bottom` (points) have something
    /// drawn in them: a blank drawing would compare equal to anything.
    private func inked(_ image: NSBitmapImageRep, from top: CGFloat, to bottom: CGFloat) -> Int {
        let scale = CGFloat(image.pixelsHigh) / size.height, bytes = image.bitsPerPixel / 8
        return (Int(top * scale)..<Int(bottom * scale)).count { y in
            let r = row(y, of: image)
            return !r.dropFirst(bytes).elementsEqual(r.dropLast(bytes))
        }
    }

    private func height(_ band: ClosedRange<CGFloat>) -> CGFloat { band.upperBound - band.lowerBound }

    /// With no Favorite yet, a dragged tab turns the header line into the
    /// place for the first one and the New Tab line into the place to save it.
    @Test func draggingATabChangesOnlyTheHeaderAndNewTabLines() throws {
        try show(profile(favorites: 0))
        let idle = try drawn(dragging: nil)
        let dragging = try drawn(dragging: "betterlink-tab:\(window.id):\(tabs[1].id)")
        let changed = try bands(idle, dragging)
        try #require(changed.count == 2, "\(changed)")
        #expect(height(changed[0]) <= 24)
        #expect(height(changed[1]) <= DS.Size.sizeRow)
        // The saved rows between the two lines, and the tabs below New Tab,
        // are drawn, and drawn the same.
        #expect(inked(idle, from: changed[0].upperBound, to: changed[1].lowerBound) > 20)
        #expect(inked(idle, from: changed[1].upperBound, to: size.height) > 20)
    }

    /// With Favorites, a dragged saved link changes the New Tab line alone.
    @Test func draggingASavedLinkChangesOnlyTheNewTabLine() throws {
        try show(profile(favorites: 3))
        let idle = try drawn(dragging: nil)
        let dragging = try drawn(dragging: SidebarView.savedKey(inFolder.id))
        let changed = try bands(idle, dragging)
        try #require(changed.count == 1, "\(changed)")
        #expect(height(changed[0]) <= DS.Size.sizeRow)
        #expect(inked(idle, from: 0, to: changed[0].lowerBound) > 20)
        #expect(inked(idle, from: changed[0].upperBound, to: size.height) > 20)
    }

    /// A dragged saved link has nothing to save: the New Tab line becomes the
    /// place to unsave it, not the place to save, so it is drawn unlike a
    /// dragged tab's, there and only there.
    @Test func aSavedLinkIsOfferedUnsavingNotSaving() throws {
        try show(profile(favorites: 3))
        let tab = try drawn(dragging: "betterlink-tab:\(window.id):\(tabs[1].id)")
        let saved = try drawn(dragging: SidebarView.savedKey(inFolder.id))
        let changed = try bands(tab, saved)
        try #require(changed.count == 1, "\(changed)")
        #expect(height(changed[0]) <= DS.Size.sizeRow)
    }

    /// A window of 56 tabs, each changing its title twice a second, another
    /// app in front: every 2 s every title is new (PublishPacer). The sidebar
    /// isn't told its whole look changed for that, so nothing but the titles is
    /// worked out again, and it draws just what a sidebar drawn afresh with
    /// the new titles draws. A tab switching is still a new look.
    @Test func newTitlesRedrawOnlyTheTitlesAndDrawAsAFreshSidebarDoes() throws {
        try show(profile(favorites: 1))
        let churning = (0..<56).map {
            BrowserTab(id: 200 + $0, windowId: 1, index: $0, title: "Page \($0)", url: "https://page\($0).example/", active: $0 == 0)
        }
        instance.show(look(churning))
        let live = hosted()
        let before = try drawing(live)
        var told = 0
        let watching = instance.objectWillChange.sink { told += 1 }
        defer { watching.cancel() }

        let renamed = churning.map { t -> BrowserTab in var t = t; t.title = "Renamed \(t.id)"; return t }
        instance.show(look(renamed))
        #expect(told == 0, "the sidebar was told its look changed \(told) times for new titles")
        #expect(instance.look == look(renamed))
        let drawn = try drawing(live)
        let fresh = try drawing(hosted())
        #expect(try bands(drawn, fresh).isEmpty)
        // And the new titles are what is drawn.
        #expect(try !bands(before, drawn).isEmpty)

        var switched = renamed
        switched[0].active = false
        switched[1].active = true
        instance.show(look(switched))
        #expect(told == 1)
    }

    /// After new titles alone the view keeps the tab list it last drew, and a
    /// lazy row built later (scrolled to) is made from that list: its title
    /// is the newest the sidebar was shown, not the one in that old list.
    @Test func aRowBuiltAfterNewTitlesShowsTheNewTitle() throws {
        try show(profile(favorites: 0))
        let drawn = (0..<8).map {
            BrowserTab(id: 300 + $0, windowId: 1, index: $0, title: "Page \($0)", url: "https://page\($0).example/", active: $0 == 0)
        }
        instance.show(look(drawn))
        // Only the first row was built before the titles changed.
        #expect(instance.title(of: drawn[0]).text == "Page 0")
        let renamed = drawn.map { t -> BrowserTab in var t = t; t.title = "Renamed \(t.id)"; return t }
        instance.show(look(renamed))
        #expect(instance.title(of: drawn[0]).text == "Renamed 300")
        // Built now, from the list the view last drew.
        #expect(instance.title(of: drawn[5]).text == "Renamed 305")
    }

    /// Saving a tab, from its menu or by dragging it, takes the tab its row
    /// was made with; after new titles alone that row wasn't made again, and
    /// the link is saved with the newest title.
    @Test func aTabSavedAfterNewTitlesIsSavedWithTheNewTitle() throws {
        try show(profile(favorites: 0))
        let drawn = (0..<3).map {
            BrowserTab(id: 400 + $0, windowId: 1, index: $0, title: "Page \($0)", url: "https://page\($0).example/", active: $0 == 0)
        }
        instance.show(look(drawn))
        let renamed = drawn.map { t -> BrowserTab in var t = t; t.title = "Renamed \(t.id)"; return t }
        instance.show(look(renamed))
        #expect(instance.current(drawn[2]).title == "Renamed 402")
        #expect(SidebarView.saved(instance.current(drawn[2])).title == "Renamed 402")
        // A tab no longer in the window is as it was.
        let gone = BrowserTab(id: 999, windowId: 1, index: 9, title: "Gone", url: "https://gone.example/")
        #expect(instance.current(gone) == gone)
    }

    /// A list long enough to scroll has no scroll bar, and is as wide as one
    /// that fits. With macOS set to always show scroll bars (or with a mouse
    /// plugged in) the bar took 17 pt of the width once the list scrolled,
    /// and the Favorites went from five in a row to four.
    @Test func aListThatScrollsHasNoScrollBarAndKeepsItsWidth() throws {
        var long = profile(favorites: 7)
        for i in 0..<40 { long.addLink(SavedLink(title: "Link \(i)", url: "https://link\(i).example/")) }
        try show(long)
        let host = hosted()
        // In a window, never shown: outside one the list's content is given
        // no height, and a list with nothing to scroll gets no bar anyway.
        let offscreen = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
        offscreen.contentView = host
        defer { offscreen.contentView = nil }
        _ = try drawing(host)
        // The Favorites' own scroll view, held at the top, and the list's under it.
        let found = scrollViews(in: host)
        try #require(found.count == 2, "\(found)")
        let pinned = try #require(found.min { host.convert($0.bounds, from: $0).minY < host.convert($1.bounds, from: $1).minY })
        let list = try #require(found.first { $0 !== pinned })
        // It does scroll: there is more list than room.
        let document = try #require(list.documentView)
        try #require(document.frame.height > list.contentSize.height + 200)

        // Drawn as on a Mac whose scroll bars come and go, then as on one
        // that always shows them: the same picture, as wide as the sidebar.
        for s in found { s.scrollerStyle = .overlay; s.tile() }
        let overlay = try drawing(host)
        for s in found { s.scrollerStyle = .legacy; s.tile() }
        let always = try drawing(host)
        for s in found {
            #expect(!s.hasVerticalScroller && !s.hasHorizontalScroller)
            #expect(s.contentSize.width == s.frame.width)
            #expect(s.documentView?.frame.width == s.frame.width)
        }
        #expect(try bands(overlay, always).isEmpty)
        #expect(inked(always, from: 0, to: size.height) > 100)

        // And it still scrolls with the bar gone, under the Favorites, which
        // stay where they are: nothing above the list's top edge changes.
        list.contentView.scroll(to: NSPoint(x: 0, y: 200))
        list.reflectScrolledClipView(list.contentView)
        #expect(list.contentView.bounds.origin.y == 200)
        let listTop = host.convert(list.bounds, from: list).minY
        let favorites = host.convert(pinned.bounds, from: pinned)
        #expect(favorites.height > 20 && abs(favorites.maxY - listTop) < 1)
        #expect(inked(always, from: favorites.minY, to: favorites.maxY) > 20)
        let scrolled = try bands(always, drawing(host))
        #expect(!scrolled.isEmpty)
        #expect(scrolled.allSatisfy { $0.lowerBound >= listTop - 1 }, "\(scrolled), list from \(listTop)")
    }

    private func scrollViews(in view: NSView) -> [NSScrollView] {
        if let scroll = view as? NSScrollView { return [scroll] }
        return view.subviews.flatMap { scrollViews(in: $0) }
    }

    /// An edit to another Sidebar Profile (in another window's sidebar, from
    /// the command or from another Mac) tells this sidebar nothing: before,
    /// every sidebar watched the whole library and was worked out again for
    /// it. An edit to its own profile does, and so does a new name for any
    /// profile, which the header's menu lists (#50).
    @Test func anEditToAnotherProfileRedrawsNothingHere() throws {
        // The window's browser profile is linked to `shown`: one linked to
        // none shows no Sidebar Profile (Nick, 2026-12-12).
        let ref = ProfileRef(browser: "com.google.Chrome", directory: "Default")
        var shown = profile(favorites: 1)
        shown.browserProfiles = [ref]
        var other = SidebarProfile(name: "Other")
        other.addLink(SavedLink(title: "Elsewhere", url: "https://elsewhere.example/"))
        let lib = SidebarLibraryModel.shared
        lib.change { $0 = SidebarLibrary(profiles: [shown, other]) }
        try #require(lib.problem == nil)
        var linked = look(tabs)
        if case .window(var m) = linked { m.profile = .init(ref: ref, name: "Personal"); linked = .window(m) }
        instance.show(linked)
        try #require(instance.shelf.profile?.id == shown.id)
        var told = 0
        let watching = instance.objectWillChange.sink { told += 1 }
        defer { watching.cancel() }

        lib.change(profile: other.id) { $0.addLink(SavedLink(title: "Added", url: "https://added.example/")) }
        lib.setOpen(.all(profile: other.id, open: false))
        #expect(told == 0, "an edit to another profile told this sidebar \(told) times")
        lib.change(profile: other.id) { $0.name = "Renamed" }
        #expect(told == 1)
        #expect(instance.shelf.names.map(\.name) == [shown.name, "Renamed"])
        lib.change(profile: shown.id) { $0.addLink(SavedLink(title: "Here", url: "https://here.example/")) }
        #expect(told == 2)
        #expect(instance.shelf.profile == lib.library.profiles.first)
    }

    /// A browser profile linked to no Sidebar Profile, with several in the
    /// library, shows none: its tabs and nothing saved (Nick, 2026-12-12; a
    /// synced-in profile linked to nothing used to show for every one). The
    /// None in the cog's menu puts it back there.
    @Test func aBrowserProfileLinkedToNoneShowsNoSidebarProfile() throws {
        let ref = ProfileRef(browser: "com.google.Chrome", directory: "Default")
        let work = SidebarProfile(name: "Work", browserProfiles: [ProfileRef(browser: "com.google.Chrome", directory: "Profile 1")])
        let synced = profile(favorites: 1)
        let lib = SidebarLibraryModel.shared
        lib.change { $0 = SidebarLibrary(profiles: [work, synced]) }
        try #require(lib.problem == nil)
        var linked = look(tabs)
        if case .window(var m) = linked { m.profile = .init(ref: ref, name: "Personal"); linked = .window(m) }
        instance.show(linked)
        #expect(instance.shelf.profile?.isNoProfile == true)
        lib.change { $0.link(ref, to: synced.id) }
        #expect(instance.shelf.profile?.id == synced.id)
        lib.change { $0.unlink(ref) }
        #expect(instance.shelf.profile?.isNoProfile == true)
    }

    /// A closed window's sidebar goes, with the key monitors its view put up
    /// (⌘Z, ↓): the panel goes without its view being told it disappeared,
    /// and a monitor left up kept the whole sidebar alive (31 of 31 closed
    /// sidebars alive in `leaks`, MAC-MINI-16, 2026-12-14).
    @Test func aClosedSidebarTakesItsKeyMonitorsAndGoes() throws {
        weak var gone: SidebarInstance?
        // AppKit hands a removed monitor's handler back through the
        // autorelease pool, which a test, unlike the run loop, doesn't drain.
        autoreleasepool {
            let s = SidebarInstance(window: TrackedWindow(element: AXUIElementCreateApplication(getpid()), number: 2, watcher: watcher),
                                    sidebar: SidebarController.shared, hidden: false, width: size.width)
            // As the view's handlers do: each holds the sidebar.
            s.setKeyMonitor("undo", NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in _ = s.isShown; return e })
            s.setKeyMonitor("down", NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in _ = s.isShown; return e })
            s.setKeyMonitor("down", NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in _ = s.isShown; return e })
            #expect(s.keyMonitorCount == 2)
            s.close(closed: true)
            #expect(s.keyMonitorCount == 0)
            gone = s
        }
        #expect(gone == nil)
    }

    /// Two windows showing the same Sidebar Profile each keep their own open
    /// folders (Nick, 2026-12-10): closing a folder in one, as
    /// `SidebarController.setOpen` does it, leaves it open in the other, and
    /// a change the file makes on its own (the command line) reaches both.
    @Test func eachWindowKeepsItsOwnOpenFolders() throws {
        var p = SidebarProfile(name: "Shared")
        let folder = p.addFolder("Working On")
        p.addLink(SavedLink(title: "Inside", url: "https://inside.example/"), in: folder)
        try show(p)
        let other = SidebarInstance(window: TrackedWindow(element: AXUIElementCreateApplication(getpid()), number: 1, watcher: watcher),
                                    sidebar: SidebarController.shared, hidden: false, width: size.width)
        other.show(instance.look)
        let lib = SidebarLibraryModel.shared
        func open(_ i: SidebarInstance) -> Bool? { i.shelf.profile?.folder(folder)?.expanded }
        try #require(open(instance) == true && open(other) == true)

        let close = SidebarOpenChange.folder(profile: p.id, id: folder, open: false)
        other.absorbOpen(close, in: lib.library)
        instance.applyOpen(close, in: lib.library)
        lib.setOpen(close)
        #expect(open(instance) == false)
        #expect(open(other) == true)
        #expect(lib.library.profiles.first?.folder(folder)?.expanded == false, "a new window starts as the last click left it")

        // The command line opens it: every window follows.
        lib.change(profile: p.id) { $0.setExpanded(folder, true) }
        #expect(open(instance) == true)
        #expect(open(other) == true)
    }

    /// A drag of the edge changes the sidebar's width many times a second:
    /// only the edge's own view, which says the width to VoiceOver, is told.
    @Test func aNewWidthRedrawsOnlyTheEdge() throws {
        try show(profile(favorites: 0))
        var told = 0, edge = 0
        let watching = instance.objectWillChange.sink { told += 1 }
        let edgeWatching = instance.edge.objectWillChange.sink { edge += 1 }
        defer { watching.cancel(); edgeWatching.cancel() }
        let wider = Double(size.width) + 20
        instance.setWidth(wider)
        #expect(told == 0)
        #expect(edge == 1)
        // Double against Double: #expect with a CGFloat on one side reported
        // 300.0 == 300.0 as a mismatch (Swift 6.3.3, Command Line Tools).
        #expect(instance.width == wider)
        #expect(instance.edge.width == wider)
    }

    /// Which tab each saved link stands for is worked out when the window's
    /// tabs or the profile's links change, not on every redraw: a folder
    /// opening, a drag over the rows or a pick changes neither (#50).
    @Test func savedLinksAreResolvedOnlyWhenTabsOrLinksChange() throws {
        var p = SidebarProfile(name: "Resolve")
        let folder = p.addFolder("Folder")
        let saved = SavedLink(title: "Saved", url: "https://saved.example/")
        p.addLink(saved, in: folder)
        try show(p)
        let host = hosted()
        _ = try drawing(host)
        let first = instance.resolutions
        #expect(first >= 1)
        #expect(instance.resolved()?.tab(for: saved) == nil)

        // Drawn again, and a folder closed and opened: nothing resolved again.
        host.frame.size.width -= 10
        _ = try drawing(host)
        SidebarLibraryModel.shared.setOpen(.folder(profile: p.id, id: folder, open: false))
        _ = try drawing(host)
        SidebarLibraryModel.shared.setOpen(.folder(profile: p.id, id: folder, open: true))
        _ = try drawing(host)
        #expect(instance.resolutions == first)

        // A tab at the saved address: its link stands for it.
        let open = BrowserTab(id: 150, windowId: 1, index: tabs.count, title: "Saved", url: saved.url)
        instance.show(look(tabs + [open]))
        _ = try drawing(host)
        #expect(instance.resolutions == first + 1)
        #expect(instance.resolved()?.tab(for: saved)?.id == 150)

        // The link pointed elsewhere: resolved again, and the tab is free.
        SidebarLibraryModel.shared.change(profile: p.id) { $0.repoint(saved.id, to: "https://moved.example/") }
        _ = try drawing(host)
        #expect(instance.resolutions == first + 2)
        #expect(instance.resolved()?.tab(for: saved) == nil)
    }

    private func look(_ tabs: [BrowserTab]) -> SidebarLook {
        var session = BrowserSession(socketPath: "/layout-test")
        var snapshot = Inbound(type: "snapshot")
        snapshot.seq = 1
        snapshot.windows = [SnapshotWindow(id: 1, focused: true, tabs: tabs, left: 0, top: 0, width: 1000, height: 800)]
        session.store.apply(snapshot)
        return .window(.init(session: session, window: session.store.entry(1), profile: shownBrowserProfile))
    }

    /// The browser profile the test window shows, which `show` chooses its Sidebar Profile for.
    private let shownRef = ProfileRef(browser: "com.google.Chrome", directory: "Default")
    private var shownBrowserProfile: SidebarLook.Profile { .init(ref: shownRef, name: "Default", color: nil) }
}
