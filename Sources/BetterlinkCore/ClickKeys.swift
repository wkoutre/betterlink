import Foundation

/// The modifier keys a link was clicked with.
///
/// A link clicked in another app reaches betterlink a moment after the click:
/// the app handles the click first, then macOS hands the link on. By then a
/// quick hand has often let go of the keys, so the keys held when the link
/// arrives are not the keys it was clicked with, and Ask Where and the
/// Modifier Keys never saw them. The click itself carries them: betterlink
/// notes the keys of each click as it happens (a global mouse monitor, which
/// needs no permission) and a link takes the keys of the click just before it.
public struct ClickKeys: Equatable, Sendable {
    /// When the click happened, in seconds of system uptime (`NSEvent.timestamp`).
    public var at: TimeInterval
    public var keys: ModifierKeys

    public init(at: TimeInterval, keys: ModifierKeys) { self.at = at; self.keys = keys }

    /// A link that arrives within this long of a click came from that click.
    /// Long enough for a busy app to hand the link on, short enough that a
    /// link opened later some other way isn't taken for the click's.
    public static let window: TimeInterval = 2

    /// The keys a link that arrived at `arrivedAt` was opened with: those of
    /// `lastClick` when the link came from it, else the keys held now (a link
    /// opened from the keyboard or a script, or a click from before betterlink
    /// was running).
    public static func forLink(lastClick: ClickKeys?, arrivedAt: TimeInterval, heldNow: ModifierKeys) -> ModifierKeys {
        if let c = lastClick, arrivedAt >= c.at, arrivedAt - c.at <= window { return c.keys }
        return heldNow
    }
}
