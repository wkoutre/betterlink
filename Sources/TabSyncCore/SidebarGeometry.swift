import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// Where the betterlink sidebar goes next to a browser window. Pure math, so it
/// is unit tested; the app feeds it frames from the Accessibility API.
///
/// All rects are in Cocoa global coordinates (origin bottom-left of the main
/// screen, y up). `SidebarGeometry.cocoa(fromAX:mainScreenHeight:)` converts
/// the Accessibility API's top-left frames.
public enum SidebarSide: String, Codable, CaseIterable, Sendable {
    case left, right
}

public struct SidebarPlacement: Equatable, Sendable {
    /// Where the sidebar panel goes.
    public var sidebar: CGRect
    public var side: SidebarSide
    /// The pixels per point of the screen it was placed on.
    public var scale: CGFloat
}

public enum SidebarGeometry {
    /// Converts an Accessibility frame (top-left origin, y down from the top of
    /// the main screen) to Cocoa global coordinates.
    public static func cocoa(fromAX r: CGRect, mainScreenHeight h: CGFloat) -> CGRect {
        CGRect(x: r.minX, y: h - r.maxY, width: r.width, height: r.height)
    }

    /// The inverse: a Cocoa frame as an Accessibility position + size.
    public static func ax(fromCocoa r: CGRect, mainScreenHeight h: CGFloat) -> CGRect {
        CGRect(x: r.minX, y: h - r.maxY, width: r.width, height: r.height)
    }

    /// Places a `width`-wide sidebar flush against the outside of `window`'s
    /// edge, the full height of the window. The pair moves like one window, so
    /// the sidebar goes wherever the window does, off the screen too.
    ///
    /// Each edge goes to the nearest pixel of a screen with `scale` pixels
    /// per point, the window's edges on their own: the sidebar's top, bottom
    /// and seam are the window's, to the pixel, on any scale.
    public static func place(window: CGRect, width: CGFloat, side: SidebarSide, scale: CGFloat = 1) -> SidebarPlacement {
        let px = { (v: CGFloat) in SidebarSeam.aligned(v, scale: scale) }
        let minY = px(window.minY), maxY = px(window.maxY)
        let edge = px(side == .left ? window.minX : window.maxX)
        let outside = side == .left ? px(edge - width) : edge
        let w = side == .left ? edge - outside : px(edge + width) - edge
        return SidebarPlacement(sidebar: CGRect(x: outside, y: minY, width: w, height: max(0, maxY - minY)),
                                side: side, scale: scale)
    }

    /// Frames within 2 pt count as the same: browsers round.
    public static func same(_ a: CGRect, _ b: CGRect) -> Bool {
        abs(a.minX - b.minX) < 2 && abs(a.minY - b.minY) < 2 && abs(a.width - b.width) < 2 && abs(a.height - b.height) < 2
    }

    /// The browser's frame when its sidebar opens in `frame` (where the window
    /// was with the sidebar closed): the pair occupies that frame, the
    /// sidebar `width` wide on `side`, the browser the rest, its far edge
    /// where it was. Never narrower than a point: a browser asked for less
    /// stops where it can, and the sidebar has what is left.
    public static func opened(_ frame: CGRect, width: CGFloat, side: SidebarSide) -> CGRect {
        var b = frame
        b.size.width = max(1, frame.width - width)
        if side == .left { b.origin.x = frame.maxX - b.width }
        return b
    }

    /// The browser's frame when its sidebar closes: the pair's frame (the
    /// browser `browser`, the sidebar `width` wide beside it on `side`), moved
    /// as little as it takes to be on the displays side by side at its height
    /// (`displays`, whole frames): the browser never ends off screen. A pair
    /// wider than they are (the person widened the browser while the sidebar
    /// was open) fills them: macOS makes no window wider than its displays.
    public static func closed(browser b: CGRect, width: CGFloat, side: SidebarSide, displays: [CGRect]) -> CGRect {
        var p = b
        p.size.width += width
        if side == .left { p.origin.x -= width }
        guard let span = span(at: p, of: displays) else { return p }
        p.size.width = min(p.width, span.upperBound - span.lowerBound)
        if p.maxX > span.upperBound { p.origin.x = span.upperBound - p.width }
        if p.minX < span.lowerBound { p.origin.x = span.lowerBound }
        return p
    }

