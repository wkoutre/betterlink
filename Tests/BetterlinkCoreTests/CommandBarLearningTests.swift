import Foundation
import Testing
@testable import BetterlinkCore

/// Learned ranking, as Traveler's learn.js does it.
struct CommandBarLearningTests {
    typealias L = CommandBarLearning
    typealias E = CommandBar.Entry
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    func results(_ ids: [String]) -> [CommandBar.Result] {
        ids.enumerated().map { i, id in CommandBar.Result(entry: E(id: id, kind: .action, title: id), positions: [], score: Double(100 - i)) }
    }

    @Test func onePickBoostsButTheBestMatchKeepsFirst() {
        let store = L.record(L.Store(), query: "re", key: "tab.reopen", now: now)
        #expect(L.arrange(results(["tab.reload", "x", "tab.reopen"]), store, query: "re", now: now).map(\.entry.id) == ["tab.reload", "tab.reopen", "x"])
    }

    @Test func twoPicksPromoteAboveTheBestMatch() {
        var store = L.record(L.Store(), query: "re", key: "tab.reopen", now: now)
        store = L.record(store, query: "re", key: "tab.reopen", now: now)
        #expect(L.arrange(results(["tab.reload", "x", "tab.reopen"]), store, query: "re", now: now).first?.entry.id == "tab.reopen")
        // Shared, in part, with text that continues it: 2 picks x 2/3 is past promotion.
        #expect(L.arrange(results(["tab.reload", "tab.reopen"]), store, query: "reo", now: now).first?.entry.id == "tab.reopen")
        // 2 x 1/2 is not: the best match keeps first place.
        #expect(L.arrange(results(["tab.reload", "tab.reopen"]), store, query: "r", now: now).first?.entry.id == "tab.reload")
    }

    @Test func aChangedHabitWinsAfterTwoPicks() {
        var store = L.Store()
        for _ in 0..<5 { store = L.record(store, query: "re", key: "a", now: now) }
        store = L.record(store, query: "re", key: "b", now: now)
        store = L.record(store, query: "re", key: "b", now: now)
        #expect(L.arrange(results(["a", "b"]), store, query: "re", now: now).first?.entry.id == "b")
    }

    @Test func weightsHalveEveryThirtyDays() {
        let store = L.record(L.Store(), query: "x", key: "k", now: now)
        #expect(abs(L.decayed(store.q["x"]!["k"]!, now.timeIntervalSince1970 + L.halfLife) - 0.5) < 1e-9)
    }

    @Test func whatCantBeLearnedIsntAndTheStoreSurvivesBadData() {
        #expect(L.record(L.Store(), query: "  ", key: "k", now: now).isEmpty)
        #expect(L.record(L.Store(), query: "x", key: nil, now: now).isEmpty)
        #expect(L.clean(Data("{\"v\":3,\"q\":{}}".utf8)).isEmpty)
        #expect(L.clean(Data("nonsense".utf8)).isEmpty)
        let saved = try! JSONEncoder().encode(L.record(L.Store(), query: "x", key: "k", now: now))
        #expect(L.clean(saved).q["x"]?["k"]?.weight == 1)
        // Before 1.0.74 private tabs' addresses were learned too, unmarked: every old address goes.
        let old = Data(#"{"v":1,"q":{"gift":{"url:https://gift.example/":{"weight":1,"at":0},"tab.pin":{"weight":1,"at":0}}}}"#.utf8)
        #expect(L.clean(old).q["gift"].map { Array($0.keys) } == ["tab.pin"])
        let page = try! JSONEncoder().encode(L.record(L.Store(), query: "x", key: "url:https://a/", now: now))
        #expect(L.clean(page).q["x"]?["url:https://a/"]?.weight == 1)
    }

    @Test func aPageIsLearnedByItsAddressAChoiceNever() {
        #expect(E(id: "t", kind: .tab, title: "", url: "https://a/").learnKey == "url:https://a/")
        // docs/tabs-privacy.md: betterlink never remembers a private window's tabs.
        #expect(E(id: "t", kind: .tab, title: "", url: "https://a/", incognito: true).learnKey == nil)
        #expect(E(id: "h", kind: .history, title: "", url: "https://a/").learnKey == "url:https://a/")
        #expect(E(id: "do:x", kind: .action, title: "").learnKey == nil)
        #expect(E(id: "search", kind: .search, title: "").learnKey == nil)
        #expect(E(id: "page:chrome://extensions/", kind: .browserPage, title: "").learnKey == "page:chrome://extensions/")
    }

    @Test func atMostFiveHundredPairs() {
        var store = L.Store()
        for i in 0..<520 { store = L.record(store, query: "q\(i)", key: "k", now: now) }
        #expect(store.q.values.map(\.count).reduce(0, +) == L.maxEntries)
        #expect(store.q["q519"] != nil)
    }
}
