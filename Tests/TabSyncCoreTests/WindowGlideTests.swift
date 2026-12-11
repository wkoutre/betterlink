import CoreGraphics
import Testing
@testable import TabSyncCore

/// The browser moved with the slide, frame by frame, its far edge kept.
/// Each test plays a browser whose sets land at once (or late, or animated).
@Suite struct WindowGlideTests {
    private let closed = CGRect(x: 0, y: 0, width: 2056, height: 1290)
    private let leftOpen = CGRect(x: 280, y: 0, width: 1776, height: 1290)
    private let rightOpen = CGRect(x: 0, y: 0, width: 1776, height: 1290)

    /// A window that takes each call at once (down to `least` wide; while it
    /// is wholly on screen, never wider than reaches `right`, as Chromium),
    /// ticked 120 times a second for the slide's eased 0.132 s.
    /// A frame every tick but the first and last few: 20 of the 0.22 s
    /// slide's 26 ticks, 12 of the 0.132 s slide's 15.
    private let manyFrames = Int(SidebarSlide.duration * 120) - 3

    private struct Run {
        var frames: [CGRect] = []
        /// The window after every call: live, the window server can show any
        /// one of them alone for a refresh.
        var states: [CGRect] = []
        var callsPerTick: [Int] = []
        var calls: [WindowSteps.Call] = []
        var glide: WindowGlide
        var window: CGRect
    }

    private func run(_ g: WindowGlide, from start: CGRect, showing: Bool, least: CGFloat = 1, lateBy: Double = 0, animation: Double = 0) -> Run {
        var r = Run(glide: g, window: start)
        var queue: [(at: Double, call: WindowSteps.Call)] = []
        var slide = SidebarSlide(shown: !showing)
        if showing { slide.show(at: 0, reduceMotion: false) } else { slide.hide(at: 0, reduceMotion: false) }
        var t = 0.0
        func apply(_ c: WindowSteps.Call, to w: inout CGRect) {
            switch c {
            case .size(let f):
                let room = w.maxX > (g.right ?? .infinity) + 0.5 ? CGFloat.infinity : (g.right ?? .infinity) - w.minX
                w.size.width = max(least, min(f.width, room))
            case .position(let f): w.origin.x = f.minX
            }
        }
        while !r.glide.done, t < 3 {
            // What was sent late lands now (or, animated, the last one lands whole after `animation`).
            for q in queue where t >= q.at { apply(q.call, to: &r.window) }
            queue.removeAll { t >= $0.at }
            var c = r.glide.step(seen: r.window, now: t, progress: slide.progress(at: t), end: slide.done(at: t), deadline: 3)
            var n = 0
            while let call = c {
                n += 1
                r.calls.append(call)
                if lateBy > 0 || animation > 0 { queue.append((t + max(lateBy, animation), call)) } else { apply(call, to: &r.window); r.states.append(r.window) }
                var w: CGFloat?
                if case .size = call, lateBy == 0, animation == 0 { w = r.window.width }
                if case .size = call, animation > 0 { w = r.window.width } // read back before the animation shows it
                c = r.glide.next(width: w)
            }
            r.callsPerTick.append(n)
            r.frames.append(r.window)
            t += 1.0 / 120
        }
        return r
    }

    @Test func aShowOnTheLeftKeepsTheFarEdgeEveryTick() {
        let r = run(WindowGlide(closed: closed, open: leftOpen, side: .left, right: 2056, proven: true), from: closed, showing: true)
        #expect(r.glide.done && !r.glide.interrupted && !r.glide.slow)
        #expect(r.window == leftOpen)
        #expect(r.frames.allSatisfy { abs($0.maxX - 2056) < 0.5 }, "\(r.frames.map(\.maxX))")
        // Never in at any call: the position first, its far edge past the screen's edge until the size lands
        // (0.3.37: the size first, the far edge in by a step until the position landed; 47 pt median live).
        #expect(r.states.allSatisfy { $0.maxX >= 2056 - 0.5 }, "\(r.states.map(\.maxX))")
        // A position and a size each tick, never more; and many frames, as the slide.
        #expect(r.callsPerTick.allSatisfy { $0 <= 2 })
        #expect(Set(r.frames.map(\.width)).count >= manyFrames)
        guard case .position = r.calls[0], case .size = r.calls[1] else { Issue.record("\(r.calls.prefix(2))"); return }
    }

    @Test func aShowOnTheRightSendsSizesAlone() {
        let r = run(WindowGlide(closed: closed, open: rightOpen, side: .right, right: 2056, proven: true), from: closed, showing: true)
        #expect(r.window == rightOpen)
        #expect(r.calls.allSatisfy { if case .size = $0 { true } else { false } })
        #expect(r.frames.allSatisfy { $0.minX == 0 })
    }

