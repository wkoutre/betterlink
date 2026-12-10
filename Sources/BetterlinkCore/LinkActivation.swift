import Foundation

/// Keeps the betterlink window where it is when a link arrives.
///
/// The app that hands betterlink a link (Slack, Mail, `open`) asks macOS to
/// make betterlink the active app, as it would for any browser. macOS does,
/// a moment before the link itself arrives, and an active app's window comes
/// to the front: the betterlink window showed over everything until the
/// browser took over. betterlink can't refuse the activation (an accessory
/// app is activated even with the `.prohibited` policy), and the link isn't
/// there yet when it happens, so the window steps out of the way of any
/// activation the person didn't aim at betterlink, and goes back to its
/// place behind the app that was in front once betterlink is no longer active.
public enum LinkActivation {
    /// Whether an activation should leave the window behind, rather than bring
    /// it to the front.
    /// - Parameters:
    ///   - startedByApp: betterlink activated itself (its window or the
    ///     updater was asked for), which always shows the window.
    ///   - eventWindow: the window number of the event that is activating
    ///     betterlink (`NSApp.currentEvent`). A click on one of betterlink's
    ///     windows, or on its menu bar icon, carries that window's number;
    ///     an activation another app asked for carries none (0).
    ///   - windowVisible: whether the window is on screen at all.
    public static func keepsWindowBehind(startedByApp: Bool, eventWindow: Int, windowVisible: Bool) -> Bool {
        windowVisible && !startedByApp && eventWindow == 0
    }

    /// The window just in front of `window`, from on-screen window numbers
    /// in front-to-back order (`CGWindowListCopyWindowInfo`), so the window
    /// can go back right under it. Nil when nothing is in front of it.
    public static func windowAbove(_ window: Int, frontToBack: [Int]) -> Int? {
        guard let i = frontToBack.firstIndex(of: window), i > 0 else { return nil }
        return frontToBack[i - 1]
    }
}
