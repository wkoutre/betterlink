import Foundation

/// Finding an open tab by typing, across every connected browser and profile:
/// the Command Bar's tabs and `betterlink tabs find`.
///
/// Every word typed must match the tab's title or address (`FuzzyMatch`), in
/// any order and case. Better matches come first; ties keep the order the tabs
/// were given in (browser by browser, window by window, left to right).
public enum TabSearch {
    /// One open tab in one connected browser profile.
    public struct Item: Equatable, Sendable {
        public var socketPath: String
        public var tab: Tab
        /// In a private window: found like any other, never remembered.
        public var incognito: Bool
        public init(socketPath: String, tab: Tab, incognito: Bool = false) {
            self.socketPath = socketPath; self.tab = tab; self.incognito = incognito
        }
    }

    /// Every tab of every session, in the order the search keeps for ties.
    public static func items(_ sessions: [BrowserSession]) -> [Item] {
        sessions.flatMap { s in s.store.orderedWindows.flatMap { w in w.tabs.map { Item(socketPath: s.socketPath, tab: $0, incognito: w.window.incognito) } } }
    }

    /// The tabs matching `query`, best first, at most `limit`. An empty query
    /// matches nothing: the panel shows nothing until something is typed.
    public static func find(_ query: String, in items: [Item], limit: Int = 50) -> [Item] {
        let words = FuzzyMatch.words(query)
        guard !words.isEmpty else { return [] }
        var scored: [(score: Double, at: Int, item: Item)] = []
        for (i, item) in items.enumerated() {
            guard let hit = FuzzyMatch.match(words, title: item.tab.title, detail: shown(item.tab.url)) else { continue }
            scored.append((hit.score, i, item))
        }
        return scored.sorted { $0.score != $1.score ? $0.score > $1.score : $0.at < $1.at }.prefix(limit).map(\.item)
    }

    /// An address as a person reads it: no scheme, no "www.".
    public static func shown(_ url: String) -> String {
        var s = Substring(url)
        if let r = s.range(of: "://") { s = s[r.upperBound...] }
        if s.lowercased().hasPrefix("www.") { s = s.dropFirst(4) }
        return String(s)
    }
}
