import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// Showing and hiding the sidebar as a slide (Nick, 2026-11-24). The
/// sidebar's outer edge stays put and its inner edge moves. Hiding, it never
/// goes past where the browser window really is; showing, it leads the window
/// and covers its edge while the window catches up (`seam`), so the seam never
/// opens.
public struct SidebarSlide: Equatable, Sendable {
    public enum Phase: Equatable, Sendable { case shown, hidden, showing, hiding }

    /// 40% shorter than the first 0.22 s (Nick, 2026-11-29).
    public static let duration = 0.132

    public private(set) var phase: Phase
    private var from: Double, to: Double, start: Double, length: Double

    public init(shown: Bool) {
        phase = shown ? .shown : .hidden
        from = shown ? 1 : 0; to = from; start = 0; length = 0
    }

    /// How shown the sidebar is at `t`: 0 hidden, 1 shown, easing in and out.
    public func progress(at t: Double) -> Double {
        guard length > 0 else { return to }
        let f = min(max((t - start) / length, 0), 1)
        let eased = f < 0.5 ? 4 * f * f * f : 1 - pow(-2 * f + 2, 3) / 2
        return from + (to - from) * eased
    }

    /// How far ahead of the slide a hide aims the browser's frames: about
    /// the time a frame takes to show (a glide frame's calls return in
    /// 2-5 ms, and the window server shows it a refresh or two later, 20 ms
    /// median at 60 Hz). Measured on MAC-MINI-16, macOS 27.2.1, 60 Hz,
    /// 2026-12-10 (scripts/motion-run.sh, 20 hides each side and layout): 33
    /// ms took the browser's lag behind the sidebar from 60-65 pt to 13-20 pt
    /// and the panel's frame-to-frame error from 37-41 pt to 13-24 pt, with no
    /// gap; 16 and 24 ms did less. Only a hide: a show's browser ahead of the
    /// sidebar opens a gap between them (60-90 pt in the same trace).
    public static let hideLead = 0.033

    /// The slide's progress the browser's frame at `t` is aimed at: a hide's
    /// `hideLead` ahead, a show's where the slide is.
    public func browserProgress(at t: Double) -> Double {
        progress(at: phase == .hiding ? t + Self.hideLead : t)
    }

    public func done(at t: Double) -> Bool { length <= 0 || t - start >= length - 1e-9 }

    /// When the slide is over (now, for one that isn't moving).
    public var ends: Double { start + length }

    /// Starts showing at `t` from wherever the slide is (a show during a hide
    /// turns back from there). Reduce Motion: shown at once.
    public mutating func show(at t: Double, reduceMotion: Bool) {
        guard phase == .hidden || phase == .hiding else { return }
        retarget(1, at: t, reduceMotion: reduceMotion)
        phase = reduceMotion ? .shown : .showing
    }

    public mutating func hide(at t: Double, reduceMotion: Bool) {
        guard phase == .shown || phase == .showing else { return }
        retarget(0, at: t, reduceMotion: reduceMotion)
        phase = reduceMotion ? .hidden : .hiding
    }

    public mutating func settle(at t: Double) {
        guard done(at: t) else { return }
        if phase == .showing { phase = .shown }
        if phase == .hiding { phase = .hidden }
        from = to; length = 0
    }

    private mutating func retarget(_ target: Double, at t: Double, reduceMotion: Bool) {
        let now = progress(at: t)
        from = now; to = target; start = t
        length = reduceMotion ? 0 : SidebarSlide.duration * abs(target - now)
    }

    /// Where the sidebar's inner edge is at `progress` p, for a sidebar
    /// `width` wide whose outer edge is at `outerEdge` on `side`. The browser
    /// is not moved frame by frame: it is moved by `WindowSteps`, and the
    /// sidebar shows only up to where the browser really is (`seam`).
    public static func innerEdge(outerEdge: CGFloat, width: CGFloat, side: SidebarSide, progress p: Double) -> CGFloat {
        let q = CGFloat(min(max(p, 0), 1))
        return side == .left ? outerEdge + width * q : outerEdge - width * q
    }

    /// How long after the window was last seen to move a show still leads it.
    /// Dia on macOS 27 redraws every 33 to 67 ms while it is resized.
    public static let leadHold = 0.1

    /// Whether a show leads the window at `now` (`seam`): only while the
    /// window is seen to follow the slide, having moved within `leadHold`
    /// (`windowMoved`: seen to move on screen, or, through the extension, the
    /// browser's answer that it has set one of the slide's frames),
    /// and no longer than `leadHold` past the slide's end. A browser that is
    /// late, busy or hung hasn't moved, so the sidebar covers none of it; one
    /// that stops is followed again, and one slower than the slide is
    /// followed once the slide is over. So the sidebar is never over the
    /// browser's content for longer than the slide and `leadHold`.
    public static func leads(showing: Bool, now: Double, windowMoved: Double?, slideEnds: Double) -> Bool {
        guard showing, let moved = windowMoved else { return false }
        return now - moved <= leadHold && now <= slideEnds + leadHold
    }

    /// Where the sidebar is revealed up to, given where the window's seam edge
    /// really is (`windowEdge`), where this moment of the slide puts the
    /// sidebar's inner edge, and the window's edge at its full width.
    /// `leads`: a show whose window is following it (`leads(showing:...)`).
    public static func seam(windowEdge: CGFloat, innerEdge: CGFloat, hiddenEdge: CGFloat, side: SidebarSide,
                            leads: Bool = false) -> CGFloat {
        // Showing, the sidebar may lead: it goes on with the slide over the
        // window's edge, and the window narrows under it. Following the edge
        // instead, it is revealed only after each step the window shows, a
        // display frame late, and the windows behind show through the gap
        // that step opened: a browser slow to redraw while it is resized (Dia
        // on macOS 27, 33-67 ms a step, Nick's recording 2026-11-28) moves in
        // steps of up to 170 pt, and the gap is that wide. A window ahead of
        // the slide is still followed: the sidebar never leaves a gap. (One
        // still at its full width hasn't moved: short of it, the sidebar
        // goes on alone, as below.) Only while the window follows: see `leads`.
        if leads {
            let ahead = side == .left ? windowEdge > innerEdge : windowEdge < innerEdge
            return ahead && abs(windowEdge - hiddenEdge) > 1 ? windowEdge : innerEdge
        }
        // The window's real edge, however late the browser is: the sidebar
        // never runs ahead of it. Past the window's full width, where the
        // window never goes, the sidebar goes on alone once the window is there.
        let past = side == .left ? innerEdge < hiddenEdge : innerEdge > hiddenEdge
        return past && abs(windowEdge - hiddenEdge) <= 1 ? innerEdge : windowEdge
    }
}
