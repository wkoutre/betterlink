import Foundation

/// Reaching a hidden sidebar with the pointer (#26): while a window's sidebar
/// is hidden, or the window is in full screen, resting the pointer against
/// the screen's edge on the sidebar's side slides the sidebar in over the
/// page, and moving away slides it out again. It lies over the window and
/// never resizes it. Pure, so it is unit tested; SidebarPeekWatcher feeds it
/// the pointer.
///
/// Only where the window's sidebar edge is the screen's edge (full screen, a
/// window filling the screen or snapped to that side): there the pointer can
/// be thrown against the edge and stops in the band. A window with room
/// beside it keeps its edge for resizing; there a rest on the edge is the
/// start of a resize, not a wish for the sidebar.
public struct SidebarPeek: Equatable, Sendable {
    /// How far in from the screen's edge the pointer counts as resting on it, in points.
    public static let band: CGFloat = 3
    /// How far a window's edge may be from the screen's and still be on it (browsers round).
    public static let touching: CGFloat = 2
    /// How long the pointer rests on the edge before the sidebar comes, in seconds:
    /// long enough that passing over the edge on the way somewhere doesn't bring it.
    public static let rest: Double = 0.15
    /// How long the pointer is off the sidebar before it goes, in seconds:
    /// a slip off its edge doesn't take it away.
    public static let linger: Double = 0.3
    /// Points around the shown sidebar that still count as on it.
    public static let margin: CGFloat = 8

    public enum Phase: Equatable, Sendable {
        /// Out of sight, waiting for the pointer.
        case away
        /// The pointer is on the edge, since `since`.
        case resting(since: Double)
        /// Over the page.
        case shown
        /// Shown, the pointer off it since `since`.
        case leaving(since: Double)
    }

    public enum Change: Equatable, Sendable { case none, show, hide }

    public private(set) var phase = Phase.away

    public init() {}

    /// Out of sight, whatever it was: the window went, or the sidebar was shown beside it.
    public mutating func reset() { phase = .away }

    /// Whether it is over the page, or on its way out.
    public var isShown: Bool {
        switch phase {
        case .shown, .leaving: return true
        case .away, .resting: return false
        }
    }

    /// Whether the pointer has to be watched closely (a timer), not only as it moves:
    /// a rest or a leave ends by time.
    public var isTiming: Bool { phase != .away }

    /// The strip the pointer rests in: along the sidebar's side of `window`,
    /// its full height, when that side is on the edge of `display` (the
    /// whole frame of the screen it is on). Nil when the window has room beside it.
    public static func zone(window: CGRect, display: CGRect, side: SidebarSide) -> CGRect? {
        guard window.width > 0, window.height > 0 else { return nil }
        switch side {
        case .right:
            guard abs(window.maxX - display.maxX) <= touching else { return nil }
            // A point past the edge too: the pointer stops a fraction short of it, or on it.
            return CGRect(x: display.maxX - band, y: window.minY, width: band + 1, height: window.height)
        case .left:
            guard abs(window.minX - display.minX) <= touching else { return nil }
            return CGRect(x: display.minX - 1, y: window.minY, width: band + 1, height: window.height)
        }
    }

    /// Where the sidebar goes over the page: inside `window`, `width` wide
    /// against its `side` edge, its full height. Never wider than the window.
    public static func frame(window: CGRect, width: CGFloat, side: SidebarSide) -> CGRect {
        let w = min(width, window.width)
        let x = side == .right ? window.maxX - w : window.minX
        return CGRect(x: x, y: window.minY, width: w, height: window.height)
    }

    /// Where it starts and ends its slide: `distance` points out past the window's edge.
    public static func slid(_ frame: CGRect, side: SidebarSide, by distance: CGFloat) -> CGRect {
        frame.offsetBy(dx: side == .right ? distance : -distance, dy: 0)
    }

    /// How far it slides in and out, in points: a short move that says where it came from.
    public static let slide: CGFloat = 24

    /// One reading of the pointer.
    /// - Parameters:
    ///   - pointer: where it is, in the same coordinates as the rest.
    ///   - zone: the strip it rests in (`zone(window:display:side:)`); nil: none now.
    ///   - panel: where the sidebar is while shown.
    ///   - buttonsDown: a mouse button is down. A press on the edge is a drag
    ///     or a resize, not a rest; while shown, a drag that began in the
    ///     sidebar (a tab moved out of it) keeps it.
    ///   - holding: something keeps it shown whatever the pointer does (a menu of its own is open).
    ///   - now: seconds, any clock.
    public mutating func step(pointer: CGPoint, zone: CGRect?, panel: CGRect?, buttonsDown: Bool, holding: Bool,
                              now: Double) -> Change {
        let onEdge = zone?.contains(pointer) ?? false
        let onPanel = panel?.insetBy(dx: -Self.margin, dy: -Self.margin).contains(pointer) ?? false
        switch phase {
        case .away:
            if onEdge, !buttonsDown { phase = .resting(since: now) }
            return .none
        case .resting(let since):
            guard onEdge, !buttonsDown else { phase = .away; return .none }
            guard now - since >= Self.rest else { return .none }
            phase = .shown
            return .show
        case .shown:
            if holding || buttonsDown || onPanel || onEdge { return .none }
            phase = .leaving(since: now)
            return .none
        case .leaving(let since):
            if holding || buttonsDown || onPanel || onEdge { phase = .shown; return .none }
            guard now - since >= Self.linger else { return .none }
            phase = .away
            return .hide
        }
    }
}
