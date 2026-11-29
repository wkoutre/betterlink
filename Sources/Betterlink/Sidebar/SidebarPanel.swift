import AppKit
import BetterlinkCore
import TabSyncCore

/// A borderless, non-activating panel: clicking it never takes the browser out
/// of the front, but it can still take keyboard focus for its text field.
///
/// Beside a browser window it lies directly under the window, so the
/// window's edge, rounded corners and shadow are drawn over it
/// (SidebarPresence.relation), and reaches under the window's edge as far as
/// the window's rounded corners go (SidebarSeam). There it is drawn only in
/// the two notches the corners leave open, so the two read as one window; the
/// rest of that strip is clear. Its outer corners are the window's own
/// corner: both come from the corner radius the window server reports for
/// that window (WindowCorner).
final class SidebarPanel: NSPanel {
    override func orderOut(_ sender: Any?) {
        fadeTimer?.invalidate(); fadeTimer = nil
        fade = Fade(shown: false)
        if DragTrace.enabled {
            let caller = Thread.callStackSymbols.dropFirst().prefix(4).map { $0.split(separator: " ", omittingEmptySubsequences: true).dropFirst(3).prefix(1).joined() }
            DragTrace.log("orderOut alpha \(alphaValue) from \(caller.joined(separator: " < "))")
        }
        away()
    }

    /// Tests: ordered in and out without the window server, so no panel shows
    /// on the Mac that runs them (SidebarGuardTests). Everything else, its
    /// frame included, is the real panel's.
    static var headless = false
    private var headlessVisible = false

    /// Tests: told each time what shows of the panel may have changed (its
    /// outline, or whether it is ordered in), so the guard can check that
    /// nothing of a hidden panel ever shows again (SidebarGuardTests).
    static var watch: ((SidebarPanel) -> Void)?

