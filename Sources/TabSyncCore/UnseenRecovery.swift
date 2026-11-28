import Foundation

/// What to do about shown sidebars that say they can't see their window's
/// tabs while the browser is connected. Restarting betterlink put such a
/// sidebar right (Nick on 0.3.47, macOS 27, Dia with two profiles): its
/// first snapshot of every session brought where each window is and which
/// has the focus anew. So a sidebar stuck for `grace` asks its browser's
/// sessions for the same, and again every `again` while it stays stuck.
/// Pure, so it is unit tested.
public enum UnseenRecovery {
    /// Longer than a word on the focus is waited on (`WindowPairing.patience`).
    public static let grace = 4.0
    /// How often a session is asked again, and a report written again.
    public static let again = 30.0

    public struct Plan: Equatable, Sendable {
        /// The sessions to ask for a fresh list now.
        public var recheck: [String]
        /// Whether to write what the pairing saw.
        public var report: Bool
        /// When to look again, if nothing else happens first.
        public var lookAgainAt: Double?
    }

    /// `stuck`: each shown sidebar that can't see its tabs, since when, and
    /// the sessions its window can belong to. `rechecked`: when each session
    /// was last asked. `lastReport`: when a report was last written.
    public static func plan(stuck: [(since: Double, sessions: [String])], rechecked: [String: Double],
                            lastReport: Double, now: Double) -> Plan {
        var recheck: [String] = []
        var asked = rechecked
        var next: Double?
        func later(_ t: Double) { next = min(next ?? .infinity, t) }
        var due = false
        for s in stuck {
            guard now - s.since >= grace - 1e-9 else { later(s.since + grace); continue }
            due = true
            for id in s.sessions {
                if let at = asked[id], now - at < again - 1e-9 { later(at + again); continue }
                if !recheck.contains(id) { recheck.append(id) }
                asked[id] = now
                later(now + again)
            }
        }
        let report = due && now - lastReport >= again - 1e-9
        return Plan(recheck: recheck, report: report, lookAgainAt: next)
    }
}