    /// The hide against the screen's right edge: a window wholly on screen
    /// can't grow past it, so it is first moved a point past it, then each
    /// tick grows past it and is moved back to a point past, its far edge
    /// never in (0.3.37: the position first, the far edge in by a step until
    /// the size landed). The last frame puts it exactly where it was.
    @Test func aHideAgainstTheRightEdgeGoesPastItFirst() {
        let r = run(WindowGlide(closed: closed, open: leftOpen, side: .left, right: 2056, proven: true), from: leftOpen, showing: false)
        #expect(r.window == closed)
        #expect(r.frames.allSatisfy { abs($0.maxX - 2056) < 1.5 }, "\(r.frames.map(\.maxX))")
        #expect(r.states.allSatisfy { $0.maxX >= 2056 - 0.5 }, "\(r.states.map(\.maxX))")
        guard case .position(let p) = r.calls[0], p.minX == leftOpen.minX + 1, p.width == leftOpen.width, case .size = r.calls[1] else {
            Issue.record("\(r.calls.prefix(2))"); return
        }
        #expect(Set(r.frames.map(\.width)).count >= manyFrames)
    }

    /// With room to grow in place, the size first, as narrowing: one frame live.
    @Test func aHideWithRoomGrowsInPlaceFirst() {
        let c = CGRect(x: 100, y: 0, width: 1000, height: 1290), o = CGRect(x: 380, y: 0, width: 720, height: 1290)
        let r = run(WindowGlide(closed: c, open: o, side: .left, right: 2056, proven: true), from: o, showing: false)
        #expect(r.window == c)
        #expect(r.frames.allSatisfy { abs($0.maxX - 1100) < 0.5 })
        #expect(r.states.allSatisfy { $0.maxX >= 1100 - 0.5 }, "\(r.states.map(\.maxX))")
        guard case .size = r.calls[0] else { Issue.record("\(r.calls.prefix(2))"); return }
    }

    /// Brave's minimum: the width read back places the far edge exactly; once
    /// a size changes nothing the glide gives way to the steps, as after
    /// their own size (they check the stop short).
    @Test func aMinimumKeepsTheFarEdgeAndHandsOver() {
        let narrow = CGRect(x: 1256, y: 0, width: 800, height: 1259), opened = CGRect(x: 1536, y: 0, width: 520, height: 1259)
        let r = run(WindowGlide(closed: narrow, open: opened, side: .left, right: 2056, proven: true), from: narrow, showing: true, least: 615)
        #expect(r.window.width == 615 && r.window.maxX == 2056, "\(r.window)")
        #expect(r.states.allSatisfy { $0.maxX >= 2056 - 0.5 }, "\(r.states.map(\.maxX))")
        #expect(r.frames.allSatisfy { abs($0.maxX - 2056) < 0.5 })
        guard case .holds = r.glide.handover(seen: r.window) else { Issue.record("\(r.glide.handover(seen: r.window))"); return }
    }

    /// Already at its minimum: the position sent first takes, the size
    /// changes nothing, its far edge out, never in. Once that shows (not
    /// within `instant`: the read can be behind the window), the glide hands
    /// over as after a size, and the steps put the far edge back at the width
    /// the window kept (SidebarGuardTests.aWindowAtItsBrowsersMinimum).
    @Test func aShowAtTheMinimumAlreadyHandsOverAsAfterASize() {
        let narrow = CGRect(x: 1441, y: 0, width: 615, height: 1259), opened = CGRect(x: 1721, y: 0, width: 335, height: 1259)
        let r = run(WindowGlide(closed: narrow, open: opened, side: .left, right: 2056, proven: true), from: narrow, showing: true, least: 615)
        #expect(r.window.width == 615, "\(r.window)")
        #expect(r.states.allSatisfy { $0.maxX >= 2056 - 0.5 }, "\(r.states.map(\.maxX))")
        #expect(r.glide.done && !r.glide.interrupted)
        guard case .holds = r.glide.handover(seen: r.window) else { Issue.record("\(r.glide.handover(seen: r.window))"); return }
    }

    /// Not yet proven: the first frame is a probe, the size alone, at least
    /// `probeStep` (its far edge that far in until it shows: the one call
    /// that brings it in, once per window until its sets are seen to land at
    /// once). Landed at once, the glide goes on: on the left, the far edge
    /// put back, then a position and a size each tick, never in.
    @Test func theProbeProvesTheSets() {
        let r = run(WindowGlide(closed: closed, open: leftOpen, side: .left, right: 2056, proven: false), from: closed, showing: true)
        #expect(r.glide.proven && r.window == leftOpen)
        guard case .size(let f) = r.calls[0], f.width == 2056 - WindowGlide.probeStep else { Issue.record("\(r.calls[0])"); return }
        guard case .position(let p) = r.calls[1], p.maxX == 2056 else { Issue.record("\(r.calls.prefix(4))"); return }
        #expect(r.states.dropFirst().allSatisfy { $0.maxX >= 2056 - 0.5 }, "\(r.states.map(\.maxX))")
        // Never back: the window only narrows.
        #expect(zip(r.frames, r.frames.dropFirst()).allSatisfy { $1.width <= $0.width }, "\(r.frames.map(\.width).prefix(8))")
    }

