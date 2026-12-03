import Testing
@testable import TabSyncCore

@Suite struct TabNamesTests {
    @Test func aNameShowsOnlyInItsRun() {
        var n = TabNames()
        let named = n.set("Prod dashboard", tab: 7, profile: "p", pid: 100)
        #expect(named)
        #expect(n.name(7, profile: "p", pid: 100) == "Prod dashboard")
        // The browser restarted: tab 7 is another page now.
        #expect(n.name(7, profile: "p", pid: 200) == nil)
        #expect(n.name(7, profile: "other", pid: 100) == nil)
    }

    @Test func anEmptyNameTakesTheNameAway() {
        var n = TabNames()
        n.set("A", tab: 1, profile: "p", pid: 1)
        let cleared = n.set("   ", tab: 1, profile: "p", pid: 1)
        #expect(cleared)
        #expect(n.name(1, profile: "p", pid: 1) == nil)
        #expect(n.runs.isEmpty)
        let again = n.set(nil, tab: 1, profile: "p", pid: 1)
        #expect(!again)
    }

    @Test func namesAreOneTrimmedLineAndCut() {
        #expect(TabNames.clean("  Two\nlines \n") == "Two lines")
        #expect(TabNames.clean(String(repeating: "x", count: 500))?.count == TabNames.maxLength)
        #expect(TabNames.clean("") == nil)
    }

    @Test func settleForgetsClosedTabsAndEarlierRuns() {
        var n = TabNames()
        n.set("A", tab: 1, profile: "p", pid: 1)
        n.set("B", tab: 2, profile: "p", pid: 1)
        n.set("C", tab: 3, profile: "q", pid: 5)
        n.set("D", tab: 4, profile: "away", pid: 9)
        let forgot = n.settle([.init(profile: "p", pid: 1, tabs: [1, 99]), .init(profile: "q", pid: 6, tabs: [3])])
        #expect(forgot)
        #expect(n.name(1, profile: "p", pid: 1) == "A")
        #expect(n.name(2, profile: "p", pid: 1) == nil)
        // q's browser restarted: its tab 3 is a new tab.
        #expect(n.runs["q"] == nil)
        // Not connected: kept.
        #expect(n.name(4, profile: "away", pid: 9) == "D")
        let more = n.settle([.init(profile: "p", pid: 1, tabs: [1])])
        #expect(!more)
    }

    @Test func aNameInANewRunStartsAfresh() {
        var n = TabNames()
        n.set("Old", tab: 1, profile: "p", pid: 1)
        n.set("New", tab: 2, profile: "p", pid: 2)
        #expect(n.runs["p"]?.names == [2: "New"])
    }

    @Test func storedRoundTrips() {
        var n = TabNames()
        n.set("A", tab: 1, profile: "p", pid: 1)
        n.set("B", tab: 12, profile: "q", pid: 3)
        #expect(TabNames(stored: n.stored) == n)
        #expect(TabNames(stored: ["bad": 1, "p": ["pid": "x"]]).runs.isEmpty)
    }

    @Test func profileFallsBackToTheConnection() {
        #expect(TabNames.profile(instance: "abc", session: "/tmp/s") == "abc")
        #expect(TabNames.profile(instance: "", session: "/tmp/s") == "/tmp/s")
        #expect(TabNames.profile(instance: nil, session: "/tmp/s") == "/tmp/s")
    }
}