    override var isVisible: Bool { Self.headless ? headlessVisible : super.isVisible }

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        Self.headless ? frameRect : super.constrainFrameRect(frameRect, to: screen)
    }

    override func order(_ place: NSWindow.OrderingMode, relativeTo otherWin: Int) {
        guard Self.headless else {
            // A press brings the window pressed in front of every other
            // (`orderFront`): the panel's place is under its browser window,
            // so it goes there instead, and is never drawn over the window's
            // edge for the moment until it is put back (Nick, 2026-11-29).
            if let under = Self.pressOrdering(place, relativeTo: otherWin, pressing: pressing, beneath: beneath?()) {
                DragTrace.log("press: ordered under window \(under), not in front")
                return super.order(.below, relativeTo: under)
            }
            return super.order(place, relativeTo: otherWin)
        }
        headlessVisible = place != .out
        Self.watch?(self)
    }

    /// The browser window the panel goes under (its number), for a press.
    var beneath: (() -> Int?)?
    /// A mouse press or release in the panel is being handled.
    private var pressing = false

    /// Where macOS's ordering of the panel goes: under `beneath` when the
    /// order is the one a press makes (in front of everything), nil to
    /// order it as asked.
    static func pressOrdering(_ place: NSWindow.OrderingMode, relativeTo other: Int, pressing: Bool, beneath: Int?) -> Int? {
        guard pressing, place == .above, other == 0, let beneath, beneath != 0 else { return nil }
        return beneath
    }

    /// Off the screen at once.
    private func away() {
        headlessVisible = false
        if !Self.headless { super.orderOut(nil) }
        Self.watch?(self)
    }

    private let effect = NSVisualEffectView()
    private let shape = CAShapeLayer()
    /// The profile color, under the content and inside the same mask.
    private let tint = NSView()
    private var leading: NSLayoutConstraint?
    private var trailing: NSLayoutConstraint?
    private var side = SidebarSide.right
    /// How far the panel reaches over the browser window now, in points.
    private(set) var reach: CGFloat = 0
    /// The corner radius of the window it is beside, and the pixels per point
    /// of the screen it is on.
    private(set) var radius = SidebarSeam.fallbackRadius
    private(set) var scale: CGFloat = 2

    /// Part of its browser window, not a window of its own: Mission Control
    /// and App Exposé leave it out (`.managed` showed it there as a betterlink
    /// window, Nick 2026-11-29). Of the behaviors, only `.transient` does
    /// (measured on macOS 26.5: `.auxiliary` and `.managed` show a tile,
    /// `.stationary` stays drawn over the grid). Like `.managed`, it stays on
    /// the Space it was ordered in on, coming and going with it, and sits
    /// among the normal windows beside its browser window (SidebarPresence).
    static let collection: NSWindow.CollectionBehavior = [.transient, .fullScreenNone, .ignoresCycle]

    init(contentView content: NSView) {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 280, height: 600),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        // Among the other windows, next to its browser window, never floating
        // over them (SidebarPresence says where).
        level = .normal
        hidesOnDeactivate = false
        // Hiding betterlink's own window leaves the sidebars with their browsers.
        canHide = false
        becomesKeyOnlyIfNeeded = true
        isMovable = false
        isOpaque = false
        backgroundColor = .clear
        // No shadow of its own: it would fall across the browser along the seam,
        // and the pair should read as one window.
        hasShadow = false
        // Our slide and fade are the only motion; no system fade on close.
        animationBehavior = .none
        collectionBehavior = Self.collection

        effect.material = .sidebar
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.wantsLayer = true
        effect.layer?.mask = shape
        tint.wantsLayer = true
        tint.isHidden = true
        tint.autoresizingMask = [.width, .height]
        effect.addSubview(tint)
        content.translatesAutoresizingMaskIntoConstraints = false
        effect.addSubview(content)
        leading = content.leadingAnchor.constraint(equalTo: effect.leadingAnchor)
        trailing = content.trailingAnchor.constraint(equalTo: effect.trailingAnchor)
        NSLayoutConstraint.activate([
            leading!, trailing!,
            content.topAnchor.constraint(equalTo: effect.topAnchor),
            content.bottomAnchor.constraint(equalTo: effect.bottomAnchor),
        ])
        contentView = effect
    }

    func setTint(_ rgb: UInt32?) {
        tint.frame = effect.bounds
        tint.isHidden = rgb == nil
        if let rgb {
            tint.layer?.backgroundColor = CGColor(srgbRed: CGFloat((rgb >> 16) & 0xFF) / 255, green: CGFloat((rgb >> 8) & 0xFF) / 255,
                                                  blue: CGFloat(rgb & 0xFF) / 255, alpha: 1)
        }
    }

    /// Which side of the browser window the panel is on, reaching `reach`
    /// over the window. `radius`: that window's corner radius. `scale`: the
    /// pixels per point of its screen.
    func attach(to side: SidebarSide, reach: CGFloat, radius: CGFloat, scale: CGFloat) {
        self.side = side
        self.reach = reach
        self.radius = radius
        self.scale = scale
        // The content keeps to the sidebar: none of it over the window.
        leading?.constant = side == .right ? self.reach : 0
        trailing?.constant = side == .left ? -self.reach : 0
        reshape()
    }

    override func setFrame(_ frameRect: NSRect, display flag: Bool) {
        super.setFrame(frameRect, display: flag)
        reshape()
    }

    override func setFrame(_ frameRect: NSRect, display displayFlag: Bool, animate animateFlag: Bool) {
        super.setFrame(frameRect, display: displayFlag, animate: animateFlag)
        reshape()
    }

    /// During a slide, the part of the panel shown: from `reveal` (the
    /// window's seam, in screen x) to the outer edge. Nil: the whole panel.
    var reveal: CGFloat? { didSet { reshape() } }
    /// The window's edge is at `reveal`: the notches its corners leave open are drawn there too.
    private(set) var revealAtWindow = false

    /// Shown from `x` to the outer edge; `atWindow`: the window's edge is at `x`.
    func reveal(to x: CGFloat, atWindow: Bool) {
        revealAtWindow = atWindow
        reveal = x
    }

    private func reshape() {
        let b = effect.bounds
        guard b.width > 0, b.height > 0 else { return }
        let path = Self.outline(in: b, scale: scale, side: side, reach: reach, radius: radius, reveal: reveal.map { $0 - frame.minX },
                                windowAtLine: revealAtWindow)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        shape.contentsScale = scale
        shape.frame = b
        shape.path = path
        CATransaction.commit()
        Self.watch?(self)
    }

    /// Window corners already worked out, by radius and scale.
    private static var corners: [String: CornerPixels] = [:]

    /// The panel's outline in its own bounds, pixel by pixel on a screen with
    /// `scale` pixels per point (`SidebarSeam.mask` says what is in it).
    /// `reveal`: x in the bounds; the content stays anchored and isn't reflowed.
    static func outline(in b: CGRect, scale: CGFloat, side: SidebarSide, reach: CGFloat, radius: CGFloat, reveal: CGFloat?,
                        windowAtLine: Bool = false) -> CGPath {
        let key = "\(radius) \(scale)"
        let corner = corners[key] ?? WindowCorner.pixels(radius: radius, scale: scale)
        corners[key] = corner
        let height = (b.height * scale).rounded()
        let rects = SidebarSeam.mask(width: Int((b.width * scale).rounded()), height: Int(height), side: side,
                                     reach: Int((reach * scale).rounded()), corner: corner, reveal: reveal.map { $0 * scale },
                                     windowAtLine: windowAtLine)
        let path = CGMutablePath()
        // Pixels, y down from the top, to points, y up from the bottom.
        path.addRects(rects.map { CGRect(x: $0.minX / scale, y: (height - $0.maxY) / scale, width: $0.width / scale, height: $0.height / scale) })
        return path
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    private static var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    /// The show and hide fade (BetterlinkCore's Fade), stepped by our own
    /// timer: AppKit's window alpha animation sometimes didn't run on hide,
    /// leaving the panel to vanish at once (Nick, 2026-11-24).
    private var fade = Fade(shown: false)
    private var fadeTimer: Timer?

    private static var now: Double { CACurrentMediaTime() }

    /// The side of its window the panel is on.
    var attachedSide: SidebarSide { side }

    /// A place among the windows: next to a browser window, by its number.
    struct Place {
        var relation: SidebarPresence.Relation
        var window: UInt32
    }

    /// Puts the panel in its place, ordering it in when it isn't. Works while
    /// another app is in front.
    func order(at place: Place) {
        order(place.relation == .above ? .above : .below, relativeTo: Int(place.window))
    }

    /// Called after the mouse was pressed or released in the panel: macOS
    /// brings a pressed window in front of the others.
    var onClick: (() -> Void)?

    /// Called as the mouse goes down in the panel, before the panel handles
    /// it, when a press there should bring its browser window forward
    /// (`raisesItsWindow`).
    var onPress: (() -> Void)?

    /// Whether a press brings the panel's browser window to the front with it,
    /// as a press on any window behind brings that window forward. Not a
    /// right-click (or ⌃-click) or a ⌘-click, which leave a window behind where
    /// it is.
    static func raisesItsWindow(_ type: NSEvent.EventType, _ flags: NSEvent.ModifierFlags) -> Bool {
        type == .leftMouseDown && flags.isDisjoint(with: [.command, .control])
    }

    override func sendEvent(_ event: NSEvent) {
        PerfTrace.mouse(event)
        // First, so the browser window is in front before the panel takes the
        // click: raising it later could take the keyboard from a text field
        // the click focuses here.
        if Self.raisesItsWindow(event.type, event.modifierFlags) { onPress?() }
        let press = [.leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp, .otherMouseDown, .otherMouseUp].contains(event.type)
        if press { pressing = true }
        super.sendEvent(event)
        if press { pressing = false }
        switch event.type {
        case .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp:
            PerfTrace.mark("event handled")
            onClick?()
        default: break
        }
    }

    /// Shows at full alpha at once (a slide reveals it instead of a fade).
    func showNow(at place: Place) {
        fadeTimer?.invalidate(); fadeTimer = nil
        fade = Fade(shown: true)
        alphaValue = 1
        order(at: place)
    }

    /// Out and in again at once. A key panel gives the keyboard back to the
    /// active app's window that way (it keeps it until it is ordered out), and
    /// a panel on another Space comes to the one showing.
    func reenter(at place: Place) {
        away()
        order(at: place)
    }

    /// Hides at once, at the end of a slide.
    func hideNow() {
        fadeTimer?.invalidate(); fadeTimer = nil
        away()
        fade = Fade(shown: false)
        alphaValue = 1
    }

    /// Shows the panel with a short fade (none with Reduce Motion).
    func fadeIn(at place: Place) {
        guard fade.phase == .hidden || fade.phase == .hiding || !isVisible else { return }
        if !isVisible { fade = Fade(shown: false); alphaValue = 0; order(at: place) }
        DragTrace.log("fadeIn from alpha \(alphaValue) phase \(fade.phase)")
        fade.show(at: Self.now, reduceMotion: Self.reduceMotion)
        runFade()
    }

    /// Hides the panel with a short fade; a fadeIn during it wins.
    func fadeOut() {
        guard isVisible, fade.phase == .shown || fade.phase == .showing else { return }
        DragTrace.log("fadeOut from alpha \(alphaValue) phase \(fade.phase)")
        fade.hide(at: Self.now, reduceMotion: Self.reduceMotion)
        runFade()
    }

    private func runFade() {
        step()
        guard fadeTimer == nil, fade.phase == .showing || fade.phase == .hiding else { return }
        let t = Timer(timeInterval: 1.0 / 120, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.step() }
        }
        RunLoop.main.add(t, forMode: .common) // keeps stepping during drags and menus
        fadeTimer = t
    }

    private func step() {
        let t = Self.now
        alphaValue = fade.alpha(at: t)
        guard fade.done(at: t) else { return }
        fade.settle(at: t)
        fadeTimer?.invalidate(); fadeTimer = nil
        if fade.phase == .hidden {
            DragTrace.log("fade done: orderOut")
            away()
            alphaValue = 1
        }
    }
}
