import CoreGraphics
import TabSyncCore
import Testing
@testable import Betterlink

/// Find Tab sizes itself to what it shows (Nick, 2026-12-07: the panel was a
/// large empty box with a lone hint at the bottom).
struct CommandBarPanelTests {
    let m = CommandBarPanel.Metrics(width: 560, header: 56, bar: 30, row: 44, listInset: 8, message: 64, footer: 32)

    /// The field, the scopes, a line, the list or message, a line, the keys.
    let chrome: CGFloat = 56 + 30 + 1 + 1 + 32

    @Test func withNothingToShowItIsTheFieldTheMessageAndTheKeys() {
        let message: CGFloat = 64
        #expect(CommandBarPanel.height(rows: 0, metrics: m, limit: 1000) == chrome + message)
    }

    @Test func growsWithTheResultsThenScrolls() {
        let row: CGFloat = 44, insets: CGFloat = 16
        #expect(CommandBarPanel.height(rows: 1, metrics: m, limit: 1000) == chrome + row + insets)
        #expect(CommandBarPanel.height(rows: 3, metrics: m, limit: 1000) == chrome + 3 * row + insets)
        // Past `visibleRows` the list scrolls: the panel stops growing.
        let full = CommandBarPanel.height(rows: m.visibleRows, metrics: m, limit: 1000)
        #expect(CommandBarPanel.height(rows: 30, metrics: m, limit: 1000) == full)
    }

    @Test func neverTallerThanTheScreenAllows() {
        #expect(CommandBarPanel.height(rows: 30, metrics: m, limit: 300) == 300)
    }

    @Test func saysWhatItSearchesUntilSomethingIsTyped() {
        #expect(CommandBarPanel.message(query: "", tabs: 42, browsers: 3).detail == "Searches your 42 open tabs in 3 browser profiles, saved links, bookmarks, history and settings.")
        #expect(CommandBarPanel.message(query: "  ", tabs: 1, browsers: 1).detail == "Searches your 1 open tab in 1 browser profile, saved links, bookmarks, history and settings.")
        #expect(CommandBarPanel.message(query: "zzz", tabs: 42, browsers: 3).title == "Nothing matches")
        #expect(CommandBarPanel.message(query: "", tabs: 0, browsers: 0).title == "Type to find a betterlink page")
    }

    /// What the browser tells about closed tabs, the reading list, bookmarks
    /// and history becomes rows whose ids find them again.
    @Test func browserAnswersBecomeRows() {
        let recent: JSONValue = ["closed": [["sessionId": "7", "title": "Docs", "url": "https://a.com/x"], ["title": "no id"]],
                                 "reading": [["title": "", "url": "https://b.com/"]]]
        let rows = CommandBarPanel.recentEntries(recent)
        #expect(rows.map(\.id) == ["closed:7", "reading:https://b.com/"])
        #expect(rows.map(\.kind) == [.closed, .reading])
        #expect(rows[1].title == "b.com/" && rows[0].url == "https://a.com/x")
        let found: JSONValue = ["bookmarks": [["id": "12", "title": "Mail", "url": "https://mail.example/"]],
                                "history": [["title": "Old", "url": "https://old.example/"]]]
        let more = CommandBarPanel.foundEntries(found)
        #expect(more.map(\.id) == ["bookmark:12:https://mail.example/", "history:0:https://old.example/"])
        #expect(more.map(\.kind) == [.bookmark, .history])
    }

    /// The bar reads its actions and pages again when a browser connects or
    /// its extension changes, not when tabs change (first open after launch).
    @Test func readsAgainWhenABrowserConnects() {
        let none = CommandBarPanel.connectedKey([])
        var a = BrowserSession(socketPath: "/a")
        let one = CommandBarPanel.connectedKey([a])
        #expect(one != none)
        a.store = TabStore()
        #expect(CommandBarPanel.connectedKey([a]) == one)
        a.acts = ["find"]
        #expect(CommandBarPanel.connectedKey([a]) != one)
        #expect(CommandBarPanel.connectedKey([a, BrowserSession(socketPath: "/b")]) == CommandBarPanel.connectedKey([BrowserSession(socketPath: "/b"), a]))
    }

    /// Every betterlink page the bar offers goes to a page, and a tab's entry id finds the tab again.
    @MainActor @Test func pagesAndTabEntries() {
        for e in BetterlinkPages.entries { #expect(BetterlinkPages.page(e.id) != nil, "\(e.id)") }
        #expect(!BetterlinkPages.entries.contains { $0.id == "setting:log" })
        #expect(BetterlinkPages.page("setting:nope") == nil && BetterlinkPages.page("tab:1") == nil)
    }

    // Where it opens (Nick, 2026-12-10: over the browser window in front, not
    // the middle of the screen). A 1440 x 875 visible area above a 25 pt Dock.
    let screen = CGRect(x: 0, y: 25, width: 1440, height: 875)
    let tallest: CGFloat = 458

    @Test func centersOnTheBrowserWindow() {
        let window = CGRect(x: 800, y: 300, width: 600, height: 500)
        let place = CommandBarPanel.place(over: window, screen: screen, tallest: tallest)
        #expect(place.midX == window.midX)
        // A little below the window's top, as it sat on the whole screen.
        #expect(place.top == window.maxY - window.height * 0.18)
        let frame = CommandBarPanel.frame(width: 560, height: 200, at: place)
        #expect(frame.midX == window.midX)
        #expect(frame.maxY == place.top)
    }

    @Test func withNoWindowItTakesTheMiddleOfTheScreen() {
        let place = CommandBarPanel.place(over: nil, screen: screen, tallest: tallest)
        #expect(place.midX == screen.midX)
        #expect(place.top == screen.maxY - screen.height * 0.18)
    }

    @Test func aWindowPartlyOffTheScreenCentersOnWhatShows() {
        // Half of it past the left edge.
        let window = CGRect(x: -400, y: 200, width: 800, height: 600)
        let place = CommandBarPanel.place(over: window, screen: screen, tallest: tallest)
        #expect(place.midX == 200)
        let frame = CommandBarPanel.frame(width: 560, height: 200, at: place)
        #expect(frame.minX == screen.minX) // moved right to stay on screen
        #expect(frame.width == 560)
    }

    @Test func aWindowLowOnTheScreenLeavesRoomForEveryResult() {
        let window = CGRect(x: 300, y: 25, width: 700, height: 300)
        let place = CommandBarPanel.place(over: window, screen: screen, tallest: tallest)
        let frame = CommandBarPanel.frame(width: 560, height: tallest, at: place)
        #expect(frame.minY >= screen.minY)
        #expect(frame.maxY <= screen.maxY)
    }

    @Test func aWindowOnAnotherScreenFallsBackToThisOne() {
        let window = CGRect(x: 2000, y: 100, width: 800, height: 600)
        let place = CommandBarPanel.place(over: window, screen: screen, tallest: tallest)
        #expect(place == CommandBarPanel.place(over: nil, screen: screen, tallest: tallest))
    }

    @Test func neverWiderThanTheScreen() {
        let narrow = CGRect(x: 0, y: 0, width: 400, height: 800)
        let place = CommandBarPanel.place(over: nil, screen: narrow, tallest: tallest)
        let frame = CommandBarPanel.frame(width: 560, height: 100, at: place)
        #expect(frame.minX == 0 && frame.width == 400)
    }
}