    /// Sets animated over 250 ms (the enhanced UI on and stuck, or a macOS
    /// that animates anyway): the probe doesn't show within `instant`, no
    /// position follows it, and the steps start afresh.
    @Test func anAnimatedProbeGivesWay() {
        let r = run(WindowGlide(closed: closed, open: leftOpen, side: .left, right: 2056, proven: false), from: closed, showing: true, animation: 0.25)
        #expect(r.glide.slow && !r.glide.proven)
        #expect(r.calls.count == 1, "\(r.calls)")
        guard case .none = r.glide.handover(seen: r.window) else { Issue.record("\(r.glide.handover(seen: r.window))"); return }
    }

    /// Moved by someone else between two frames: nothing more is sent.
    @Test func someoneElsesMoveInterrupts() {
        var g = WindowGlide(closed: closed, open: leftOpen, side: .left, right: 2056, proven: true)
        var w = closed
        var t = 0.0
        var slide = SidebarSlide(shown: false)
        slide.show(at: 0, reduceMotion: false)
        for _ in 0..<6 {
            var c = g.step(seen: w, now: t, progress: slide.progress(at: t), end: false, deadline: 3)
            while let call = c {
                switch call {
                case .size(let f): w.size.width = f.width
                case .position(let f): w.origin.x = f.minX
                }
                c = g.next(width: w.width)
            }
            t += 1.0 / 120
        }
        w.origin.y += 40 // the person drags it down
        #expect(g.step(seen: w, now: t, progress: slide.progress(at: t), end: false, deadline: 3) == nil)
        #expect(g.done && g.interrupted)
    }

    /// A busy browser: a frame's calls all sent, the size's read unanswered,
    /// nothing shown, and a press takes over (review of adddb77, F1): a left
    /// show's position then size, and a left hide's nudge, size and position
    /// (28 pt steps, mid-slide). Shown one at a time, the first two together,
    /// or all at once, none of them passes for someone else's change, and
    /// the steps go on to the frame asked.
    @Test func aBusyFramesCallsInFlightAreWaitedForInOrder() {
        for show in [true, false] {
            for order in 0..<3 {
                var g = WindowGlide(closed: closed, open: leftOpen, side: .left, right: 2056, proven: true)
                let start = show ? closed : leftOpen
                var calls: [WindowSteps.Call] = []
                var c = g.step(seen: start, now: 0, progress: show ? 0.1 : 0.9, end: false, deadline: 3)
                while let call = c {
                    calls.append(call)
                    if case .size = call { c = g.next(width: nil, unanswered: true) } else { c = g.next(width: nil) }
                }
                g.sent(at: 0.001)
                #expect(calls.count == (show ? 2 : 3), "\(calls)")
                guard case .waits(let w) = g.handover(seen: start, takenOver: true) else { Issue.record("not waited for"); return }
                var s = WindowSteps(target: start, keep: .left, deadline: 3, after: w)
                _ = s.step(seen: start, now: 0.02)
                var win = start, t = 0.03
                for (i, call) in calls.enumerated() {
                    switch call {
                    case .position(let f): win.origin.x = f.minX
                    case .size(let f): win.size.width = f.width
                    }
                    if order == 0 || (order == 1 && i >= 1) || (order == 2 && i == calls.count - 1) {
                        _ = s.step(seen: win, now: t)
                        t += 0.01
                    }
                }
                for _ in 0..<60 {
                    if let r = s.step(seen: win, now: t) {
                        switch r { case .position(let f): win.origin.x = f.minX; case .size(let f): win.size.width = f.width }
                    }
                    t += 0.01
                }
                #expect(!s.interrupted, "show \(show), order \(order): the frame's own call passed for someone else's change")
                #expect(win == start, "show \(show), order \(order): ended at \(win)")
            }
        }
    }

