import Foundation

/// When a shown sidebar that says it can't see its window's tabs, while the
/// browser is connected, writes what the pairing saw (`UnseenReport`): once
/// it has said so for `grace`, and again every `again` while it does. Pure,
/// so it is unit tested.
public enum UnseenReporting {
    /// Longer than a word on the focus is waited on (`WindowPairing.patience`).
    public static let grace = 4.0
    /// How often a report is written again.
    public static let again = 30.0

    public struct Plan: Equatable, Sendable {
        /// Whether to write what the pairing saw.
        public var report: Bool
        /// When to look again, if nothing else happens first.
        public var lookAgainAt: Double?
    }

    /// `stuck`: since when each shown sidebar has said it can't see its tabs.
    /// `lastReport`: when a report was last written.
    public static func plan(stuck: [Double], lastReport: Double, now: Double) -> Plan {
        guard let first = stuck.min() else { return Plan(report: false, lookAgainAt: nil) }
        guard now - first >= grace - 1e-9 else { return Plan(report: false, lookAgainAt: first + grace) }
        if now - lastReport >= again - 1e-9 { return Plan(report: true, lookAgainAt: now + again) }
        return Plan(report: false, lookAgainAt: lastReport + again)
    }
}