    /// The horizontal span of the display under most of `r` and of those
    /// touching it side by side at `r`'s height.
    public static func span(at r: CGRect, of displays: [CGRect]) -> ClosedRange<CGFloat>? {
        let level = displays.filter { $0.minY < r.maxY - 1 && $0.maxY > r.minY + 1 }
        guard let home = level.max(by: { $0.intersection(r).area < $1.intersection(r).area }) else { return nil }
        var lo = home.minX, hi = home.maxX
        var grew = true
        while grew {
            grew = false
            for d in level {
                if d.minX <= hi + 1, d.maxX > hi { hi = d.maxX; grew = true }
                if d.maxX >= lo - 1, d.minX < lo { lo = d.minX; grew = true }
            }
        }
        return lo...hi
    }

    /// How far `r` runs past the displays beside each other at its height, in
    /// points: its horizontal span over no display there.
    public static func offScreen(_ r: CGRect, displays: [CGRect]) -> CGFloat {
        let spans = displays.filter { $0.minY < r.maxY - 1 && $0.maxY > r.minY + 1 }.map { ($0.minX, $0.maxX) }.sorted { $0.0 < $1.0 }
        var covered: CGFloat = 0, reach = -CGFloat.infinity
        for (a, b) in spans {
            let lo = max(a, r.minX, reach), hi = min(b, r.maxX)
            if hi > lo { covered += hi - lo }
            reach = max(reach, b)
        }
        return max(0, r.width - covered)
    }

    /// Where a sidebar `width` wide is beside a browser at `b`, on `side`.
    public static func strip(beside b: CGRect, width: CGFloat, side: SidebarSide) -> CGRect {
        CGRect(x: side == .left ? b.minX - width : b.maxX, y: b.minY, width: width, height: b.height)
    }

    /// The browser was put somewhere new, from `was` to `now`, while its
    /// sidebar was open, and the pair must fit again (bug 3, live on
    /// 3d5c1e4: Window › Fill or a tiling app put the browser on the whole
    /// visible frame, and the sidebar was left off the screen). Both must
    /// hold: it was placed, not dragged (both horizontal edges moved, as
    /// Fill, a zoom or tiling to a half or a quarter move them, or it spans
    /// a display's whole visible width within 2 pt with its top or its
    /// bottom on that visible frame's, within 2 pt, as Fill puts a pair that
    /// filled it already, and tiling a pair that filled the screen's width
    /// to its top or bottom half: review round 3 of PR 105, F2, narrowed in
    /// the review of 33444c7); and the sidebar beside the new frame would be
    /// further outside the visible frames of the displays at its height
    /// (`visible`) than it was beside the old one. Then the browser's new
    /// frame is the pair's, and the sidebar opens in it again (rule 2). A
    /// drag of one horizontal edge, or of a corner, is the person's and
    /// stands wherever it leaves the sidebar (rule 3; review F1 of 1df43a3,
    /// the review of 9354d68), even to a whole visible width while the
    /// window is short of its top and its bottom; one that ends on exactly
    /// the whole visible frame is Fill's frame, and refits. A move alone
    /// (the same size) stands.
    public static func refitsAfterResize(from was: CGRect, to now: CGRect, width: CGFloat, side: SidebarSide, visible displays: [CGRect]) -> Bool {
        guard abs(was.width - now.width) >= 2 || abs(was.height - now.height) >= 2 else { return false }
        let bothEdges = abs(was.minX - now.minX) >= 2 && abs(was.maxX - now.maxX) >= 2
        let tiledAcross = displays.contains {
            abs($0.minX - now.minX) < 2 && abs($0.maxX - now.maxX) < 2 && (abs($0.minY - now.minY) < 2 || abs($0.maxY - now.maxY) < 2)
        }
        guard bothEdges || tiledAcross else { return false }
        let before = offScreen(strip(beside: was, width: width, side: side), displays: displays)
        return offScreen(strip(beside: now, width: width, side: side), displays: displays) > before + 1
    }

