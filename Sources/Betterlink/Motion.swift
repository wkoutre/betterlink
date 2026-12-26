import SwiftUI

/// betterlink's motion (DESIGN.md, Motion): short ease-outs, and none at all
/// with Reduce Motion. Every animation in the window, the sidebar and the
/// panels comes from here, given the view's `accessibilityReduceMotion`
/// (ReduceMotionTests checks that none is written without it).
enum Motion {
    /// A row or a section coming, going or moving.
    static func quick(_ reduce: Bool) -> Animation? { reduce ? nil : .easeOut(duration: 0.18) }
    /// A fill or an outline changing under the pointer or the keyboard.
    static func hover(_ reduce: Bool) -> Animation? { reduce ? nil : .easeOut(duration: 0.12) }
    /// A button going down and up.
    static func press(_ reduce: Bool) -> Animation? { reduce ? nil : .easeOut(duration: 0.08) }
    /// A switch's knob crossing over.
    static func toggle(_ reduce: Bool) -> Animation? { reduce ? nil : .spring(response: 0.25, dampingFraction: 0.85) }
    /// How far a pressed button shrinks.
    static func pressScale(_ pressed: Bool, _ reduce: Bool) -> CGFloat { pressed && !reduce ? 0.98 : 1 }
    /// Rows and folder contents: fade and slide down a little.
    static func reveal(_ reduce: Bool) -> AnyTransition {
        reduce ? .identity : .opacity.combined(with: .offset(y: -4))
    }
    /// Favorites: fade and grow from slightly smaller.
    static func pop(_ reduce: Bool) -> AnyTransition {
        reduce ? .identity : .opacity.combined(with: .scale(scale: 0.85))
    }
}
