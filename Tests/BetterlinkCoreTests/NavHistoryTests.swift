import Testing
@testable import BetterlinkCore

/// The window's Back and Forward (⌘[ / ⌘], mouse side buttons, swipes).
struct NavHistoryTests {
    @Test func backAndForwardRetraceThePlacesVisited() {
        var h = NavHistory("rules")
        #expect(!h.canGoBack && !h.canGoForward)
        h.go(to: "rules/Chrome")
        h.go(to: "sidebar")
        let moved1 = h.goBack()
        #expect(moved1 && h.current == "rules/Chrome")
        let moved2 = h.goBack()
        #expect(moved2 && h.current == "rules")
        let moved3 = h.goBack()
        #expect(!moved3 && h.current == "rules")
        let moved4 = h.goForward()
        #expect(moved4 && h.current == "rules/Chrome")
        let moved5 = h.goForward()
        #expect(moved5 && h.current == "sidebar")
        let moved6 = h.goForward()
        #expect(!moved6)
    }

    @Test func goingSomewhereNewClearsForward() {
        var h = NavHistory("rules")
        h.go(to: "profiles")
        h.goBack()
        h.go(to: "sync")
        #expect(!h.canGoForward)
        #expect(h.backList == ["rules"])
    }

    @Test func goingWhereTheWindowIsRecordsNothing() {
        var h = NavHistory("rules")
        h.go(to: "rules")
        #expect(!h.canGoBack)
    }

    /// The page's own back chevron after drilling in is the same as Back, so
    /// Forward returns to the profile.
    @Test func pageBackButtonIsBackWhenItLeadsWhereBackWould() {
        var h = NavHistory("rules")
        h.go(to: "rules/Chrome")
        h.goUp(to: "rules")
        #expect(h.current == "rules" && h.forwardList == ["rules/Chrome"])
        // Opened straight on a profile (from elsewhere), the chevron is a new place.
        var opened = NavHistory("sidebar")
        opened.go(to: "rules/Chrome")
        opened.goUp(to: "rules")
        #expect(opened.backList == ["sidebar", "rules/Chrome"] && !opened.canGoForward)
    }

    @Test func backKeepsTheLimit() {
        var h = NavHistory(0)
        for i in 1...(NavHistory<Int>.limit + 10) { h.go(to: i) }
        #expect(h.backList.count == NavHistory<Int>.limit)
        #expect(h.backList.first == 10)
    }

    /// A profile whose last rule went away has no page: Back and Forward skip
    /// it, and the window on it moves to Link Rules.
    @Test func placesThatAreGoneAreDropped() {
        var h = NavHistory("rules")
        h.go(to: "rules/Chrome")
        h.go(to: "rules")
        h.go(to: "rules/Brave")
        h.goBack()
        h.removeAll(where: { $0 == "rules/Chrome" || $0 == "rules/Brave" }, fallback: "rules")
        #expect(h.current == "rules")
        #expect(h.backList.isEmpty && h.forwardList.isEmpty)

        var g = NavHistory("sync")
        g.go(to: "rules/Chrome")
        g.go(to: "about")
        g.removeAll(where: { $0 == "rules/Chrome" }, fallback: "rules")
        #expect(g.current == "about" && g.backList == ["sync"])
    }

    @Test func inputDirections() {
        #expect(NavDirection.mouseButton(3) == .back)
        #expect(NavDirection.mouseButton(4) == .forward)
        #expect(NavDirection.mouseButton(2) == nil)
        #expect(NavDirection.swipe(deltaX: 1) == .back)
        #expect(NavDirection.swipe(deltaX: -1) == .forward)
        #expect(NavDirection.swipe(deltaX: 0) == nil)
        #expect(NavDirection.scrollSwipe(deltaX: 6, deltaY: 1) == .back)
        #expect(NavDirection.scrollSwipe(deltaX: -6, deltaY: 2) == .forward)
        // Mostly up or down is scrolling the page.
        #expect(NavDirection.scrollSwipe(deltaX: 2, deltaY: 6) == nil)
    }
}