    /// A hide whose frame goes position first (growing in place would pass
    /// the screen's right edge) and whose size the browser drops: the
    /// position lands, the size never does, and the glide gives way. The
    /// size is the glide's own, this press's: the steps that take over send
    /// it again after `WindowSteps.timeout`, as they would their own, and
    /// the hide ends at once. Waited for as the press before's, it held the
    /// hide to the 3 s cap (guard seed 6221202 case 1230, with the 0.132 s
    /// slide: a dropped size and a frame that moved the window too).
    @Test func aDroppedSizeOfTheGlidesOwnFrameIsSentAgainByTheSteps() {
        let shut = CGRect(x: 644, y: 0, width: 500, height: 690), opened = CGRect(x: 944, y: 0, width: 200, height: 690)
        var g = WindowGlide(closed: shut, open: opened, side: .left, right: 1205, proven: true)
        var win = opened, t = 0.0, dropped: WindowSteps.Call?
        var slide = SidebarSlide(shown: true)
        slide.hide(at: 0, reduceMotion: false)
        while !g.done, t < 3 {
            var c = g.step(seen: win, now: t, progress: slide.progress(at: t), end: slide.done(at: t), deadline: 3)
            var lastWasPosition = false
            while let call = c {
                var w: CGFloat?
                switch call {
                case .position(let f): win.origin.x = f.minX; lastWasPosition = true
                case .size(let f):
                    // The browser drops the first size sent after a position (a frame's second call).
                    // Read back, it says the width asked (as macOS 27 does at once) though it never shows.
                    if dropped == nil, lastWasPosition { dropped = call; w = f.width } else { win.size.width = f.width; w = win.width }
                }
                if case .size = call { lastWasPosition = false }
                c = g.next(width: w)
            }
            // A busy browser: betterlink sees the window a frame every 50 ms (the guard case's 46 ms).
            t += 0.05
        }
        #expect(dropped != nil, "no frame moved the window and then sized it")
        #expect(g.done && !g.interrupted, "\(g)")
        let steps: WindowSteps
        switch g.handover(seen: win) {
        case .waits(let w): steps = WindowSteps(target: shut, keep: .left, deadline: t + WindowSteps.cap, after: w)
        case .holds(let r): steps = WindowSteps(target: shut, keep: .left, deadline: t + WindowSteps.cap, resuming: r)
        case .none: steps = WindowSteps(target: shut, keep: .left, deadline: t + WindowSteps.cap)
        }
        var s = steps
        let began = t
        while !s.done, t < began + WindowSteps.cap + 1 {
            if let call = s.step(seen: win, now: t) {
                switch call { case .position(let f): win.origin.x = f.minX; case .size(let f): win.size.width = f.width }
            }
            t += 1.0 / 120
        }
        #expect(win == shut, "ended at \(win)")
        #expect(!s.capped, "waited for the dropped size to the cap")
        #expect(t - began < 1.5, "ended \(t - began) s after the glide")
    }

    /// A frame's calls as the one frame they give together, in Accessibility's
    /// coordinates (top left), for the extension's `setBounds`.
    @Test func aFramesCallsGiveOneFrame() {
        let h: CGFloat = 1329
        // Cocoa: bottom-left origin. A window 1000 x 900 whose bottom is 100 above the screen's bottom.
        let from = CGRect(x: 100, y: 100, width: 1000, height: 900)
        // A size keeps the top left: the Cocoa frame it gives has the new height below the same top.
        let narrower = WindowSteps.Call.size(CGRect(x: 100, y: 100, width: 720, height: 900))
        #expect(WindowGlide.oneFrame([narrower], from: from, mainScreenHeight: h) == CGRect(x: 100, y: 329, width: 720, height: 900))
        // A position then a size: both, in order.
        let moved = WindowSteps.Call.position(CGRect(x: 380, y: 100, width: 1000, height: 900))
        #expect(WindowGlide.oneFrame([moved, narrower], from: from, mainScreenHeight: h) == CGRect(x: 380, y: 329, width: 720, height: 900))
        // No calls: where the window is.
        #expect(WindowGlide.oneFrame([], from: from, mainScreenHeight: h) == CGRect(x: 100, y: 329, width: 1000, height: 900))
    }
    /// A hide's frames are aimed ahead by the browser's own frame time
    /// (`FrameTimes.lead`): a few ms of lead put its first frame under a
    /// point from where the window is, and the first set went out a tick
    /// after the press (guard seed 6221202 case 1101). It goes with the press.
    @Test func aHideAimedAFewMsAheadSendsItsFirstFrameWithThePress() {
        for side in [SidebarSide.left, .right] {
            for lead in [0.0, 0.002, 0.004, 0.008, 0.033] {
                var g = WindowGlide(closed: closed, open: side == .left ? leftOpen : rightOpen, side: side, right: 2056, proven: true)
                var slide = SidebarSlide(shown: true)
                slide.hide(at: 0, reduceMotion: false)
                let c = g.step(seen: side == .left ? leftOpen : rightOpen, now: 0, progress: slide.browserProgress(at: 0, lead: lead), end: false, deadline: 3, heading: false)
                #expect(c != nil, "\(side), lead \(lead * 1000) ms: nothing sent with the press")
            }
        }
    }
}
