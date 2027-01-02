import Testing
@testable import BetterlinkCore

/// A browser that misses a call is waited for and looked at again, without
/// needing an event of its own (`BrowserReach`, issue 202).
struct BrowserReachTests {
    /// The bug: one slow answer parked an idle browser behind another app for
    /// good, since it sends no events.
    @Test func anIdleBrowserThatMissedACallIsLookedAtOnceItAnswers() {
        var r = BrowserReach()
        #expect(r.missed() == true)
        #expect(r.isStalled)
        #expect(r.answered(true, after: 2.5) == .look)
        #expect(!r.isStalled)
    }

    /// Several calls miss in a row: one ask waits, not one for each.
    @Test func oneAskIsOutAtATime() {
        var r = BrowserReach()
        #expect(r.missed() == true)
        #expect(r.missed() == false)
        #expect(r.answered(true, after: 1) == .look)
        #expect(r.missed() == true)
    }

    /// An event came first: it was looked at then, so the late answer changes nothing.
    @Test func anAnswerAfterAnEventIsNotASecondLook() {
        var r = BrowserReach()
        _ = r.missed()
        #expect(r.heard() == true)
        #expect(r.heard() == false)
        #expect(r.answered(true, after: 3) == .rest)
    }

    /// Missed again while the first ask is out: that ask's answer counts.
    @Test func missedAgainAfterAnEventIsStillWaitedFor() {
        var r = BrowserReach()
        _ = r.missed()
        _ = r.heard()
        #expect(r.missed() == false)
        #expect(r.answered(true, after: 3) == .look)
    }

    /// A browser hung for an hour is waited for the whole time.
    @Test func aHungBrowserIsWaitedForHoweverLong() {
        var r = BrowserReach()
        _ = r.missed()
        for _ in 0..<60 { #expect(r.answered(false, after: BrowserReach.patience) == .ask(after: 0)) }
        #expect(r.answered(true, after: 12) == .look)
    }

    /// Still launching it refuses at once: a few more asks, then silence
    /// until something says it is there.
    @Test func oneThatRefusesAtOnceIsAskedAFewTimesThenLeftUntilItIsThere() {
        var r = BrowserReach()
        _ = r.missed()
        for _ in 0..<BrowserReach.limit { #expect(r.answered(false, after: 0) == .ask(after: 1)) }
        #expect(r.answered(false, after: 0) == .rest)
        r.renew()
        #expect(r.missed() == true)
        #expect(r.answered(true, after: 0) == .look)
    }

    /// One that answers the ask and misses every look can't keep the main
    /// thread waiting for ever.
    @Test func looksThatKeepMissingEnd() {
        var r = BrowserReach()
        var looks = 0
        while r.missed(), r.answered(true, after: 0.5) == .look, looks < 100 { looks += 1 }
        #expect(looks == BrowserReach.limit)
        // Its next event looks again.
        #expect(r.heard() == true)
    }
}
