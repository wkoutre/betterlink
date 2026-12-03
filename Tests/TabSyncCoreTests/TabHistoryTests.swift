import Testing
@testable import TabSyncCore

struct TabHistoryTests {
    private func history(_ ids: [Int]) -> TabHistory {
        var h = TabHistory()
        for id in ids { h.visited(id) }
        return h
    }

    @Test func previousAndNextStepThroughTheTabsInFront() {
        var h = history([1, 2, 3])
        let open: Set = [1, 2, 3]
        #expect(h.back(open: open) == 2)
        h.visited(2) // the browser says 2 is in front now: no new entry
        #expect(h.back(open: open) == 1)
        #expect(h.back(open: open) == nil)
        #expect(h.forward(open: open) == 2)
        #expect(h.forward(open: open) == 3)
        #expect(h.forward(open: open) == nil)
    }

    @Test func anotherTabAfterGoingBackDropsWhatWasAhead() {
        var h = history([1, 2, 3])
        _ = h.back(open: [1, 2, 3])
        h.visited(2)
        h.visited(4)
        #expect(h.tabs == [1, 2, 4])
        #expect(h.forward(open: [1, 2, 3, 4]) == nil)
        #expect(h.back(open: [1, 2, 3, 4]) == 2)
    }

    @Test func closedTabsAreSkipped() {
        var h = history([1, 2, 3])
        #expect(h.back(open: [1, 3]) == 1)
        #expect(h.forward(open: [1, 3]) == 3)
    }

    @Test func aTabVisitedAgainMovesToTheEnd() {
        #expect(history([1, 2, 1]).tabs == [2, 1])
        #expect(history([1, 1, 1]).tabs == [1])
    }

    @Test func keepsTheLatestTwenty() {
        let h = history(Array(1...25))
        #expect(h.tabs == Array(6...25))
        #expect(h.at == 19)
    }
}
