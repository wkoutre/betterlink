import Foundation

/// The Command Bar's learned ranking: which result was picked for which
/// typed words, so the result you usually want comes first. A port of
/// Traveler's (extension/src/learn.js), kept on this Mac only (never synced:
/// it changes with every pick).
///
/// The model, in the order it is applied:
/// - weight: every pick adds 1 to that (typed text, result) pair. A weight
///   halves every `halfLife` and never exceeds `cap`.
/// - rivals: a pick halves the other results learned for the same text, so a
///   changed habit wins after two picks however old the previous one.
/// - sharing: a pair counts in part for text that is a prefix of the learned
///   text or continues it, by the share of characters in common.
/// - promotion: a result whose weight for the typed text reaches `promote`
///   goes above every result that has not. One pick is below it; two are above.
/// - exactness: among promoted results, one that reached `promote` on exactly
///   the typed text leads one that got there through sharing.
/// - boost: below that, weight only adds to the text score, and the best text
///   match keeps first place, so a single pick cannot take it.
/// - prior: overall use of a result, whatever was typed, adds a small bonus.
public enum CommandBarLearning {
    static let day: Double = 24 * 60 * 60
    public static let halfLife = 30 * day
    public static let promote = 1.2
    public static let cap = 6.0
    public static let rival = 0.5
    public static let boost = 45.0
    public static let prior = 10.0
    public static let floor = 0.05
    public static let maxEntries = 500
    public static let maxQuery = 64

    /// One learned pair: its weight and when it was last brought up to date (seconds since 1970).
    public struct Pick: Codable, Equatable, Sendable {
        public var weight: Double
        public var at: Double
    }

    /// Typed text -> result key -> its pick.
    public struct Store: Codable, Equatable, Sendable {
        public var v = 2
        public var q: [String: [String: Pick]] = [:]
        public init() {}
        public var isEmpty: Bool { q.isEmpty }
    }

    /// A saved store, with anything malformed dropped.
    public static func clean(_ data: Data?) -> Store {
        guard let data, let s = try? JSONDecoder().decode(Store.self, from: data), s.v == 1 || s.v == 2 else { return Store() }
        var out = Store()
        for (text, picks) in s.q {
            // Version 1 also learned the addresses of tabs in private windows,
            // unmarked, so none of its addresses are kept.
            let kept = picks.filter { (s.v == 2 || !$0.key.hasPrefix("url:")) && $0.value.weight.isFinite && $0.value.at.isFinite && $0.value.weight > 0 }
                .mapValues { Pick(weight: min($0.weight, cap), at: $0.at) }
            if !kept.isEmpty { out.q[text] = kept }
        }
        return out
    }

    public static func normalize(_ query: String) -> String {
        String(query.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(maxQuery))
    }

    static func decayed(_ p: Pick, _ now: Double) -> Double {
        p.weight * pow(2, -max(0, now - p.at) / halfLife)
    }

    /// The store with a pick added. A pick that can't be learned (no text,
    /// no key) leaves it as it was.
    public static func record(_ store: Store, query: String, key: String?, now: Date = Date()) -> Store {
        let typed = normalize(query)
        guard !typed.isEmpty, let key else { return store }
        let t = now.timeIntervalSince1970
        var q: [String: [String: Pick]] = [:]
        for (text, picks) in store.q {
            var kept: [String: Pick] = [:]
            for (k, p) in picks {
                var w = decayed(p, t)
                if text == typed && k != key { w *= rival }
                if w >= floor { kept[k] = Pick(weight: w, at: t) }
            }
            if !kept.isEmpty { q[text] = kept }
        }
        let before = q[typed]?[key]?.weight ?? 0
        q[typed, default: [:]][key] = Pick(weight: min(cap, before + 1), at: t)
        var out = Store()
        out.q = trim(q, typed: typed, key: key)
        return out
    }

    /// At most `maxEntries` pairs: the lightest go, never the pick just made.
    static func trim(_ q: [String: [String: Pick]], typed: String, key: String) -> [String: [String: Pick]] {
        var all: [(text: String, key: String, weight: Double)] = []
        for (text, picks) in q { for (k, p) in picks where !(text == typed && k == key) { all.append((text, k, p.weight)) } }
        let excess = all.count + 1 - maxEntries
        guard excess > 0 else { return q }
        var out = q
        for drop in all.sorted(by: { $0.weight < $1.weight }).prefix(excess) {
            out[drop.text]?[drop.key] = nil
            if out[drop.text]?.isEmpty == true { out[drop.text] = nil }
        }
        return out
    }

    static func shared(_ typed: String, _ learned: String) -> Double {
        if typed == learned { return 1 }
        if learned.hasPrefix(typed) { return Double(typed.count) / Double(learned.count) }
        if typed.hasPrefix(learned) { return Double(learned.count) / Double(typed.count) }
        return 0
    }

    /// Reorders ranked results by what was learned (see the type's notes).
    public static func arrange(_ results: [CommandBar.Result], _ store: Store, query: String, now: Date = Date()) -> [CommandBar.Result] {
        guard !results.isEmpty, !store.isEmpty else { return results }
        let typed = normalize(query), t = now.timeIntervalSince1970
        var exact: [String: Double] = [:], direct: [String: Double] = [:], overall: [String: Double] = [:]
        for (text, picks) in store.q {
            let share = typed.isEmpty ? 0 : shared(typed, text)
            for (k, p) in picks {
                let w = decayed(p, t)
                overall[k, default: 0] += w
                if share > 0 { direct[k, default: 0] += share * w }
                if share == 1 { exact[k] = w }
            }
        }
        var anchor = 0
        for (i, r) in results.enumerated() where r.score > results[anchor].score { anchor = i }
        struct Scored { var r: CommandBar.Result; var index: Int; var tier: Int; var lead: Double; var boosted: Double }
        let scored = results.enumerated().map { i, r -> Scored in
            let key = r.entry.learnKey
            let weight = key.flatMap { direct[$0] } ?? 0
            let own = key.flatMap { exact[$0] } ?? 0
            let use = key.flatMap { overall[$0] } ?? 0
            return Scored(r: r, index: i, tier: own >= promote ? 2 : weight >= promote ? 1 : 0,
                          lead: own >= promote ? own : weight,
                          boosted: r.score + boost * min(weight, promote) / promote + prior * min(use, cap) / cap)
        }
        return scored.sorted { a, b in
            if a.tier != b.tier { return a.tier > b.tier }
            if a.tier > 0, a.lead != b.lead { return a.lead > b.lead }
            if a.tier == 0, a.index == anchor || b.index == anchor { return a.index == anchor }
            return a.boosted != b.boosted ? a.boosted > b.boosted : a.index < b.index
        }.map(\.r)
    }
}
