import CoreGraphics
import Testing
@testable import TabSyncCore

struct SidebarSlideTests {
    /// The sidebar's inner edge opens from its outer edge by its width.
    @Test func theInnerEdgeOpensFromTheOuterEdge() {
        for p in stride(from: 0.0, through: 1.0, by: 0.125) {
            #expect(SidebarSlide.innerEdge(outerEdge: 1028, width: 280, side: .right, progress: p) == 1028 - 280 * CGFloat(p))
            #expect(SidebarSlide.innerEdge(outerEdge: 1028, width: 280, side: .left, progress: p) == 1028 + 280 * CGFloat(p))
        }
        #expect(SidebarSlide.innerEdge(outerEdge: 0, width: 280, side: .left, progress: 2) == 280)
    }

    @Test func aSlideEasesFromZeroToOne() {
        var s = SidebarSlide(shown: false)
        s.show(at: 0, reduceMotion: false)
        #expect(s.progress(at: 0) == 0)
        #expect(s.progress(at: SidebarSlide.duration / 2) == 0.5)
        #expect(s.progress(at: SidebarSlide.duration) == 1)
        s.settle(at: SidebarSlide.duration)
        #expect(s.phase == .shown)
    }

    /// A hide's browser frames are aimed `lead` ahead of the slide, so the
    /// browser, a refresh or two late, lands where the sidebar is. A show's
    /// are not: a browser ahead of the sidebar opens a gap between them
    /// (60-90 pt, MAC-MINI-16, 2026-12-10).
    @Test func aHidesBrowserIsAimedAheadAndAShowsIsNot() {
        let lead = 0.03
        var hide = SidebarSlide(shown: true)
        hide.hide(at: 0, reduceMotion: false)
        let t = SidebarSlide.duration * 0.4
        #expect(hide.browserProgress(at: t, lead: lead) == hide.progress(at: t + lead))
        #expect(hide.browserProgress(at: t, lead: lead) < hide.progress(at: t))
        // Never past where the slide ends.
        #expect(hide.browserProgress(at: SidebarSlide.duration - 0.001, lead: lead) == 0)

        var show = SidebarSlide(shown: false)
        show.show(at: 0, reduceMotion: false)
        #expect(show.browserProgress(at: t, lead: lead) == show.progress(at: t))

        // Turned back mid-hide, the show isn't aimed ahead.
        hide.show(at: t, reduceMotion: false)
        #expect(hide.browserProgress(at: t + 0.01, lead: lead) == hide.progress(at: t + 0.01))
    }

    /// The lead is measured on the window's own frames: the median time from
    /// a frame's calls to its being seen, and half the median time between
    /// two frames seen. Accessibility on MAC-MINI-16 at 60 Hz (about 20 ms
    /// each) gives 30 ms, where 33 had been tuned by hand.
    @Test func theLeadIsTheFramesLatencyAndHalfTheirCadence() {
        var f = FrameTimes()
        #expect(f.lead == 0)
        f.took([(0.000, 0.020), (0.020, 0.040), (0.040, 0.061), (0.061, 0.080)])
        #expect(abs(f.lead - (0.020 + 0.020 / 2)) < 0.0015)
        // One frame alone: its latency, no cadence yet.
        var one = FrameTimes()
        one.took([(1.0, 1.025)])
        #expect(abs(one.lead - 0.025) < 1e-9)
        // Only the most recent frames count: a slower browser later is followed.
        for k in 0..<20 { f.took([(Double(k), Double(k) + 0.040), (Double(k) + 0.040, Double(k) + 0.080)]) }
        #expect(abs(f.lead - (0.040 + 0.040 / 2)) < 1e-9)
    }

    @Test func interruptingTurnsBackFromWhereItIs() {
        var s = SidebarSlide(shown: true)
        s.hide(at: 0, reduceMotion: false)
        let t = SidebarSlide.duration * 0.3
        let here = s.progress(at: t)
        s.show(at: t, reduceMotion: false)
        #expect(s.phase == .showing)
        #expect(abs(s.progress(at: t) - here) < 1e-9)          // no jump
        #expect(s.progress(at: t + SidebarSlide.duration) == 1)
    }

    @Test func reduceMotionIsImmediate() {
        var s = SidebarSlide(shown: true)
        s.hide(at: 0, reduceMotion: true)
        #expect(s.phase == .hidden && s.progress(at: 0) == 0)
    }

