import Testing
@testable import TabSyncCore

struct UnseenReportingTests {
    @Test func aSidebarJustStuckWaitsOutTheGrace() {
        #expect(UnseenReporting.plan(stuck: [10], lastReport: -.infinity, now: 11) == .init(report: false, lookAgainAt: 10 + UnseenReporting.grace))
    }

    @Test func stuckPastTheGraceReports() {
        #expect(UnseenReporting.plan(stuck: [1, 0], lastReport: -.infinity, now: 5) == .init(report: true, lookAgainAt: 5 + UnseenReporting.again))
    }

    @Test func aReportIsNotWrittenAgainTooSoon() {
        #expect(UnseenReporting.plan(stuck: [0], lastReport: 10, now: 20) == .init(report: false, lookAgainAt: 10 + UnseenReporting.again))
        #expect(UnseenReporting.plan(stuck: [0], lastReport: 10, now: 40).report)
    }

    @Test func nothingStuckDoesNothing() {
        #expect(UnseenReporting.plan(stuck: [], lastReport: -.infinity, now: 5) == .init(report: false, lookAgainAt: nil))
    }
}