    /// The narrowest and widest the sidebar gets with its names showing.
    public static let widths: ClosedRange<CGFloat> = 200...440

    /// Icons only (#51): Favorites in one column, folders as their icon,
    /// tabs as their icon. Reached by dragging the edge narrower than the
    /// names fit: a drag stops at `widths` until the pointer is past
    /// `compactBelow`, then the sidebar snaps to this.
    public static let compactWidth: CGFloat = 56
    /// Halfway between icons only and the narrowest with names: a sidebar
    /// wanted narrower than this is icons only.
    public static let compactBelow: CGFloat = (compactWidth + 200) / 2

    /// The least room a sidebar that opens at `width` can have: icons only
    /// needs only that; a sidebar with names, the narrowest with names.
    public static func least(for width: CGFloat) -> CGFloat { isCompact(width) ? compactWidth : widths.lowerBound }

    /// Whether `width` shows icons only.
    public static func isCompact(_ width: CGFloat) -> Bool { width < widths.lowerBound }

    /// A width the sidebar can have: icons only, or within `widths`.
    public static func allows(_ width: Double) -> Bool {
        width == Double(compactWidth) || widths.contains(CGFloat(width))
    }

    /// `wanted` as a width the sidebar can have, at most `most` (when
    /// that is wider than the narrowest with names): icons only below
    /// `compactBelow`, else within `widths`.
    public static func fitted(_ wanted: CGFloat, most: CGFloat = widths.upperBound) -> CGFloat {
        guard wanted >= compactBelow else { return compactWidth }
        return min(max(wanted, widths.lowerBound), max(min(most, widths.upperBound), widths.lowerBound))
    }

    /// The sidebar's new width and the window's new frame when the edge
    /// between them is dragged so the sidebar would be `wanted` wide: the pair
    /// keeps its outer edges. The browser is asked for what is left; what it
    /// really takes is read off its window.
    public static func resized(window w: CGRect, width: CGFloat, to wanted: CGFloat, side: SidebarSide) -> (width: CGFloat, window: CGRect) {
        let new = fitted(wanted, most: width + max(0, w.width - 1)).rounded()
        var out = w
        out.size.width = w.width + width - new
        if side == .left { out.origin.x = w.minX + new - width }
        return (new, out)
    }

    /// The browser window's frame when the pair (window plus sidebar) is to
    /// fill `rect`, with the sidebar on `side` (left or right) keeping its
    /// `width`: what a snap or move aimed at the sidebar means.
    public static func window(filling rect: CGRect, width: CGFloat, side: SidebarSide) -> CGRect {
        let r = rect.integral
        let w = max(r.width - width, 1)
        let x = side == .left ? r.minX + width : r.maxX - width - w
        return CGRect(x: x, y: r.minY, width: w, height: r.height)
    }

    /// The browser window's frame after something outside moved or resized
    /// the sidebar panel from `old` to `new`. A move that keeps the panel's
    /// width (a plain move, "center", "maximize height") carries the pair: the
    /// window keeps its width and moves by as much as the panel did, taking the
    /// panel's new height. A new width means the panel was given a tile to
    /// fill, so the pair fills it (see `window(filling:)`).
    public static func windowAfterPanelMoved(from old: CGRect, to new: CGRect, window w: CGRect, width: CGFloat,
                                             side: SidebarSide) -> CGRect {
        if abs(new.width - old.width) < 2 {
            return CGRect(x: w.minX + (new.minX - old.minX), y: new.minY, width: w.width, height: new.height).integral
        }
        return window(filling: new, width: width, side: side)
    }
}