    /// Not leading (a hide), the sidebar's revealed edge is the window's real
    /// edge: a browser slow to resize is waited for, never run ahead of.
    @Test func theSeamWaitsForASlowBrowser() {
        // Left: the window's edge goes 0...280. Right: 1028...748.
        #expect(SidebarSlide.seam(windowEdge: 280, innerEdge: 100, hiddenEdge: 0, side: .left) == 280)   // hiding, not widened yet
        #expect(SidebarSlide.seam(windowEdge: 0, innerEdge: 150, hiddenEdge: 0, side: .left) == 0)       // showing, not narrowed yet
        #expect(SidebarSlide.seam(windowEdge: 748, innerEdge: 900, hiddenEdge: 1028, side: .right) == 748)
        #expect(SidebarSlide.seam(windowEdge: 1028, innerEdge: 880, hiddenEdge: 1028, side: .right) == 1028)
        #expect(SidebarSlide.seam(windowEdge: 140, innerEdge: 140, hiddenEdge: 0, side: .left) == 140)   // in step
    }

    /// Leading a show, the sidebar goes on with the slide over a window late
    /// to narrow, and follows a window that is ahead of it.
    @Test func aLeadingShowGoesOnOverALateWindow() {
        #expect(SidebarSlide.seam(windowEdge: 0, innerEdge: 150, hiddenEdge: 0, side: .left, leads: true) == 150)     // late: over it
        #expect(SidebarSlide.seam(windowEdge: 200, innerEdge: 150, hiddenEdge: 0, side: .left, leads: true) == 200)   // ahead: its edge
        #expect(SidebarSlide.seam(windowEdge: 1028, innerEdge: 900, hiddenEdge: 1028, side: .right, leads: true) == 900)
        #expect(SidebarSlide.seam(windowEdge: 850, innerEdge: 900, hiddenEdge: 1028, side: .right, leads: true) == 850)
        // A window that stops at its full width short of the sidebar's: the sidebar goes on alone.
        #expect(SidebarSlide.seam(windowEdge: 100, innerEdge: 40, hiddenEdge: 100, side: .left, leads: true) == 40)
        #expect(SidebarSlide.seam(windowEdge: 928, innerEdge: 990, hiddenEdge: 928, side: .right, leads: true) == 990)
    }

    /// A show leads only a window seen to follow it: a browser late, busy or
    /// hung (CI guard, PR #125: the panel over a late browser's content for
    /// 2 s) is never covered, one that stops is followed again within
    /// `leadHold`, and none is led past the slide's end and `leadHold`.
    @Test func aShowLeadsOnlyAWindowThatFollows() {
        let h = SidebarSlide.leadHold
        #expect(!SidebarSlide.leads(showing: true, now: 0.1, windowMoved: nil, slideEnds: 0.132))       // not moved yet
        #expect(SidebarSlide.leads(showing: true, now: 0.1, windowMoved: 0.05, slideEnds: 0.132))
        #expect(!SidebarSlide.leads(showing: true, now: 0.1 + h + 0.01, windowMoved: 0.1, slideEnds: 0.132)) // stopped
        #expect(!SidebarSlide.leads(showing: true, now: 0.132 + h + 0.01, windowMoved: 0.3, slideEnds: 0.132)) // past the slide
        #expect(!SidebarSlide.leads(showing: false, now: 0.1, windowMoved: 0.05, slideEnds: 0.132))      // a hide
        var s = SidebarSlide(shown: false)
        s.show(at: 1, reduceMotion: false)
        #expect(abs(s.ends - (1 + SidebarSlide.duration)) < 1e-9)
    }

    /// A window that lent less than the sidebar's width stops at its full
    /// width; past that edge the sidebar goes on alone.
    @Test func pastTheWindowsFullWidthTheSidebarGoesOnAlone() {
        #expect(SidebarSlide.seam(windowEdge: 100, innerEdge: 40, hiddenEdge: 100, side: .left) == 40)
        #expect(SidebarSlide.seam(windowEdge: 928, innerEdge: 990, hiddenEdge: 928, side: .right) == 990)
        // Not there yet: the sidebar still waits for it.
        #expect(SidebarSlide.seam(windowEdge: 180, innerEdge: 40, hiddenEdge: 100, side: .left) == 180)
        #expect(SidebarSlide.seam(windowEdge: 860, innerEdge: 990, hiddenEdge: 928, side: .right) == 860)
    }
}
