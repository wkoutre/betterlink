import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// The narrowest each browser's windows have been seen on screen: a width a
/// browser is known to allow. Neither Chrome nor Dia says what its minimum is
/// (no AXMinimumSize; MAC-MINI-16, 2026-12-11), and Dia's extension sets a
/// frame narrower than it (`chrome.windows.update` took a Dia window to 220
/// pt where Accessibility, and a drag of its edge, stop at 500). So a slide
/// moves the window through the extension only down to a width the browser
/// has been seen at; narrower, through Accessibility, which keeps to the
/// browser's minimum and says so when read back (Nick, 2026-12-11: respect
/// Dia's minimum).
public struct ProvenWidths: Equatable, Sendable {
    private var narrowest: [String: CGFloat] = [:]
    private var stops: [String: CGFloat] = [:]

    public init() {}

    /// A window of `app`'s seen on screen `width` wide.
    public mutating func saw(_ app: String, width: CGFloat) {
        guard width > 0 else { return }
        narrowest[app] = min(narrowest[app] ?? width, width)
        // Seen narrower than it stopped at: that was no minimum of the browser's.
        if let m = stops[app], width < m - 1 { stops[app] = nil }
    }

    /// A window of `app`'s, asked narrower, stopped at `width` (it took part
    /// of the size and went no further): the browser's minimum, as far as
    /// anything has shown, for all its windows (`WindowSteps.stops`).
    public mutating func stopped(_ app: String, at width: CGFloat) {
        guard width > 0 else { return }
        stops[app] = width
    }

    /// The width `app`'s windows were last seen to stop at (`stopped`).
    public func minimum(_ app: String) -> CGFloat? { stops[app] }

    /// Whether `app` is known to allow a window `width` wide.
    public func allows(_ app: String, width: CGFloat) -> Bool {
        guard let n = narrowest[app] else { return false }
        return width >= n - 0.5
    }
}