private extension CGRect {
    var area: CGFloat { isNull ? 0 : width * height }
}

/// The windows whose sidebar is open, narrowed for it, kept across launches:
/// from its frame alone a narrowed window can't be told from one that is
/// not, so a window found at a launch is narrowed again only when it isn't
/// one of these. A window is known by its window-server number, which stays
/// the same for the window's life (betterlink relaunching included) and is
/// never shared, so another window at the same frame is never mistaken for it.
///
/// A browser puts its next windows where its last ones were, narrowed or not:
/// after a relaunch and for a closed window opened again at the very frame,
/// for a new window beside an open one at its size, a step down and across.
/// Such a window has no record of its own but its width is a narrowed one, so
/// its sidebar opens in the frame `before` gives, the pair's, not in its own:
/// else the browser would lose the sidebar's width again each time.
public struct FitMemory: Codable, Equatable, Sendable {
    public struct Entry: Codable, Equatable, Sendable {
        public var bundleId: String
        /// The window's window-server number (CGWindowID).
        public var window: UInt32
        /// Where the window is with its sidebar open, and the pair's frame.
        public var inner: CGRect, outer: CGRect
        public init(bundleId: String, window: UInt32, inner: CGRect, outer: CGRect) {
            self.bundleId = bundleId; self.window = window; self.inner = inner; self.outer = outer
        }
    }

    public private(set) var entries: [Entry] = []
    /// The records of windows that closed with their sidebar open, latest
    /// last. Optional: a memory saved before 1.0.74 has none.
    private var closed: [Entry]?
    public init(entries: [Entry] = []) { self.entries = entries }

    /// The record for this window when it is still where it was with its sidebar open.
    public func fitted(_ frame: CGRect, window: UInt32) -> Entry? {
        entries.last { $0.window == window && SidebarGeometry.same($0.inner, frame) }
    }

    public mutating func record(_ e: Entry) {
        entries.removeAll { $0.window == e.window }
        entries.append(e)
        if entries.count > 50 { entries.removeFirst(entries.count - 50) }
    }

    public mutating func forget(window: UInt32) { entries.removeAll { $0.window == window } }

    /// The window closed at `frame`. With its sidebar open, its browser may
    /// open a window there again; with it closed, one that opens there is as
    /// wide as it should be.
    public mutating func close(window: UInt32, bundleId: String, at frame: CGRect) {
        if entries.contains(where: { $0.window == window }) { return retire { $0.window == window } }
        closed?.removeAll { $0.bundleId == bundleId && SidebarGeometry.same($0.inner, frame) }
    }

    /// Keeps the records of windows that no longer exist (closed while
    /// betterlink wasn't running) as closed ones.
    public mutating func prune(alive: Set<UInt32>) { retire { !alive.contains($0.window) } }

    private mutating func retire(_ gone: (Entry) -> Bool) {
        closed = Array(((closed ?? []) + entries.filter(gone)).suffix(50))
        entries.removeAll(where: gone)
    }

    /// The pair's frame for a window seen for the first time at `frame`, when
    /// its browser took that frame from a narrowed window: the frame one
    /// closed at (that record is used up), or the size of one still open.
    /// Nil for any other window: its own frame is the pair's.
    public mutating func before(_ frame: CGRect, window: UInt32, bundleId: String) -> CGRect? {
        if let i = closed?.lastIndex(where: { $0.bundleId == bundleId && SidebarGeometry.same($0.inner, frame) }) {
            return closed?.remove(at: i).outer
        }
        let like = entries.last {
            $0.bundleId == bundleId && $0.window != window && abs($0.inner.width - frame.width) < 2 && abs($0.inner.height - frame.height) < 2
        }
        return like.map { $0.outer.offsetBy(dx: frame.minX - $0.inner.minX, dy: frame.minY - $0.inner.minY) }
    }
}
