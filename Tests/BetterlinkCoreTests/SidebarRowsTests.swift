import Foundation
import Testing
@testable import BetterlinkCore

@Suite struct SidebarRowsTests {
    private let fav = SavedLink(title: "F", url: "https://f.example")
    private let a = SavedLink(title: "A", url: "https://a.example")
    private let b = SavedLink(title: "B", url: "https://b.example")

    private func profile(expanded: Bool) -> (SidebarProfile, UUID) {
        var p = SidebarProfile(name: "P")
        p.addFavorite(fav)
        let f = p.addFolder("Folder")
        p.addLink(a, in: f)
        p.addLink(b, in: f)
        // Adding into a folder opens it.
        if !expanded { p.toggleExpanded(f) }
        return (p, f)
    }

    @Test func favoritesThenItemsThenTabs() {
        let (p, f) = profile(expanded: true)
        #expect(SidebarRows.visible(p, active: [], tabs: [7, 8])
            == [.favorite(fav.id), .folder(f), .link(a.id), .link(b.id), .tab(7), .tab(8)])
        // Open, a folder shows everything whichever tab is active.
        #expect(SidebarRows.visible(p, active: [b.id], tabs: [])
            == [.favorite(fav.id), .folder(f), .link(a.id), .link(b.id)])
    }

    /// Like Dia: closed, a folder shows only the tab you are on, when that tab
    /// is inside it, and folds away entirely when it isn't.
    @Test func aClosedFolderShowsOnlyTheActiveTab() {
        let (p, f) = profile(expanded: false)
        #expect(SidebarRows.visible(p, active: [b.id], tabs: []) == [.favorite(fav.id), .folder(f), .link(b.id)])
        // The active tab is a Favorite, or a loose tab: nothing peeks out.
        #expect(SidebarRows.visible(p, active: [fav.id], tabs: [7]) == [.favorite(fav.id), .folder(f), .tab(7)])
        #expect(SidebarRows.visible(p, active: [], tabs: []) == [.favorite(fav.id), .folder(f)])
    }

    @Test func aClosedFolderShowsTheActiveTabFromAFolderInsideIt() {
        var p = SidebarProfile(name: "P")
        let outer = p.addFolder("Outer")
        let inner = p.addFolder("Inner", in: outer)
        p.addLink(a, in: inner)
        p.addLink(b, in: outer)
        p.toggleExpanded(outer)
        #expect(SidebarRows.visible(p, active: [a.id], tabs: []) == [.folder(outer), .link(a.id)])
        guard case .folder(let f)? = SidebarProfile.find(outer, in: p.items) else { Issue.record("no folder"); return }
        #expect(SidebarRows.peek(f, active: [a.id]).map(\.id) == [a.id])
        #expect(SidebarRows.peek(f, active: []).isEmpty)
    }

    @Test func movingStopsAtTheEnds() {
        let rows: [SidebarRowID] = [.tab(1), .tab(2), .tab(3)]
        #expect(SidebarRows.move(nil, by: 1, in: rows) == .tab(1))
        #expect(SidebarRows.move(nil, by: -1, in: rows) == .tab(3))
        #expect(SidebarRows.move(.tab(1), by: 1, in: rows) == .tab(2))
        #expect(SidebarRows.move(.tab(1), by: -1, in: rows) == .tab(1))
        #expect(SidebarRows.move(.tab(3), by: 1, in: rows) == .tab(3))
        #expect(SidebarRows.move(nil, by: 1, in: []) == nil)
    }

    @Test func theCursorStaysOrTakesTheNextRow() {
        let old: [SidebarRowID] = [.tab(1), .tab(2), .tab(3)]
        #expect(SidebarRows.keep(.tab(2), from: old, to: [.tab(0)] + old) == .tab(2))
        #expect(SidebarRows.keep(.tab(2), from: old, to: [.tab(1), .tab(3)]) == .tab(3))
        #expect(SidebarRows.keep(.tab(3), from: old, to: [.tab(1), .tab(2)]) == .tab(2))
        #expect(SidebarRows.keep(.tab(1), from: old, to: []) == nil)
        #expect(SidebarRows.keep(nil, from: old, to: old) == nil)
    }

    /// Chromium browsers, Firefox and Zen reach betterlink through the tab
    /// helper, Safari through the extension inside the app; Arc has none.
    /// Tab Above and Tab Below (⌘↑ ⌘↓) go through the open tabs in the
    /// sidebar's order, not the browser's: a Favorite's and a saved link's
    /// tab where they show, then the window's own tabs.
    @Test func tabAboveAndBelowFollowTheSidebarsOrder() {
        let (p, f) = profile(expanded: true)
        // Browser order: 7, fav's 1, 8, b's 2. a is closed.
        let links = LinkResolution(links: p.allLinks, tabs: [
            OpenTab(id: 7, url: "https://seven.example"), OpenTab(id: 1, url: fav.url),
            OpenTab(id: 8, url: "https://eight.example"), OpenTab(id: 2, url: b.url),
        ])
        let rows = SidebarRows.visible(p, active: [], tabs: [7, 8])
        #expect(rows == [.favorite(fav.id), .folder(f), .link(a.id), .link(b.id), .tab(7), .tab(8)])
        let order = SidebarRows.openTabs(in: rows, links: links)
        #expect(order == [1, 2, 7, 8])
        #expect(SidebarRows.stepTab(from: 7, by: -1, in: order) == 2) // the row above, not the browser's 8's left
        #expect(SidebarRows.stepTab(from: 2, by: 1, in: order) == 7)
        // The ends wrap, as the browser's next and previous tab do.
        #expect(SidebarRows.stepTab(from: 1, by: -1, in: order) == 8)
        #expect(SidebarRows.stepTab(from: 8, by: 1, in: order) == 1)
        // Not among them: the first going down, the last going up.
        #expect(SidebarRows.stepTab(from: 99, by: 1, in: order) == 1)
        #expect(SidebarRows.stepTab(from: nil, by: -1, in: order) == 8)
        // Nowhere else to go.
        #expect(SidebarRows.stepTab(from: 1, by: 1, in: [1]) == nil)
        #expect(SidebarRows.stepTab(from: nil, by: 1, in: []) == nil)
    }

    /// A closed folder's open links fold away with it, and so do they for the
    /// keys: only the link of the tab you are on peeks out.
    @Test func tabAboveAndBelowSkipWhatAClosedFolderHides() {
        let (p, f) = profile(expanded: false)
        let links = LinkResolution(links: p.allLinks, tabs: [
            OpenTab(id: 3, url: a.url), OpenTab(id: 2, url: b.url), OpenTab(id: 7, url: "https://seven.example"),
        ])
        // On b's tab: b peeks out of the closed folder, a's tab doesn't.
        let rows = SidebarRows.visible(p, active: [b.id], tabRows: [.tab(7)])
        #expect(rows == [.favorite(fav.id), .folder(f), .link(b.id), .tab(7)])
        #expect(SidebarRows.openTabs(in: rows, links: links) == [2, 7])
        // A collapsed group's header stands for no tab.
        #expect(SidebarRows.openTabs(in: [.group(5), .tab(9), .tab(9)], links: LinkResolution()) == [9])
    }

    @Test func chromiumFirefoxAndSafariHostTheSidebar() {
        let safari = Browser.known(bundleId: "com.apple.Safari")!
        #expect(safari.hostsSidebar)
        #expect(safari.tabRoute == .safariExtension)
        #expect(safari.hostFolder == nil)
        #expect(Browser.known(bundleId: "org.mozilla.firefox")!.tabRoute == .nativeHost(dataFolder: "Firefox"))
        #expect(Browser.known(bundleId: "app.zen-browser.zen")!.tabRoute == .nativeHost(dataFolder: "zen"))
        #expect(!Browser.known(bundleId: "company.thebrowser.Browser")!.hostsSidebar)
        let chrome = Browser.known(bundleId: "com.google.Chrome")!
        #expect(chrome.hostsSidebar)
        #expect(chrome.tabRoute == .nativeHost(dataFolder: "Google/Chrome"))
        #expect(chrome.hostFolder == "Google/Chrome")
        #expect(Browser.sidebarHosts(["com.apple.Safari", "com.google.Chrome", "org.mozilla.firefox", "company.thebrowser.Browser", "unknown.app"])
                == ["com.apple.Safari", "com.google.Chrome", "org.mozilla.firefox"])
    }

    /// Safari is on every Mac with its extension off, so the sidebar waits
    /// for its Attach switch instead of giving every Safari window an empty
    /// one. Firefox and Zen's add-on is installed on its own, so they wait too.
    @Test func onlyChromiumBrowsersAttachBeforeAnyonePicks() {
        #expect(!Browser.known(bundleId: "com.apple.Safari")!.attachesByDefault)
        #expect(Browser.known(bundleId: "com.google.Chrome")!.attachesByDefault)
        #expect(!Browser.known(bundleId: "org.mozilla.firefox")!.attachesByDefault)
        #expect(!Browser.known(bundleId: "app.zen-browser.zen")!.attachesByDefault)
    }
}
