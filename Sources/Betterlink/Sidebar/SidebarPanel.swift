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
        placing = true
        defer { placing = false }
        guard Self.headless else {
            super.order(place, relativeTo: otherWin)
            // Its window in the window server is there only once it is ordered in.
            if place != .out { Self.holdPlace(windowNumber) }
            return
        }
        headlessVisible = place != .out
        if place != .out { Self.holdPlace(windowNumber) }
        Self.watch?(self)
        ordering?(self)
    }

    /// Told each time the panel is ordered in: a click must not bring it in
    /// front of its browser window. Tests count the calls.
    static var holdPlace: (Int) -> Void = { WindowServer.holdPlaceWhenClicked($0) }

    /// Tests: called inside a headless order, where AppKit would set up the
    /// first responder on a real one (`makeFirstResponder` below).
    var ordering: ((SidebarPanel) -> Void)?

    /// In `order(_:relativeTo:)`, ours: the panel is being ordered in or moved
    /// among the windows, which is no reason for any view in it to take the keyboard.
    private var placing = false

    /// What AppKit asks a window before it raises it for a click: no.
    ///
    /// That raise (`-[NSWindow _allowsOrdering]`, then `SLSDoDeferredOrdering`)
    /// ignores the tag `WindowServer.holdPlaceWhenClicked` sets. The sidebar
    /// came over the browser's edge as the mouse went down on blank space, for
    /// 320 ms, and as it came up on a row, for 2 to 22 ms (Nick's clicks over
    /// Jump Desktop, and `CGPostMouseEvent`'s; macOS 27.2.1, 2026-12-15).
    /// Public API doesn't reach it: AppKit undoes `preventWindowOrdering()`
    /// before the press's raise, and the release's comes before `sendEvent`.
    ///
    /// AppKit 27.2.1 asks only where a click, a touch or a modal session's
    /// event would raise the window; `order(_:relativeTo:)` never asks. Its
    /// own pop-up menu windows override this too. A macOS without it never
    /// calls this, and the sidebar then goes back under its window after the
    /// raise (`SidebarInstance.backUnderWindow`).
    @objc(_allowsOrdering) func allowsOrdering() -> Bool { false }

    /// Ordered in with no view holding the keyboard (the panel its own first
    /// responder, as after New Tab's Return or a hide), AppKit gives the
    /// panel's first key view the focus, key window or not: that is the
    /// list's keyboard stop (`SidebarView`), and the white cursor ring showed
    /// on the first Favorite while the person typed in the browser
    /// (Nick, 2026-12-01; traced live: `_selectFirstKeyView` under
    /// `_doOrderWindow`, the panel not key). A view takes the keyboard when
    /// the person clicks it or tabs to it, never because we placed the panel.
    override func makeFirstResponder(_ responder: NSResponder?) -> Bool {
        if Self.refusesFocus(placing: placing, key: isKeyWindow, to: responder, window: self) { return false }
        return super.makeFirstResponder(responder)
    }

    /// Whether a view asked to take the keyboard is refused: while the panel
    /// is placed and isn't the key window. Giving it up (nil, or the panel
    /// itself) is always allowed.
    static func refusesFocus(placing: Bool, key: Bool, to responder: NSResponder?, window: NSWindow) -> Bool {
        guard placing, !key, let responder else { return false }
        return responder !== window
    }

    /// Off the screen at once.
    private func away() {
        headlessVisible = false
        if !Self.headless { super.orderOut(nil) }
        Self.watch?(self)
    }

    /// Holds the rest, cut to the panel's outline by `shape`.
    private let root = NSView()
    /// The system's sidebar material: what is behind the panel, blurred.
    private let effect = NSVisualEffectView()
    private let shape = CAShapeLayer()
    /// The profile color, over the material and under the content.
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

    /// Over the page (SidebarPeek): it comes to the Space in front, the
    /// full-screen one too, and floats over its browser window there.
    static let peekCollection: NSWindow.CollectionBehavior = [.transient, .fullScreenAuxiliary, .moveToActiveSpace, .ignoresCycle]

    /// Over the page rather than beside its window (SidebarPeek): where it
    /// rests, and the side it slides in from as it fades in and out.
    var peekRest: (frame: CGRect, side: SidebarSide)?

    init(contentView content: NSView, peek: Bool = false) {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 280, height: 600),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        // Among the other windows, next to its browser window, never floating
        // over them (SidebarPresence says where).
        level = peek ? .floating : .normal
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
        collectionBehavior = peek ? Self.peekCollection : Self.collection
        watchMenus()

        effect.material = .sidebar
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.autoresizingMask = [.width, .height]
        root.wantsLayer = true
        // The mask on the holder cuts everything in it, the material's
        // backdrop too, as it did when it was on the material itself.
        root.layer?.mask = shape
        root.addSubview(effect)
        tint.wantsLayer = true
        tint.isHidden = true
        tint.autoresizingMask = [.width, .height]
        root.addSubview(tint)
        content.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(content)
        leading = content.leadingAnchor.constraint(equalTo: root.leadingAnchor)
        trailing = content.trailingAnchor.constraint(equalTo: root.trailingAnchor)
        NSLayoutConstraint.activate([
            leading!, trailing!,
            content.topAnchor.constraint(equalTo: root.topAnchor),
            content.bottomAnchor.constraint(equalTo: root.bottomAnchor),
        ])
        contentView = root
    }

    /// Paints the panel: `palette`'s background at its opacity over the
    /// material (nil: the material alone), the material shown only when
    /// `blur` (else what is behind shows as it is). The material takes the
    /// scheme the text wants, so what shows through it leans the same way.
    func setStyle(_ style: SidebarStyle) {
        tint.frame = root.bounds
        effect.frame = root.bounds
        guard let p = style.palette else {
            tint.isHidden = true
            effect.isHidden = false
            effect.appearance = nil
            return
        }
        let bg = p.background
        tint.isHidden = false
        tint.layer?.backgroundColor = CGColor(srgbRed: bg.r, green: bg.g, blue: bg.b, alpha: p.opacity)
        // Solid, nothing shows through: the material would only cost drawing.
        effect.isHidden = p.opacity >= 1 || !style.blur
        effect.appearance = NSAppearance(named: p.wantsDarkScheme ? .darkAqua : .aqua)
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
        let b = root.bounds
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

    /// Called as a mouse button comes up in the panel, before the panel
    /// handles it.
    var onRelease: (() -> Void)?

    static func isRelease(_ type: NSEvent.EventType) -> Bool {
        type == .leftMouseUp || type == .rightMouseUp || type == .otherMouseUp
    }

    static func isPress(_ type: NSEvent.EventType) -> Bool {
        type == .leftMouseDown || type == .rightMouseDown || type == .otherMouseDown
    }

    /// A button went down in the panel and its release hasn't come here yet.
    private var pressed = false
    private var menuTokens: [NSObjectProtocol] = []
    private var releaseWatch: CFRunLoopObserver?

    /// A menu opened by a press in the panel (a right-click's, or the gear's)
    /// takes the rest of the click: the release goes to the menu, never to
    /// `sendEvent`, and macOS raises the panel all the same, so the sidebar
    /// sat over its browser window's edge for as long as the menu was open
    /// (Nick, 2026-11-29). While such a menu is open, the release is caught
    /// where the menu's own loop wakes for it, and the panel goes back under
    /// its window then, as it does for a plain click; again as the menu closes.
    private func watchMenus() {
        let center = NotificationCenter.default
        menuTokens.append(center.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: nil) { [weak self] _ in
            MainActor.assumeIsolated { self?.menuOpened() }
        })
        menuTokens.append(center.addObserver(forName: NSMenu.didEndTrackingNotification, object: nil, queue: nil) { [weak self] _ in
            MainActor.assumeIsolated { self?.menuClosed() }
        })
    }

    deinit {
        menuTokens.forEach(NotificationCenter.default.removeObserver)
        if let watch = releaseWatch { CFRunLoopObserverInvalidate(watch) }
    }

    private func menuOpened() {
        guard pressed, releaseWatch == nil else { return }
        // After the run loop wakes, in every mode (the menu's tracking mode
        // among them): each event the menu gets wakes it, its release too.
        let watch = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.afterWaiting.rawValue, true, 0) { [weak self] _, _ in
            MainActor.assumeIsolated {
                guard let self, NSEvent.pressedMouseButtons == 0 else { return }
                self.released()
            }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), watch, .commonModes)
        releaseWatch = watch
    }

    private func menuClosed() {
        guard pressed || releaseWatch != nil else { return }
        released()
    }

    private func released() {
        pressed = false
        if let watch = releaseWatch { CFRunLoopObserverInvalidate(watch); releaseWatch = nil }
        onRelease?()
    }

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
        // Where `WindowServer.holdPlaceWhenClicked` can't tell it not to (see
        // there), macOS itself brings the panel in front of every window as the button
        // comes up, before the event reaches betterlink (seen live: 6 to 22 ms
        // after the release, with no ordering call in the app). Back under its
        // window first, before the click is handled: a tab row's click takes
        // 30 to 45 ms, and the sidebar showed over the browser's edge for all
        // of it (Nick, 2026-11-29).
        if Self.isRelease(event.type) { pressed = false; onRelease?() }
        if Self.isPress(event.type) { pressed = true }
        super.sendEvent(event)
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
        // Over the page it slides as it fades: from just past its window's edge.
        if let r = peekRest {
            setFrameOrigin(SidebarPeek.slid(r.frame, side: r.side, by: SidebarPeek.slide * (1 - alphaValue)).origin)
        }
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
