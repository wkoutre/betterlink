import Testing
@testable import TabSyncCore

struct UnseenRecoveryTests {
    @Test func aSidebarJustStuckWaitsOutTheGrace() {
        let p = UnseenRecovery.plan(stuck: [(since: 10, sessions: ["a"])], rechecked: [:], lastReport: -.infinity, now: 11)
        #expect(p == .init(recheck: [], report: false, lookAgainAt: 10 + UnseenRecovery.grace))
    }

    @Test func stuckPastTheGraceAsksEachSessionOnceAndReports() {
        let p = UnseenRecovery.plan(stuck: [(since: 0, sessions: ["a", "b"]), (since: 1, sessions: ["b"])],
                                    rechecked: [:], lastReport: -.infinity, now: 5)
        #expect(p.recheck == ["a", "b"])
        #expect(p.report)
        #expect(p.lookAgainAt == 5 + UnseenRecovery.again)
    }

    @Test func aSessionAskedRecentlyIsNotAskedAgainYet() {
        let p = UnseenRecovery.plan(stuck: [(since: 0, sessions: ["a"])], rechecked: ["a": 10], lastReport: 10, now: 20)
        #expect(p == .init(recheck: [], report: false, lookAgainAt: 10 + UnseenRecovery.again))
        let q = UnseenRecovery.plan(stuck: [(since: 0, sessions: ["a"])], rechecked: ["a": 10], lastReport: 10, now: 40)
        #expect(q.recheck == ["a"])
        #expect(q.report)
    }

    @Test func nothingStuckDoesNothing() {
        #expect(UnseenRecovery.plan(stuck: [], rechecked: [:], lastReport: -.infinity, now: 5) == .init(recheck: [], report: false, lookAgainAt: nil))
    }
}
