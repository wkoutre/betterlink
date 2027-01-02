import AppKit
import BetterlinkCore
import Combine
import SwiftUI
import TabSyncCore

/// One browser window's sidebar: its panel, what it shows, whether it is
/// hidden, and how wide it is. The settings all sidebars share, and what goes
/// on between windows, are SidebarController's.
///
/// Showing and hiding keep four rules (Nick, 2026-11-26), in every browser,
/// wherever the window is: (1) the browser's width with its sidebar closed is
/// where it starts; (2) open, the sidebar and the browser share that frame,
/// the browser's far edge where it was; (3) while open, the person moves and
/// resizes either as they like; (4) closed, the browser takes the pair's frame.
@MainActor
final class SidebarInstance: ObservableObject {
    let window: TrackedWindow
    private unowned let sidebar: SidebarController
    private var tracker: WindowTracker { sidebar.tracker }

    /// What the panel shows. Set only when it differs (see SidebarLook). The
    /// view is told when it changes (`show`), except for new titles alone.
    private(set) var look = SidebarLook.notConnected
    /// Each shown tab's title, by tab id: its row watches its own, so new
    /// titles redraw those titles and nothing else.
    private var titles: [Int: TabTitle] = [:]
    @Published private(set) var placedSide: SidebarSide = .right
    /// Readable colors for the profile color (WCAG AA), or nil for the standard look.
    @Published private(set) var palette: SidebarPalette?
    /// What the sidebar shows of the library: told to the view only when it
    /// differs (`libraryChanged`).
    private(set) var shelf = SidebarShelf()
    /// Which folders this window's sidebar has open: its own, not every
    /// window's of the same Sidebar Profile (`WindowFolders`).
    private(set) var folders: WindowFolders
    private var libraryWatch: AnyCancellable?
    /// The look's match with its saved links resolved (`resolved()`), and
    /// what it was resolved from.
    private var resolution: (match: SidebarLook.Match, links: Int, resolved: SidebarLook.Match)?
    /// How many times the saved links were resolved against the tabs (tests).
    private(set) var resolutions = 0
    /// How wide the sidebar is now. Not published with the rest of the
    /// sidebar: a drag of the edge changes it many times a second, and only
    /// the edge's own view shows it (`edge`), so the drag redraws nothing
    /// else (#50).
    private(set) var width: Double {
        didSet {
            if edge.width != width { edge.width = width }
            let now = SidebarGeometry.isCompact(CGFloat(width))
            if compact != now { compact = now }
        }
    }
    /// Icons only (#51): narrower than the names fit. Published, unlike
    /// `width`, and changed only when the width crosses into or out of it,
    /// so a drag of the edge redraws the sidebar once there, never on the way.
    @Published private(set) var compact: Bool
    let edge: SidebarEdgeWidth
    /// The note that a shortcut worked (`ShortcutToasts`). Its own object,
    /// like `edge`: only the note's view redraws when it comes and goes.
    let toast = SidebarToast()
    /// Hidden with the shortcut or the menu: the window has its space back,
    /// and showing it again makes room again (like collapsing Arc's sidebar).
    private(set) var hidden: Bool
    private(set) var panel: SidebarPanel?
    /// On screen now, beside its window (SidebarPresence).
    private(set) var isShown = false
    /// The window as last reported, to tell what changed.
    var reported: WindowTracker.Target

    /// The width this window's sidebar opens at; `width` is what it has now,
    /// less when the browser couldn't give it all.
    private(set) var chosenWidth: Double
    /// The browser is narrowed for its open sidebar: closing gives it the
    /// pair's frame. Mirrored into the controller's FitMemory, which outlives the app.
    private var paired = false { didSet { if paired { everPaired = true } } }
    /// Its sidebar was open before: its frame is its own by now, no longer
    /// one its browser copied from another window (`FitMemory.before`).
    private var everPaired = false
    /// An open being carried out, until its last call (`answer()`): the
    /// frame the pair occupies (the window's with the sidebar closed), what
    /// the browser was asked for, and when the open's cap is reached
    /// (`WindowSteps.cap`, every call of it included).
    private struct Opening {
        var frame: CGRect
        var asked: CGRect
        var ends: Double
        /// The browser has answered and the sidebar stays open: from here a
        /// change by someone else leaves it open beside their frame (rule 3).
        var answered = false
        /// Its far edge was put back once.
        var corrected = false
        /// Opening with a slide: someone asked for it just now.
        var pressed = false
        /// The browser missed a call of this open.
        var unanswered = false
    }
    private var opening: Opening?
    /// An open nobody pressed for, given up because the browser wasn't
    /// answering: nothing was refused, so the sidebar stays wanted, off the
    /// screen, until the browser answers and it is settled again.
    private(set) var awaitsBrowser = false
    /// How many opens in a row were given up that way: a browser that misses every one
    /// would have its window narrowed and put back over and over, so after
    /// the third the next counts as refused.
    private var postponed = 0
    private static let mostPostponed = 3
    /// Has the browser asked to say when it answers, and this window settled
    /// then (`BrowserWatcher.missed`). Tests set their own.
    var askBrowser: (() -> Void)?
    /// Whether the browser has yet to answer that, in a test, which has no
    /// `BrowserWatcher` to know it.
    var browserStalled: (() -> Bool)?
    /// A refused open's window on its way back to the frame it had: a press
    /// meanwhile is held until it is there (the last press wins).
    private var restoring: CGRect?
    /// A new width (`refit`) closing the pair before it opens again: the
    /// frame it is closing to.
    private var refitting: CGRect?
    /// A hide being carried out: the frame it is closing to.
    private var closing: CGRect?

    /// Shows the note saying why a sidebar didn't open (SidebarNotice), over
    /// its window. Tests record it instead.
    static var tell: (SidebarNotice, CGRect) -> Void = { notice, window in
        SidebarNoticeWindow.shared.show(notice.text, over: window)
    }

    init(window: TrackedWindow, sidebar: SidebarController, hidden: Bool, width: Double, folders: [UUID: Bool] = [:]) {
        self.window = window
        self.folders = WindowFolders(open: folders)
        self.sidebar = sidebar
        self.hidden = hidden
        compact = SidebarGeometry.isCompact(CGFloat(width))
        self.width = width
        edge = SidebarEdgeWidth(width)
        chosenWidth = width
        reported = window.target
        cornerDisplay = display(for: window.target.frame)?.number
        self.folders.follow(SidebarLibraryModel.shared.library)
        shelf = shelf.next(self.folders.applied(to: SidebarLibraryModel.shared.library), ref: nil)
        readCorner("followed")
        // Told with the new library before it is published (@Published), in
        // the same turn: an edit's animation (withAnimation) covers the redraw.
        libraryWatch = SidebarLibraryModel.shared.$library.dropFirst().sink { [weak self] library in
            self?.libraryChanged(library)
        }
    }

    /// The library changed (here, from the command, or from another Mac): the
    /// sidebar is painted again if its profile's theme did, and redrawn only
    /// if what it shows of the library did (`SidebarShelf`).
    func libraryChanged(_ library: SidebarLibrary) {
        restyle(library: library)
        let was = folders
        folders.follow(library)
        // The file opened or closed a folder for every window (the command line).
        if folders.open != was.open { sidebar.remember(folders: self, in: library) }
        let next = shelf.next(folders.applied(to: library), ref: look.match?.profile?.ref)
        guard next != shelf else { return }
        objectWillChange.send()
        shelf = next
    }

    /// Opens or closes folders in this window's sidebar, from a click in it.
    func setOpen(_ change: SidebarOpenChange) { sidebar.setOpen(change, from: self) }

    /// A click in this window's sidebar (`SidebarController.setOpen`).
    func applyOpen(_ change: SidebarOpenChange, in library: SidebarLibrary) {
        folders.apply(change, in: library)
        libraryChanged(library)
    }

    /// A click in another window's sidebar: this one keeps what it shows.
    func absorbOpen(_ change: SidebarOpenChange, in library: SidebarLibrary) {
        folders.absorb(change, in: library)
    }

    /// The look's match with the profile's saved links resolved against the
    /// window's tabs (`Match.resolving`): worked out again only when the
    /// window's tabs or held tabs, or the profile's saved links, changed. Not
    /// on every redraw: a drag over the rows, a pick, the cursor, a folder
    /// opening change none of them (#50).
    func resolved() -> SidebarLook.Match? {
        guard let match = look.match else { return nil }
        if let r = resolution, r.links == shelf.links, r.match == match { return r.resolved }
        let resolved = match.resolving(shelf.profile)
        resolution = (match, shelf.links, resolved)
        resolutions += 1
        return resolved
    }

    // MARK: - The window's corner

    /// The radius of this window's corners: what the seam's notches and the
    /// sidebar's outer corners are cut for. From the window server
    /// (`WindowServer.cornerRadius`), or the fallback while it has never said.
    private(set) var cornerRadius = SidebarSeam.fallbackRadius
    /// The last radius the window server gave for this window.
    private var cornerRead: CGFloat?
    /// The display the window was on when its corner was last read.
    private var cornerDisplay: CGDirectDisplayID?

    /// Asks the window server once: when the window is first followed, when
    /// it enters or leaves full screen, and each time it comes to rest (the
    /// moment it leaves full screen the window server may not have its
    /// corner back yet). Never per frame or on a timer. A read that gives
    /// nothing keeps the last one that did (`SidebarSeam.radius(read:lastRead:)`).
    func readCorner(_ why: String) {
        let began = CACurrentMediaTime()
        let read = WindowServer.cornerRadius(window.number)
        let ms = (CACurrentMediaTime() - began) * 1000
        let radius = SidebarSeam.radius(read: read, lastRead: cornerRead)
        if DragTrace.enabled {
            let nothing = WindowServer.cornersUnreadBecause ?? "the window server gave no radius between 4 and 40 pt"
            let from = read != nil ? "from the window server" : cornerRead != nil ? "kept from the last read (\(nothing))" : "the fallback (\(nothing))"
            DragTrace.log(String(format: "corner: window %u (%@) radius %.2f pt %@, read in %.3f ms (%@)", window.number, window.target.appName,
                                 Double(radius), from, ms, why))
        }
        if let read { cornerRead = read }
        // The same radius: the panel is left as it is.
        guard radius != cornerRadius else { return }
        cornerRadius = radius
        follow() // a panel on screen takes the new shape now
    }

    /// The window is no longer followed: its sidebar goes. One that closed
    /// has nothing to give back.
    func close(closed: Bool) {
        if closed { resizing = nil } else { endResize() } // a window that is gone is not read again
        outsideMove?.cancel()
        edgeTimer?.invalidate()
        edgeTimer = nil
        pairTimer?.invalidate()
        pairTimer = nil
        restoring = nil
        refitWait = nil
        systemSlack = 0
        if closed { slideRun = nil; steps = nil; glide = nil; glideSteps = nil; afterSteps = nil; opening = nil; refitting = nil; closing = nil; stopTicker() } else { giveSpaceBack() }
        releaseFlag()
        panelTokens.forEach(NotificationCenter.default.removeObserver)
        panelTokens = []
        keyMonitors.values.forEach(NSEvent.removeMonitor)
        keyMonitors = [:]
        panel?.orderOut(nil)
        panel = nil
        peekPanel?.orderOut(nil)
        peekPanel = nil
        isShown = false
        // A closed window's sidebar leaves the screen now, not when this turn
        // of the main thread ends: AppKit hands window ordering to the window
        // server with the next Core Animation commit, and the rest of the turn
        // (pairing again, arranging, asking the browser about its other
        // windows while it is busy closing) held it back 19 to 68 ms
        // (MAC-MINI-16 trace, 2026-12-11).
        if closed { CATransaction.flush() }
        DragTrace.log("closed: sidebar of window \(window.number) ordered out")
    }

    /// A window of 56 tabs changing their titles brings a new look every 2 s
    /// with another app in front, and every title in it new. Working the
    /// whole sidebar out again for that (every row, folder and Favorite, and
    /// each row's menu) was most of what the app spent: new titles alone go
    /// to the titles' rows (`TabTitle`), and the view is told nothing.
    func show(_ new: SidebarLook) {
        guard new != look else { return }
        if !look.differsOnlyInTitles(from: new) { objectWillChange.send() }
        look = new
        restyle()
        // Another browser profile: told above with the look.
        shelf = shelf.next(folders.applied(to: SidebarLibraryModel.shared.library), ref: new.match?.profile?.ref)
        var kept: [Int: TabTitle] = [:]
        for t in new.match?.window?.tabs ?? [] {
            guard let title = titles[t.id] else { continue }
            title.update(t.title, active: t.active)
            title.rename(name(of: t))
            kept[t.id] = title
        }
        titles = kept
    }

    /// The note that one of the sidebar's shortcuts worked.
    func showToast(_ t: ShortcutToast, at position: ShortcutToasts.Position) {
        toast.show(t, at: position)
    }

    /// The name you gave `tab`, if you did (`TabNamesModel`).
    func name(of tab: BrowserTab) -> String? {
        guard let s = look.match?.session else { return nil }
        return TabNamesModel.shared.name(tab.id, in: s)
    }

    /// A tab was renamed, here or by `betterlink tabs rename`: its row's title says so.
    func namesChanged() {
        for t in look.match?.window?.tabs ?? [] { titles[t.id]?.rename(name(of: t)) }
    }

    /// The title a row of this tab shows, kept up to date by `show`. Made
    /// from the newest look, not from `tab`: after new titles alone the view
    /// keeps the tab list it last drew, and a lazy row built later (scrolled
    /// to) is made from that list.
    func title(of tab: BrowserTab) -> TabTitle {
        if let title = titles[tab.id] { return title }
        let title = TabTitle(current(tab).title, name: name(of: tab))
        titles[tab.id] = title
        return title
    }

    /// The tab as the browser last said, its title included: a row's actions
    /// were made when the row was last drawn, which new titles don't do.
    func current(_ tab: BrowserTab) -> BrowserTab {
        look.match?.window?.tabs.first { $0.id == tab.id } ?? tab
    }

    // MARK: - Show and hide as one slide

    /// The shortcut and the menu item: hide the sidebar, the browser taking the
    /// pair's frame, or show it in the browser's frame.
    func toggle() {
        refitWait = nil
        systemSlack = 0
        DragTrace.log("toggle: window \(window.number) hidden \(hidden) -> \(!hidden)")
        if hidden { slideIn() } else { slideOut() }
    }

    /// The shortcut pressed while the sidebar waits for its browser
    /// (`awaitsBrowser`): nothing shows, so the press asks for it, and this
    /// open is answered as any pressed one.
    func openNow() {
        refitWait = nil
        systemSlack = 0
        slideIn()
    }

    /// A slide in progress: where the sidebar's outer edge is, and the
    /// browser's frames closed and open. Only the panel slides, revealed up to
    /// where the browser really is; the browser is moved by `steps`.
    private struct SlideRun {
        var slide: SidebarSlide
        var side: SidebarSide
        var outer: CGFloat
        var hiddenWindow: CGRect
        var shownWindow: CGRect
        var frames = 0, started = CACurrentMediaTime(), worstGap: CGFloat = 0
        /// The window's seam edge as last seen, and when it was last seen to move.
        var lastEdge: CGFloat?, movedAt: Double?
    }
    private var slideRun: SlideRun?

    /// The browser on its way somewhere, one Accessibility call at a time,
    /// each waited for on screen (`WindowSteps`), and what follows once it is
    /// there. Never a call per frame: on macOS 27 each call is animated, and
    /// the next one cuts it short where it has got to.
    private var steps: WindowSteps?
    /// The longest a call of the last steps took to land.
    private var lastSlowest = 0.0
    /// The last steps ended at their cap, not where they were going.
    private var lastCapped = false
    /// The last steps ended because the window stopped short (`WindowSteps.stoppedShort`).
    private var lastStoppedShort = false
    /// The width this window's browser was seen to stop at when asked
    /// narrower, opening: its minimum as far as anything has shown. It
    /// shapes the next open (`WindowSteps.stops`: a window already that
    /// narrow that doesn't move when asked twice has stopped there, refused
    /// for want of room at once, not at the cap), and never skips asking the
    /// browser. Seen narrower since (the person resized it), it is forgotten.
    private var stops: CGFloat?
    private var afterSteps: (() -> Void)?
    private var ticker: Timer?
    /// This slide's record, with BETTERLINK_TRACE (`MotionTrace`).
    private var motion: MotionRecorder?

    /// The browser's enhanced user interface held off for this window's
    /// motion (`EnhancedUI`), from right before its first set until its
    /// final target has landed; and whether the flag is off now, so its sets
    /// aren't animated by it.
    private var holdsFlag = false
    private(set) var flagOff = false

    /// Holds the flag off, right before a set is sent. Once per motion.
    private func holdFlag() {
        guard !holdsFlag else { return }
        holdsFlag = true
        flagOff = EnhancedUI.shared.hold(window.target.pid, by: self).off
    }

    /// The motion is over: the flag goes back to what it was. `wait`: how
    /// long the call may wait for the browser (quitting has its bound).
    /// Quitting or turning off (`within`): one set back at most, and each
    /// call only when it can end within the bound (`EnhancedUI.release`).
    func releaseFlag(wait: Double = AXWindow.callLimit, within: (() -> Bool)? = nil) {
        guard holdsFlag else { return }
        holdsFlag = false
        if let within {
            EnhancedUI.shared.release(window.target.pid, by: self, wait: wait, retries: 0, sets: within, readsBack: within)
        } else {
            EnhancedUI.shared.release(window.target.pid, by: self, wait: wait)
        }
    }

    /// Released once nothing of this window is moving: no steps, no drag of the edge.
    private func releaseFlagIfIdle() {
        if steps == nil, glide == nil, resizing == nil { releaseFlag() }
    }

    /// Reduce Motion, and the clock. Tests set their own and step the slide
    /// and the browser's moves tick by tick (`stepSlide`), as the timer does.
    var reducesMotion: () -> Bool = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    var clock: () -> CFTimeInterval = CACurrentMediaTime
    /// Whether the person is dragging the window now: the window tracker's
    /// live drag, unless a test sets its own.
    var isDragged: (() -> Bool)?
    /// Waiting on the main thread, for quitting, which has no later.
    var pause: (Double) -> Void = AXWindow.sleep
    /// An open without a slide is under way (a new width, a window followed
    /// or back from full screen): for the guard, which checks the panel is
    /// never shown over the browser then.
    var opensWithoutSlide: Bool { opening != nil && slideRun == nil }

    /// The panel sliding, or the browser being moved.
    var sliding: Bool { slideRun != nil || steps != nil || glide != nil || refitWait != nil }

    /// The browser moved with the slide, frame by frame, its far edge kept
    /// (`WindowGlide`), while its sets land at once; then the steps that end
    /// the motion from where it is (`glideSteps`, made at the hand-over).
    private var glide: WindowGlide?
    private var glideSteps: ((WindowGlide.Handover) -> WindowSteps)?
    private var glideDeadline: Double?
    /// A glide's probe, or every call of steps, landed at once: this window's sets do (`WindowGlide.proven`,
    /// `WindowSteps.landedAtOnce`). A glide that found them animated or late (`WindowGlide.slow`) gives way
    /// for its own motion only and clears this: the next motion probes again, and glides if they land at once.
    /// Never given up for good (MINI-16, 1df43a3: one late set, and every motion after was the two steps).
    private var setsInstant = false

    /// The right edge of the displays side by side at `frame`'s height.
    private func rightEdge(of frame: CGRect) -> CGFloat? { SidebarGeometry.span(at: frame, of: Displays.all.map(\.frame))?.upperBound }

    /// The glide's call in flight, as steps that take it over wait for it (`WindowSteps.after`).
    private var glideInFlight: WindowSteps? {
        guard let g = glide, let make = glideSteps else { return nil }
        let h = g.handover(seen: onScreenFrame, takenOver: true)
        switch h {
        case .none: return nil
        case .waits(let w): return w
        case .holds: return make(h)
        }
    }

    /// The window as the window server shows it. Accessibility can read back
    /// a size or position before it is on screen (on macOS 27 at once, while
    /// the change is still animating), so what is on screen decides.
    private var onScreenFrame: CGRect { AXWindow.shownFrame(of: window.handle) ?? window.target.frame }

    /// The browser window as it shows now, without the sidebar: what Find a
    /// Tab opens over.
    var browserFrame: CGRect { onScreenFrame }

    /// The browser's frame when the sidebar closes from a browser at `b` (rule 4).
    private func closedFrame(from b: CGRect, side: SidebarSide) -> CGRect {
        SidebarGeometry.closed(browser: b, width: CGFloat(width), side: side, displays: Displays.all.map(\.frame))
    }

    /// `pair` moved onto the displays, as a closing pair is.
    private func onDisplays(_ pair: CGRect) -> CGRect {
        SidebarGeometry.closed(browser: pair, width: 0, side: placedSide, displays: Displays.all.map(\.frame))
    }

    /// The browser's frame with its sidebar closed while betterlink is still
    /// carrying something out, nil when nothing is (then the pair as it is
    /// on screen decides, rule 4). The browser isn't where it is going yet,
    /// so a frame worked out from where it is would be wrong (review F1: a
    /// hide 50 ms into an open by `settle` widened a 1028 pt window to 1299):
    /// a new width closing the pair (`refit`), an open, or a hide: the frame
    /// it closes to, or opens in (rule 2).
    private var closedUnderWay: CGRect? { refitting ?? opening?.frame ?? closing }

    /// Moves the browser to `frame`, its far edge (away from `keep`) where
    /// `frame` has it whatever width it takes, then does `then`.
    /// `widest`: opening, the widest the browser may stop at and leave the
    /// sidebar its least width (`WindowSteps.widest`). `deadline`: when a
    /// show or hide is capped (`WindowSteps.cap`); with one, a change by
    /// someone else meanwhile ends it, and `then` is not done: `takenByOther()` is.
    /// `retreats`: false when giving space back (`WindowSteps.retreats`).
    /// `glides`: a show or hide with its slide: while the browser's sets land
    /// at once (its enhanced UI off, and not seen to animate), it is moved
    /// with the slide frame by frame (`WindowGlide`), and `WindowSteps`
    /// finish from where it is.
    private func move(to frame: CGRect, keep: SidebarSide?, widest: CGFloat? = nil, retreats: Bool = true, patience: Double = WindowSteps.timeout,
                      deadline: Double? = nil, glides: Bool = false, then: @escaping () -> Void = {}) {
        // Opening (only an open has `widest`): what this window's browser was seen to stop at.
        // Else what any window of this browser was seen to stop at: Dia and Chrome hold all of theirs at 500 pt.
        let stops = widest == nil ? nil : self.stops ?? Self.provenWidths.minimum(window.target.bundleId)
        let plain = { (h: WindowGlide.Handover) -> WindowSteps in
            switch h {
            case .none: WindowSteps(target: frame, keep: keep, widest: widest, retreats: retreats, deadline: deadline, stops: stops)
            case .holds(let r): WindowSteps(target: frame, keep: keep, widest: widest, retreats: retreats, deadline: deadline, stops: stops, resuming: r)
            case .waits(let w): WindowSteps(target: frame, keep: keep, widest: widest, retreats: retreats, deadline: deadline, stops: stops, after: w)
            }
        }
        let slack = systemSlack
        // A refit's: the system settling the window by a point or two meanwhile is no one's move (`systemSlack`).
        let make = { (h: WindowGlide.Handover) -> WindowSteps in
            var s = plain(h)
            s.slack = slack
            return s
        }
        if glides, let keep, let run = slideRun {
            if var g = glide {
                // Turned back mid-glide: the same glide goes on with the slide.
                g.retarget(closed: run.hiddenWindow, open: run.shownWindow)
                glide = g
                glideSteps = make
                glideDeadline = deadline
                afterSteps = then
                return
            }
            // Its far edge where it is at both ends of the slide (a pair moved back on screen at closing isn't).
            let far = { (r: CGRect) in keep == .left ? r.maxX : r.minX }
            if steps == nil, !SidebarGeometry.same(onScreenFrame, frame), abs(far(run.hiddenWindow) - far(run.shownWindow)) < 1 {
                holdFlag()
                // Not with Reduce Motion: the slide is over at once, and a glide's one frame would be the whole
                // way, which an animating browser cuts short between its size and its position.
                // Until this window's sets are seen to land at once, the glide's first frame is a probe of its
                // size alone; a window that can only widen toward the sidebar by moving first waits for that.
                let right = rightEdge(of: onScreenFrame)
                let growsInPlace = frame.width <= onScreenFrame.width + 0.5 || right.map { onScreenFrame.minX + frame.width <= $0 + 0.5 } ?? false
                // A left show of a window already no wider than its browser was seen to stop at: the steps' size
                // alone, which leaves it where it is, so the refusal comes at once (`stops`). A glide's position
                // would go first and move it.
                let atStop = keep == .left && frame.width < onScreenFrame.width - 0.5 && stops.map { onScreenFrame.width <= $0 + 0.5 } ?? false
                if flagOff, !reducesMotion(), !atStop, setsInstant || growsInPlace {
                    glide = WindowGlide(closed: run.hiddenWindow, open: run.shownWindow, side: keep, right: right, proven: setsInstant)
                    glide?.slack = slack
                    glideSteps = make
                    glideDeadline = deadline
                    afterSteps = then
                    stepWindow()
                    runTicker()
                    return
                }
            }
        }
        let earlier = glideInFlight ?? steps
        glide = nil
        glideSteps = nil
        steps = WindowSteps(target: frame, keep: keep, widest: widest, retreats: retreats, deadline: deadline, stops: stops,
                            after: earlier)
        steps?.patience = patience
        steps?.slack = slack
        afterSteps = then
        stepWindow()
        runTicker()
    }

    /// The end of a show, a hide or a refusal, or a cap: `frame`, betterlink's
    /// final target for the window, sent once more whole (`WindowSteps.resends`),
    /// after every other call of betterlink's to it, so any of those still on
    /// its way lands before it. From then on whatever the window does is
    /// someone else's, and stands: nothing is sent to it again because it
    /// changed. `watching`: nothing of betterlink's can still be on its way
    /// (the last steps weren't capped, nor a drag's, which lets calls go),
    /// so someone else's change meanwhile ends it as it ends any steps.
    /// `settling`: every size held still before it counts (`WindowSteps.settles`).
    private func resend(_ frame: CGRect, watching: Bool, settling: Bool = false, then: @escaping () -> Void = {}) {
        steps = WindowSteps(target: frame, keep: nil, resends: true, watches: watching, settles: settling)
        steps?.slack = systemSlack
        afterSteps = then
        stepWindow()
        runTicker()
    }

    /// When a show or a hide begun now is capped.
    private var cap: Double { clock() + WindowSteps.cap }

    private func runTicker() {
        guard sliding, ticker == nil else { return }
        let t = Timer(timeInterval: 1.0 / 120, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.stepSlide() }
        }
        RunLoop.main.add(t, forMode: .common)
        ticker = t
    }

    private func stopTicker() {
        ticker?.invalidate()
        ticker = nil
    }

    /// Starts this slide's record (`MotionTrace`).
    private func beginMotion(_ run: SlideRun) {
        guard MotionTrace.enabled, let panel else { return }
        motion?.finish()
        let w = CGFloat(width)
        motion = MotionRecorder(window: panel, dir: run.slide.phase == .hiding ? "out" : "in", side: run.side, outer: run.outer, width: w,
                                hidden: run.hiddenWindow, shown: run.shownWindow, started: clock(), ends: run.slide.ends,
                                sample: { [weak self] t in self?.motionSample(target: t) },
                                browser: { [weak self] in self.flatMap { AXWindow.shownFrame(of: $0.window.handle) } })
    }

    private func motionSample(target t: Double) -> MotionRecorder.Sample? {
        guard let run = slideRun else { return nil }
        let now = clock()
        let p = run.slide.progress(at: t)
        return .init(progressTarget: p, progressNow: run.slide.progress(at: now),
                     inner: SidebarSlide.innerEdge(outerEdge: run.outer, width: CGFloat(width), side: run.side, progress: p),
                     reveal: panel?.reveal, sliding: true)
    }

    /// One tick: the browser's next call once its last is on screen, then the
    /// panel's slide.
    func stepSlide() {
        motion?.tickBegan()
        defer { motion?.tickEnded() }
        stepRefitWait()
        stepWindow()
        stepPanel()
        if resizing != nil { follow() } // mid-drag the panel follows the window's real edge, tick by tick
        revealOpening()
        if !sliding { stopTicker() }
    }

    /// An open without a slide (a new width, a window followed or back from
    /// full screen): the panel is shown beside the frame the browser was
    /// asked for, and until the browser has made room it is revealed only up
    /// to where the browser really is, as a slide's is (`stepPanel`): a slow
    /// or unmoving browser shows no panel over its content (the guard's
    /// panel property, seed 20261126 case 408: a new width's open lay 281 pt
    /// over a late browser for over 0.9 s). Its whole shape, the seam's
    /// notches included, once the browser's edge is at its inner edge.
    /// `ordering`: the panel is about to be ordered in: masked first, so it
    /// is never drawn whole over the browser for a moment (a browser that
    /// reads back the size asked before it takes it has the panel placed
    /// beside that frame, over itself).
    private func revealOpening(ordering: Bool = false) {
        guard slideRun == nil, let panel else { return }
        guard opening != nil, panel.isVisible || ordering, let real = AXWindow.shownFrame(of: window.handle) else {
            if panel.reveal != nil { panel.reveal = nil }
            return
        }
        let left = panel.attachedSide == .left
        let edge = left ? real.minX : real.maxX
        let inner = left ? panel.frame.maxX - panel.reach : panel.frame.minX + panel.reach
        let short = left ? edge < inner - 0.5 : edge > inner + 0.5
        if short { panel.reveal(to: edge, atWindow: true) } else if panel.reveal != nil { panel.reveal = nil }
    }

    /// Where this window's frames go in one call each (`Command.setBounds`):
    /// its browser's extension, when it is paired with one of that
    /// extension's windows and runs the command. Only Chromium browsers
    /// (they name their brands), whose `chrome.windows.update` was measured
    /// to land a frame whole (MAC-MINI-16, 2026-12-11).
    private var oneCallRoute: (session: BrowserSession, windowId: Int)? {
        guard let m = look.match, let wid = m.window?.id,
              let s = TabsModel.shared.sessions.first(where: { $0.id == m.session.id }),
              s.can(.setBounds), !s.brands.isEmpty else { return nil }
        return (s, wid)
    }

    /// The narrowest every browser's windows have been seen (`ProvenWidths`).
    /// What each browser app has shown it can do, kept for the app's life. Tests that
    /// stand in a fresh browser forget it with `forgetProvenWidths()`.
    private static var provenWidths = ProvenWidths()
    static func forgetProvenWidths() { provenWidths = ProvenWidths() }

    private func stepWindow() {
        if var g = glide {
            let now = clock()
            // A hide's frames are aimed ahead by the browser's own latency (`SidebarSlide.browserProgress`).
            let q = slideRun.map { $0.slide.browserProgress(at: now) } ?? 1
            let end = slideRun.map { $0.slide.done(at: now) } ?? true
            let seen = onScreenFrame
            Self.provenWidths.saw(window.target.bundleId, width: seen.width)
            // Which way the slide goes: a hide aimed ahead starts short of 1, and its first frame still goes with the press.
            let heading = slideRun.flatMap { r -> Bool? in r.slide.phase == .showing ? true : r.slide.phase == .hiding ? false : nil }
            var call = g.step(seen: seen, now: now, progress: q, end: end, deadline: glideDeadline, heading: heading)
            let sending = call != nil
            // Through the browser's extension, the frame's calls go as one (`oneFrame`), which lands as
            // one frame: Accessibility's two can show apart for a refresh, the far edge out by the step.
            // Only down to a width this browser has been seen at: Dia's extension goes below its minimum.
            if let route = oneCallRoute, let h = Displays.primaryHeight,
               Self.provenWidths.allows(window.target.bundleId, width: min(g.open.width, g.closed.width)) {
                var calls: [WindowSteps.Call] = []
                while let c = call {
                    calls.append(c)
                    // Taken as asked: the window server says what the browser did (a frame not
                    // landing in time ends the glide, and the steps finish it).
                    if case .size(let f) = c { call = g.next(width: f.width) } else { call = g.next(width: nil) }
                }
                if !calls.isEmpty {
                    let r = WindowGlide.oneFrame(calls, from: seen, mainScreenHeight: h)
                    let t0 = CACurrentMediaTime()
                    // The browser's answer that it has set the frame is the first sign that it follows the slide:
                    // a show leads from it (`SidebarSlide.leads`), not from the refresh that shows the frame (Dia,
                    // MAC-MINI-16, 2026-12-11: answered at 34.8 ms from the press, seen moved by a tick at 49.1).
                    let was = SidebarGeometry.ax(fromCocoa: seen, mainScreenHeight: h)
                    let moves = abs(r.minX - was.minX) > 0.5 || abs(r.width - was.width) > 0.5
                    TabsModel.shared.send(.setBounds(windowId: route.windowId, frame: WindowBounds(left: r.minX, top: r.minY, width: r.width, height: r.height)),
                                          to: route.session) { [weak self] ok in
                        guard ok, moves, let self, var run = self.slideRun, run.slide.phase == .showing else { return }
                        run.movedAt = self.clock()
                        self.slideRun = run
                    }
                    for c in calls { motion?.call(c, sent: t0, back: CACurrentMediaTime()) }
                }
            }
            // Every call of a frame in one go, within one display refresh: a size and a position sent
            // together land as one frame. The width read back after a size places the far edge.
            while let c = call {
                holdFlag()
                let t0 = CACurrentMediaTime()
                AXWindow.send(c, to: window.handle)
                motion?.call(c, sent: t0, back: CACurrentMediaTime())
                var w: CGFloat?, unanswered = false
                // Read back at once. A read that got no answer in time (the browser busy) is no width: the window
                // server says what the size did.
                if case .size = c {
                    let r0 = CACurrentMediaTime()
                    let read = window.handle.size()
                    motion?.read(sent: r0, back: CACurrentMediaTime())
                    if let read, !window.handle.missed { w = read.width } else { unanswered = true }
                }
                call = g.next(width: w, unanswered: unanswered)
            }
            if sending {
                // Lateness is counted from when the calls returned: a browser that took long to answer one (its main
                // thread busy) landed it meanwhile.
                let back = clock()
                g.sent(at: back)
                if back - now > WindowGlide.instant {
                    DragTrace.log(String(format: "glide: window %d calls took %.0f ms to return", window.number, (back - now) * 1000))
                }
            }
            guard g.done else { glide = g; return }
            glide = nil
            // Slow: this motion's rest is the steps', and the next probes again. Never for good.
            if g.slow { setsInstant = false } else if g.proven { setsInstant = true }
            DragTrace.log("glide: window \(window.number) \(g.interrupted ? "moved by someone else" : g.slow ? "slow: sets animated or late (\(g.late) late frames in a row), this motion only" : g.capped ? "capped" : "done") at \(onScreenFrame)")
            let make = glideSteps
            glideSteps = nil
            if g.interrupted {
                afterSteps = nil
                takenByOther()
                return releaseFlagIfIdle()
            }
            let h = g.handover(seen: onScreenFrame)
            DragTrace.log("glide: window \(window.number) hands over: \({ switch h { case .none: "afresh"; case .holds: "as after a size"; case .waits: "waiting for its call" } }())")
            steps = make?(h)
        }
        guard var s = steps else { return }
        if let call = s.step(seen: onScreenFrame, now: clock()) {
            // Always Accessibility: its size keeps to the browser's own minimum, which the extension's
            // `setBounds` doesn't (Dia 1.60.1 holds 500 pt against one and takes 220 from the other; Nick,
            // 2026-12-11: respect it).
            holdFlag()
            AXWindow.send(call, to: window.handle)
            if window.handle.missed { opening?.unanswered = true }
        }
        guard s.done else { steps = s; return }
        DragTrace.log("steps: window \(window.number) to \(s.target) done at \(onScreenFrame)\(s.capped ? ", capped" : "")\(s.interrupted ? ", interrupted" : "")\(s.stoppedShort ? ", stopped short" : "")")
        steps = nil
        if s.landedAtOnce { setsInstant = true }
        lastSlowest = s.slowest
        lastCapped = s.capped
        lastStoppedShort = s.stoppedShort
        let then = afterSteps
        afterSteps = nil
        if s.interrupted { takenByOther() } else { then?() }
        if steps == nil, glide == nil { restFrame = hidden ? nil : onScreenFrame; systemSlack = 0 }
        releaseFlagIfIdle()
    }

    /// Someone else moved or resized the window while betterlink was moving
    /// it (the person, or another app: `WindowSteps.interrupted`): nothing
    /// more is sent, and their frame stands. An open not yet answered is
    /// given up, the sidebar closed; a hide, or a refused open going back,
    /// ends where the window is; an open sidebar stays open beside it (rule 3).
    /// A press held meanwhile goes with it: theirs is the latest word.
    private func takenByOther() {
        DragTrace.log("moved by someone else: window \(window.number) at \(onScreenFrame), left there")
        // Theirs, at rest from here: not weighed later as a resize of the person's (`settle`).
        defer { restFrame = hidden ? nil : onScreenFrame }
        // The refit's slack ends with it (`systemSlack`): a glide let go returns before its steps' end clears it.
        systemSlack = 0
        let giveUp = opening.map { !$0.answered } ?? false
        opening = nil
        refitting = nil
        closing = nil
        if restoring != nil { restoring = nil; hidden = true }
        if giveUp { hidden = true; sidebar.refused(self) }
        if hidden {
            closePanelNow()
            unpair()
        } else if slideRun != nil {
            slideRun = nil
            panel?.reveal = nil
        }
        layout()
    }

    /// The panel gone at once, mid-slide too. Ordered out first, and only
    /// then its mask lifted for the next show: the mask change is committed
    /// at once (`SidebarPanel.reshape`), so lifted first it drew the whole
    /// panel over the browser until the order-out (Nick on 0.3.27; live on
    /// 3d5c1e4, a 280 pt flash 220 ms after the slide had hidden the panel).
    private func closePanelNow() {
        slideRun = nil
        panel?.hideNow()
        panel?.reveal = nil
        isShown = false
    }

    /// Hides (rule 4): the browser takes the pair's frame, read off the screen
    /// now, wherever the two have been moved or resized since. Capped
    /// (`WindowSteps.cap`), and ended by sending that frame once more.
    private func slideOut() {
        endResize() // hiding mid-drag: the drag ends here
        hidden = true
        // A refused open still going back: it stays closed once there.
        if restoring != nil { return }
        // In native full screen: nothing is sent now; the space goes back when the window leaves it (`settle`).
        if window.target.fullScreen, paired, !sliding, closedUnderWay == nil { return layout() }
        // An open or a new width still under way: closed in the frame it began in.
        let underWay = closedUnderWay
        opening = nil
        refitting = nil
        let ends = cap
        if var run = slideRun { // turning back mid-show
            run.slide.hide(at: clock(), reduceMotion: reducesMotion())
            slideRun = run
            let back = run.hiddenWindow
            closing = back
            return move(to: back, keep: run.side, retreats: false, deadline: ends, glides: true) { [weak self] in self?.closed(at: back) }
        }
        guard paired else { return layout() }
        // Out of sight (another Space, minimized): no slide to watch.
        guard isShown, let panel, panel.isVisible else {
            let back = underWay ?? closedFrame(from: onScreenFrame, side: placedSide)
            closing = back
            move(to: back, keep: nil, retreats: false, deadline: ends) { [weak self] in self?.closed(at: back) { self?.unpair() } }
            return layout()
        }
        let side = panel.attachedSide
        let b = onScreenFrame
        let back = underWay ?? closedFrame(from: b, side: side)
        closing = back
        let outer = side == .left ? panel.frame.minX : panel.frame.maxX
        var run = SlideRun(slide: SidebarSlide(shown: true), side: side, outer: outer, hiddenWindow: back, shownWindow: b)
        run.slide.hide(at: clock(), reduceMotion: reducesMotion())
        slideRun = run
        beginMotion(run)
        move(to: back, keep: side, retreats: false, deadline: ends, glides: true) { [weak self] in self?.closed(at: back) }
        stepPanel()
    }

    /// A hide's calls are over (landed, or capped): its frame sent once more, and the hide is done.
    private func closed(at back: CGRect, then: (() -> Void)? = nil) {
        if lastCapped { DragTrace.log("hide: window \(window.number) not at \(back) within \(WindowSteps.cap) s (at \(onScreenFrame)): sent once more") }
        resend(back, watching: !lastCapped) { [weak self] in
            self?.closing = nil
            then?()
        }
    }

    /// Shows (rule 2): the sidebar opens in the browser's frame, the browser
    /// narrowing from that side, the reverse of a hide.
    private func slideIn() {
        hidden = false
        // A refused open still going back: it opens once there (restored()).
        if restoring != nil { return }
        if var run = slideRun { // turning back mid-hide: open in the frame it was closing to (rule 2)
            closing = nil
            let browser = SidebarGeometry.opened(run.hiddenWindow, width: CGFloat(width), side: run.side)
            let panel = placePanel(placement(beside: browser))
            run.outer = run.side == .left ? panel.frame.minX : panel.frame.maxX
            run.shownWindow = browser
            run.slide.show(at: clock(), reduceMotion: reducesMotion())
            slideRun = run
            let o = Opening(frame: run.hiddenWindow, asked: browser, ends: cap, pressed: true)
            opening = o
            return move(to: browser, keep: run.side, widest: run.hiddenWindow.width - least, deadline: o.ends,
                        glides: true) { [weak self] in
                self?.answer()
            }
        }
        let t = window.target
        // Out of sight (another Space, minimized, full screen): it opens
        // without a slide, where that applies, and shows when its window does.
        guard !t.fullScreen, !t.minimized, !t.appHidden, sidebar.isOnScreen(window) else { settle(t); layout(); return }
        let from = closedUnderWay ?? onScreenFrame
        closing = nil
        open(from: from, slide: true)
        layout() // the list is on screen, and kept to the moment, from the first frame of the slide
    }

    /// Opens the sidebar in `frame`, the browser's frame with it closed: the
    /// browser is asked for the frame less the sidebar's width, its far edge
    /// kept. What it really takes decides the sidebar's width (`answer()`).
    private func open(from frame: CGRect, slide: Bool) {
        width = chosenWidth
        let side = sidebar.side
        let browser = SidebarGeometry.opened(frame, width: CGFloat(width), side: side)
        if awaitsBrowser { awaitsBrowser = false; sidebar.updatePickedKeys() }
        let o = Opening(frame: frame, asked: browser, ends: cap, pressed: slide)
        opening = o
        paired = true
        // A panel on screen already (a new width's open, a re-fit): masked to where the browser really is
        // before it is put beside the frame asked, so it never shows over the browser for a moment.
        if let shown = self.panel, shown.isVisible {
            let real = onScreenFrame
            shown.reveal(to: side == .left ? real.minX : real.maxX, atWindow: true)
        }
        // A panel not on screen is placed by the layout that follows, beside the frame the window really
        // has: placed here beside the frame only asked for, it sat there 1-4 ms for nothing (Dia, 2026-12-11).
        if slide || self.panel?.isVisible == true { placePanel(placement(beside: browser)) }
        if slide, let panel = self.panel {
            let outer = side == .left ? panel.frame.minX : panel.frame.maxX
            panel.reveal(to: outer, atWindow: false)
            panel.showNow(at: place(panel))
            isShown = true
            var run = SlideRun(slide: SidebarSlide(shown: false), side: side, outer: outer, hiddenWindow: frame, shownWindow: browser)
            run.slide.show(at: clock(), reduceMotion: reducesMotion())
            slideRun = run
            beginMotion(run)
        }
        move(to: browser, keep: side, widest: frame.width - least, deadline: o.ends, glides: slide) { [weak self] in
            self?.answer()
        }
        stepPanel()
    }

    /// One frame of the panel's slide: revealed up to where the browser
    /// really is, so the seam stays tight however the browser moves. Over
    /// once the panel has slid and the browser is where it was going.
    private func stepPanel() {
        guard var run = slideRun, let panel else { return }
        let now = clock()
        let inner = SidebarSlide.innerEdge(outerEdge: run.outer, width: CGFloat(width), side: run.side, progress: run.slide.progress(at: now))
        var seam = inner, atWindow = false
        if run.hiddenWindow != run.shownWindow, let real = AXWindow.shownFrame(of: window.handle) {
            let edge = run.side == .left ? real.minX : real.maxX
            let hidden = run.side == .left ? run.hiddenWindow.minX : run.hiddenWindow.maxX
            run.worstGap = max(run.worstGap, abs(edge - inner))
            if abs(edge - (run.lastEdge ?? hidden)) > 0.5 { run.movedAt = now }
            run.lastEdge = edge
            let leads = SidebarSlide.leads(showing: run.slide.phase == .showing, now: now,
                                           windowMoved: run.movedAt, slideEnds: run.slide.ends)
            seam = SidebarSlide.seam(windowEdge: edge, innerEdge: inner, hiddenEdge: hidden, side: run.side, leads: leads)
            atWindow = abs(seam - edge) < 0.5
        }
        panel.reveal(to: seam, atWindow: atWindow)
        run.frames += 1
        guard run.slide.done(at: now), steps == nil, glide == nil else { slideRun = run; return runTicker() }
        run.slide.settle(at: now)
        slideRun = nil
        finishSlide(run)
    }

    private func finishSlide(_ run: SlideRun) {
        let ms = (CACurrentMediaTime() - run.started) * 1000
        let out = run.slide.phase == .hidden
        let asked = out ? run.hiddenWindow : run.shownWindow
        // What the window did, as the window server shows it, not what was asked.
        let got = onScreenFrame
        DragTrace.log(String(format: "slide %@: %d frames in %.0f ms, worst seam gap %.1f pt, window asked %@ got %@ (%@)",
                             out ? "out" : "in", run.frames, ms, run.worstGap,
                             "\(asked)", "\(got)", SidebarGeometry.same(asked, got) ? "as asked" : "not as asked"))
        if out {
            // Ordered out first, then the mask lifted: the whole panel never flashes (`closePanelNow`).
            panel?.hideNow()
            isShown = false
            unpair()
        }
        panel?.reveal = nil
        layout()
    }

    /// The browser's answer to opening, once its calls have landed: the pair
    /// stays in the frame it opened in (rule 2). The browser keeps its far
    /// edge at the width it really took, and the sidebar has the rest of the
    /// frame. One that took part and stopped is at its minimum, and is never
    /// asked again: if that leaves the sidebar less than its least width, or
    /// the browser took no size at all, or it didn't answer within the cap
    /// (`WindowSteps.cap`), the sidebar stays closed at once and the window
    /// goes back to its exact frame (`refuse`). Else its frame is sent once
    /// more (`resend`), and the open is over: nothing after it is answered.
    private func answer() {
        guard var o = opening, steps == nil else { return }
        let side = sidebar.side
        let real = onScreenFrame
        // Past the cap: a browser slower than that, or one that never took the size.
        if lastCapped {
            if !o.pressed, o.unanswered, postponed < Self.mostPostponed, let ask = asksBrowser { return postpone(o, ask) }
            return refuse(o, real: real, .noSize)
        }
        // Took part and stopped: as far as it goes. (Not moved at all and taken as stopped, `stops` already says so.)
        if real.width > o.asked.width + 2, abs(real.width - o.frame.width) >= 2 {
            stops = real.width
            Self.provenWidths.stopped(window.target.bundleId, at: real.width)
        }
        // Stopped short where it was seen to stop before: no room, though it didn't move.
        if let notice = SidebarNotice.refusal(frame: o.frame, took: real.width, least: least) { return refuse(o, real: real, lastStoppedShort ? .noRoom : notice) }
        let room = o.frame.width - real.width
        // Its far edge where it was, at the width it really has.
        var at = real
        at.origin.x = side == .left ? o.frame.maxX - real.width : o.frame.minX
        let w = min(Double(room), Double(SidebarGeometry.widths.upperBound))
        if w != width { width = w }
        o.answered = true
        postponed = 0
        if abs(at.minX - real.minX) >= 0.5, !o.corrected {
            o.corrected = true
            opening = o
            move(to: at, keep: side, deadline: o.ends) { [weak self] in self?.answer() }
        } else {
            opening = o
            resend(at, watching: true) { [weak self] in
                guard let self else { return }
                self.opening = nil
                self.remember()
                self.follow()
            }
        }
        remember()
        follow()
    }

    /// The sidebar can't open: closed at once, the note saying why shown, and
    /// the window put back to the frame it had (waited for, one call at a
    /// time, then sent once more), unless someone else moves it meanwhile
    /// (`takenByOther()`). Past the cap, calls of the open may still be on
    /// their way: the frame is sent whole at once (`resend`), after them.
    private func refuse(_ o: Opening, real: CGRect, _ notice: SidebarNotice) {
        DragTrace.log("open: window \(window.number) took \(Int(real.width)) of \(Int(o.frame.width)) pt\(lastCapped ? " within \(WindowSteps.cap) s" : ""), leaving the sidebar "
                      + "\(Int(o.frame.width - real.width)), less than its least \(Int(least)): back to \(o.frame), the sidebar closed")
        opening = nil
        hidden = true
        sidebar.refused(self)
        closePanelNow()
        unpair()
        Self.tell(notice, o.frame)
        restoring = o.frame
        // Watching for someone else's change unless the open's calls, or the way back's, were capped.
        let back: () -> Void = { [weak self] in
            guard let self else { return }
            self.resend(o.frame, watching: !self.lastCapped) { [weak self] in self?.restored(o.frame) }
        }
        if lastCapped || SidebarGeometry.same(real, o.frame) { back() } else { move(to: o.frame, keep: nil, retreats: false, deadline: cap, then: back) }
        layout()
    }

    /// What has the browser say when it answers; nil when nothing can.
    private var asksBrowser: (() -> Void)? {
        if let askBrowser { return askBrowser }
        guard let watcher = window.watcher, watcher.isWatching else { return nil }
        return { [weak watcher] in watcher?.missed() }
    }

    /// An open nobody pressed for (a window just followed, or back from full
    /// screen) that the browser didn't answer within the cap: it is not kept
    /// closed for that window, as a refused one is, and no note says it
    /// can't open. The window gets its frame back, and the sidebar opens once
    /// the browser answers (issue 202: a browser busy launching was refused
    /// once and never got its sidebar).
    private func postpone(_ o: Opening, _ ask: @escaping () -> Void) {
        DragTrace.log("open: window \(window.number) not answered within \(WindowSteps.cap) s: waits for its browser")
        opening = nil
        awaitsBrowser = true
        postponed += 1
        sidebar.updatePickedKeys()
        closePanelNow()
        unpair()
        restoring = o.frame
        resend(o.frame, watching: false) { [weak self] in
            self?.restoring = nil
            self?.layout()
            ask()
        }
        layout()
    }

    /// A refused open's window is back. Pressed again meanwhile (the last
    /// press asked for it open): tried again from there.
    private func restored(_ frame: CGRect) {
        restoring = nil
        guard !hidden else { return layout() }
        hidden = true
        slideIn()
    }

    /// Records where the open pair is, for a relaunch.
    private func remember() {
        guard paired else { return }
        let b = window.target.frame
        sidebar.paired(window, browser: b, pair: closedUnderWay ?? closedFrame(from: b, side: placedSide))
    }

    /// Its browser missed a call while every window was given back (quitting,
    /// the sidebar turned off): nothing more is sent to it, not even when it
    /// is let go, and its record is kept, so it is recognised later instead
    /// of narrowed again.
    func letAlone() { paired = false }

    func unpair() {
        guard paired else { return }
        paired = false
        sidebar.unpaired(window)
    }

    /// The browser takes the pair's frame (rule 4) at once, without a slide:
    /// the sidebar is turned off, its browser no longer attached, or the app
    /// quits. False when its browser didn't answer in time: then the window
    /// keeps its record, so it is recognised later instead of narrowed again.
    @discardableResult
    func giveSpaceBack() -> Bool {
        !sidebar.giveSpaceBack(of: [self], clock: clock, pause: pause).contains(ObjectIdentifier(window.handle))
    }

    /// What giving the space back takes: the move that gives the browser
    /// the pair's frame (rule 4), nil when it has it already with nothing of
    /// betterlink's on its way, or nothing was taken from it. Ends whatever
    /// was under way: the caller makes the move, at once
    /// (`AXWindow.placeNow`), for every window together when betterlink
    /// quits, and then lets the window go (`unpair`) unless its browser
    /// didn't answer. Reads nothing from the browser: a hung one would hold
    /// quitting up. The flag this window's motion held stays held until the
    /// caller is done (`releaseFlag`).
    func spaceBack() -> AXWindow.Move? {
        let underWay = closedUnderWay
        opening = nil
        refitting = nil
        closing = nil
        systemSlack = 0
        let goingBack = restoring // a refused open's window on its way back
        restoring = nil
        let mid = slideRun
        let inFlight = glideInFlight ?? steps
        slideRun = nil
        steps = nil
        glide = nil
        glideSteps = nil
        afterSteps = nil
        stopTicker()
        // The sidebar goes: ordered out before its mask is lifted, so it is never drawn whole over the
        // browser, mid-slide too, while the browser is given its space back (`closePanelNow`).
        panel?.hideNow()
        panel?.reveal = nil
        isShown = false
        // Mid-slide, the slide's closed frame; an open, a new width or a hide
        // under way, the frame it began in (review F1).
        let back = goingBack ?? mid?.hiddenWindow ?? underWay ?? (paired ? closedFrame(from: onScreenFrame, side: placedSide) : nil)
        guard let back, inFlight != nil || !SidebarGeometry.same(back, onScreenFrame) else { return nil }
        return AXWindow.Move(window: window.handle, frame: back, pid: window.target.pid, after: inFlight)
    }

    /// The display most of `frame` is on.
    private func display(for frame: CGRect) -> Display? { Displays.display(for: frame) }

    /// The window came to rest. Open: the person's moves and resizes stand
    /// (rule 3). Shown but not yet narrowed for it (a window just followed,
    /// or back from full screen): it opens. Nothing else: a window at rest
    /// is never moved because it changed.
    func settle(_ t: WindowTracker.Target) {
        // At rest, its corner is asked again: not while it is dragged, slid
        // or its edge is dragged (it comes to rest again after those).
        if slideRun == nil, resizing == nil, !tracker.isDragging(window) {
            let on = display(for: t.frame)?.number
            readCorner(on != cornerDisplay ? "settled on another display" : "settled")
            cornerDisplay = on
        }
        guard resizing == nil, !sliding else { return }
        // Hidden while the window was in native full screen: given its space back now it has left it.
        if hidden, paired, !t.fullScreen, !t.minimized, !t.appHidden { return giveBackAfterFullScreen(t) }
        guard !hidden, !t.fullScreen, !t.minimized, !t.appHidden else { return }
        // Waiting for its browser: settled again once it answers.
        if awaitsBrowser, !browserAnswers { return }
        guard paired else {
            // Open since before betterlink last started, and still where it was: narrowed already.
            if let e = sidebar.narrowedBefore(window, at: t.frame) {
                paired = true
                width = Double(SidebarGeometry.fitted(e.outer.width - e.inner.width))
                return layout()
            }
            systemSlack = 0
            let reopened = everPaired || closedUnderWay != nil ? nil : sidebar.pairBefore(window, at: t.frame)
            open(from: reopened.map(onDisplays) ?? closedUnderWay ?? onScreenFrame, slide: false)
            return layout()
        }
        // Placed anew (both horizontal edges moved, or across a display's whole visible width with its top or bottom
        // on that visible frame's: Window › Fill, a tiling app, a zoom, a full-width pair tiled to the top or bottom
        // half) so that the sidebar would be further off the screen than it was: the browser's new frame is the pair's,
        // and the sidebar slides back on in it (`SidebarGeometry.refitsAfterResize`). A drag of one edge or a corner
        // short of that, and any other resize of theirs, stands.
        // Not at once: macOS's tiling can settle the window a point after it reports it at rest (MINI-16 on macOS 27
        // at 6ebd0da: 1027, then 1028, after the refit had begun, which took it for the person's move). The refit
        // starts once the window server's frame has held still for `refitQuiet`, or at `refitWaitCap` whatever it
        // does (`stepRefitWait`).
        if let was = restFrame, SidebarGeometry.refitsAfterResize(from: was, to: t.frame, width: CGFloat(width), side: placedSide,
                                                                  visible: Displays.all.map(\.visibleFrame)) {
            let now = clock()
            refitWait = RefitWait(was: was, frame: onScreenFrame, since: now, began: now)
            runTicker()
            return layout()
        }
        restFrame = t.frame
        remember()
        layout()
    }

    /// A refit decided at rest, waiting for the window server's frame to hold
    /// still: `was` the frame before the person's change, `frame` where the
    /// window is, unchanged `since`, the wait `began`.
    private struct RefitWait { var was: CGRect; var frame: CGRect; var since: Double; var began: Double }
    private var refitWait: RefitWait?
    /// How long the frame must hold still before a refit starts, and the
    /// longest a refit waits for that (the bound it adds after the window
    /// tracker's rest, itself 150 ms after the last move).
    static let refitQuiet = 0.05
    static let refitWaitCap = 0.15
    /// Set for a refit's motion, cleared once nothing moves the window, when
    /// someone else's change lets it go (`takenByOther`), and as every other
    /// motion begins (a show or hide, a new width, a drag of the edge, a
    /// window followed, given back after full screen or moved with its
    /// panel, letting the window go): how far the system may move the window
    /// on its own meanwhile without it counting as someone else's change
    /// (`WindowSteps.slack`): 2 pt, as frames within 2 pt are the same
    /// (`SidebarGeometry.same`). A bigger change, or any change outside a
    /// refit, is the person's and stands (the review of 33444c7, F1).
    private var systemSlack: CGFloat = 0

    /// A tick of a refit's wait: the frame on screen held still for
    /// `refitQuiet`, or `refitWaitCap` passed: the refit starts from where the
    /// window is, if it still pushes the sidebar off the screen. Not while the
    /// person drags the window, nor minimized, in full screen or with its
    /// app hidden, as `settle` weighs it: the wait ends, and the refit is
    /// weighed again, against the same frame before, once the window comes
    /// to rest (`settle`).
    private func stepRefitWait() {
        guard var w = refitWait else { return }
        let t = window.target
        guard !(isDragged?() ?? tracker.isDragging(window)), !t.fullScreen, !t.minimized, !t.appHidden else {
            refitWait = nil
            return
        }
        let now = clock()
        let seen = onScreenFrame
        if seen != w.frame { w.frame = seen; w.since = now }
        guard now - w.since >= Self.refitQuiet || now - w.began >= Self.refitWaitCap else { refitWait = w; return }
        refitWait = nil
        guard !hidden, paired, SidebarGeometry.refitsAfterResize(from: w.was, to: w.frame, width: CGFloat(width), side: placedSide,
                                                                 visible: Displays.all.map(\.visibleFrame)) else {
            restFrame = w.frame
            return
        }
        DragTrace.log(String(format: "refit: window %d resized from %@ to %@, its sidebar pushed off the screen: opens again in it (held still %.0f ms after %.0f ms)",
                             window.number, "\(w.was)", "\(w.frame)", (now - w.since) * 1000, (now - w.began) * 1000))
        restFrame = nil
        unpair()
        systemSlack = 2
        open(from: w.frame, slide: isShown && panel?.isVisible == true)
        layout()
    }

    /// The browser's frame when it last came to rest with its sidebar open,
    /// or when betterlink last moved it: what a person's resize is weighed
    /// against (`SidebarGeometry.refitsAfterResize`).
    private var restFrame: CGRect?

    /// A hide pressed while the window was in native full screen: nothing
    /// was sent to it then (a window in full screen can't be resized, and
    /// leaving full screen puts back the frame it had). Now it has left, the
    /// browser takes the pair's frame (rule 4).
    private func giveBackAfterFullScreen(_ t: WindowTracker.Target) {
        let back = closedFrame(from: t.frame, side: placedSide)
        systemSlack = 0
        DragTrace.log("hide: window \(window.number) out of full screen, given its space back: \(back)")
        closing = back
        move(to: back, keep: nil, retreats: false, deadline: cap) { [weak self] in self?.closed(at: back) { self?.unpair() } }
        layout()
    }

    /// The side or width changed: closed and opened again, without a slide.
    /// While it closes, the frame it closes to is the pair's (`refitting`):
    /// a hide, a quit or a press meanwhile closes there too (review F1). A
    /// browser that doesn't close within the cap stays closed in the pair's
    /// frame, with the note, as a refused open does.
    func refit() {
        guard paired, !hidden, !sliding else { return }
        let back = closedUnderWay ?? closedFrame(from: onScreenFrame, side: placedSide)
        systemSlack = 0
        opening = nil
        refitting = back
        move(to: back, keep: nil, retreats: false, deadline: cap) { [weak self] in
            guard let self else { return }
            guard self.lastCapped else { return self.refitted(back) }
            DragTrace.log("width: window \(self.window.number) not closed to \(back) within \(WindowSteps.cap) s: stays closed")
            self.hidden = true
            self.sidebar.refused(self)
            self.closePanelNow()
            self.unpair()
            Self.tell(.noSize, back)
            self.resend(back, watching: false) { [weak self] in self?.refitting = nil }
            self.layout()
        }
    }

    /// A new width's close is done, the window in the pair's frame: it
    /// opens again there.
    private func refitted(_ back: CGRect) {
        refitting = nil
        unpair()
        open(from: back, slide: false)
        layout()
    }

    /// The width every window's sidebar was given (`betterlink sidebar
    /// settings set --width`). Mid-drag, the drag's own width stands.
    /// The least room this sidebar can open in: icons only needs less (#51).
    private var least: CGFloat { SidebarGeometry.least(for: CGFloat(chosenWidth)) }

    func setWidth(_ w: Double) {
        guard resizing == nil, w != chosenWidth else { return }
        chosenWidth = w
        if paired { refit() } else { width = w }
    }

    // MARK: - Resizing by the edge

    /// A drag of the edge between the sidebar and the window (EdgeDrag): the
    /// window is asked to make room, by the same one-call-at-a-time steps as
    /// a show (`WindowSteps`, its far edge kept): at most one call is out to
    /// the browser, the pointer's latest width is what the next call asks,
    /// and the next goes only once the window server shows the last landed.
    /// The sidebar is as wide as the room the window has really made (read
    /// off the screen, not Accessibility, which on macOS 27 reads back a size
    /// before it is on screen). On macOS 26 each call lands at once and the
    /// drag is live; on macOS 27 the window trails by its animation, and never
    /// cuts one short into a frame nobody asked for.
    private struct Resize {
        var drag: EdgeDrag
        /// How much wider than at the start the pointer wants the sidebar.
        var delta: CGFloat = 0
        /// The frame the pointer wants the window at now: the latest wins.
        var asked: CGRect
        /// The frame the steps out (or last run) are for.
        var ran: CGRect?
        /// A single step, open until its window answers (nudge(by:)).
        var waits = false
        /// The button is up: once the window has landed, it is checked (once
        /// more for what is missing, as a show is) and the drag ends.
        var ending = false
        var checked = false
        var resent = false
        var rechecked = false
        /// The widest it went when asked wider, this drag: a screen's edge stops
        /// it there. The narrowest it went when asked narrower: its minimum,
        /// for this drag only (it may have stopped only for a moment).
        var most: CGFloat?
        var least: CGFloat?
        /// The longest a call has taken to land, this drag: a call that
        /// changes nothing is waited for three times that (at least 0.15 s),
        /// not the full timeout, since the pointer's next width comes anyway
        /// and the end is checked.
        var slowest: Double?
    }
    private var resizing: Resize?
    /// False while the browser has stopped answering (BrowserWatcher): each
    /// call to its window would wait out a second, so the resize leaves it
    /// alone until it speaks again.
    private var browserAnswers: Bool { browserStalled?() != true && window.watcher?.isStalled != true }
    /// Ends a single step whose window has not answered in time.
    private var stepEnd: DispatchWorkItem?
    /// Starts resizing. False when there is no window at rest to resize against.
    func beginResize() -> Bool {
        endResize() // a single step still waiting for its window ends when a drag begins
        guard !sliding, !hidden, isShown, let panel, panel.isVisible else { return false }
        let t = onScreenFrame
        systemSlack = 0
        resizing = Resize(drag: EdgeDrag(window: t, width: width, side: placedSide), asked: t)
        return true
    }

    private var edgeTimer: Timer?
    private var pairTimer: Timer?

    /// The sidebar's header was pressed at `start` (screen point): the
    /// browser window follows the pointer until the button is up, as it would
    /// pressed in its own title bar, and the sidebar with it (`follow`, the
    /// window tracker's live drag). A press that doesn't move is a click.
    /// Not while the window is moved or resized by betterlink, or hidden.
    func dragPair(from start: NSPoint) {
        guard pairTimer == nil, edgeTimer == nil, !sliding, resizing == nil, !hidden, panel?.isVisible == true,
              let from = AXWindow.frame(of: window.handle) else { return }
        var moving = false
        var last: CGPoint?
        let step = { [weak self] in
            guard let self else { return }
            let p = NSEvent.mouseLocation
            let d = CGPoint(x: (p.x - start.x).rounded(), y: (p.y - start.y).rounded())
            if !moving, max(abs(d.x), abs(d.y)) >= Self.pairDragSlop, !self.sliding, self.resizing == nil {
                moving = true
                self.tracker.beginDrag(self.window)
                DragTrace.log("pair drag: window \(self.window.number) from \(from)")
            }
            if moving, d != last, !self.sliding, self.resizing == nil {
                last = d
                AXWindow.send(.position(from.offsetBy(dx: d.x, dy: d.y)), to: self.window.handle)
            }
            guard NSEvent.pressedMouseButtons & 1 == 0 else { return }
            self.pairTimer?.invalidate()
            self.pairTimer = nil
        }
        let t = Timer(timeInterval: 1.0 / 120, repeats: true) { _ in MainActor.assumeIsolated { step() } }
        RunLoop.main.add(t, forMode: .common)
        pairTimer = t
    }

    /// How far the pointer goes before a press in the header drags the pair.
    static let pairDragSlop: CGFloat = 3

    /// The edge was pressed at `start` (screen x): follows the pointer until
    /// the button is up. Here and by the button's state, not by the view's
    /// events: the view can be rebuilt, and a mouse-up lost, mid-drag.
    func dragEdge(from start: CGFloat) {
        guard edgeTimer == nil, beginResize() else { return }
        var last: CGFloat?
        let step = { [weak self] in
            guard let self else { return }
            let x = NSEvent.mouseLocation.x
            if x != last {
                last = x
                self.resize(by: self.placedSide == .right ? start - x : x - start)
            }
            // Over: the button is up, or something else ended the resize.
            guard self.resizing == nil || NSEvent.pressedMouseButtons & 1 == 0 else { return }
            self.edgeTimer?.invalidate()
            self.edgeTimer = nil
            self.dragEnded()
            self.returnFocusToBrowser()
        }
        let t = Timer(timeInterval: 1.0 / 60, repeats: true) { _ in MainActor.assumeIsolated { step() } }
        RunLoop.main.add(t, forMode: .common)
        edgeTimer = t
    }

    /// The pointer wants the sidebar `delta` points wider than when the drag
    /// began. The window is asked for that room as soon as its last call has
    /// landed; the sidebar takes what the window has made (follow()).
    func resize(by delta: CGFloat) {
        guard var r = resizing, !r.ending else { return }
        r.delta = delta
        if browserAnswers, let ask = r.drag.ask(delta: delta) { r.asked = within(ask, r) }
        resizing = r
        stepResize()
        follow()
    }

    /// `ask`, never narrower than this browser has shown it goes, nor wider
    /// than it went this drag, its far edge where the drag keeps it: each ask
    /// past them would change nothing, and be waited out.
    private func within(_ ask: CGRect, _ r: Resize) -> CGRect {
        var w = ask.width
        if let least = r.least, w < least - 0.5 { w = least }
        if let most = r.most, w > most + 0.5 { w = most }
        guard w != ask.width else { return ask }
        var a = ask
        a.size.width = w
        a.origin.x = r.drag.side == .left ? ask.maxX - w : ask.minX
        return a
    }

    /// The window's next steps toward the width the pointer wants now, once
    /// nothing is out; and, the button up and the window landed, the check
    /// and the end.
    private func stepResize() {
        guard var r = resizing, steps == nil else { return }
        guard browserAnswers else { return r.ending ? endResize() : () }
        let real = onScreenFrame
        if r.ran != nil, lastSlowest > 0 { r.slowest = max(r.slowest ?? 0, lastSlowest); resizing = r }
        // The last steps asked it narrower than it went: that is its minimum.
        // Wider: that is as far as it goes from here, this drag.
        if let ran = r.ran, abs(ran.width - real.width) >= 2 {
            if ran.width < real.width { r.least = real.width } else { r.most = real.width }
            r.asked = within(r.asked, r)
            resizing = r
        }
        if r.ran != r.asked, !SidebarGeometry.same(onScreenFrame, r.asked) {
            r.ran = r.asked
            resizing = r
            let patience = r.slowest.map { min(WindowSteps.timeout, max(0.15, 3 * $0)) } ?? WindowSteps.timeout
            return move(to: r.asked, keep: r.drag.side, patience: patience) { [weak self] in self?.stepResize() }
        }
        guard r.ending else { return }
        // Landed. Its far edge not where the drag keeps it (a call dropped, or
        // put back by another app): asked once more, as a show is.
        if !r.checked, let at = r.drag.kept(onScreenFrame) {
            r.checked = true
            resizing = r
            return move(to: at, keep: r.drag.side) { [weak self] in self?.stepResize() }
        }
        // The drag's frame, sent once more: a call it stopped waiting for lands before it (`resend`).
        guard r.resent else {
            r.resent = true
            resizing = r
            return resend(onScreenFrame, watching: false, settling: true) { [weak self] in self?.stepResize() }
        }
        // Its far edge moved meanwhile (a browser that widened itself back to its minimum): checked and sent once more again.
        if !r.rechecked, r.drag.kept(onScreenFrame) != nil {
            r.rechecked = true
            r.checked = false
            r.resent = false
            resizing = r
            return stepResize()
        }
        endResize()
    }

    /// The button is up (or a single step's wait is over): the drag ends once
    /// the window has landed where it was last asked, and has been checked.
    func dragEnded() {
        stepEnd?.cancel()
        stepEnd = nil
        guard var r = resizing else { return }
        r.ending = true
        r.waits = false
        resizing = r
        stepResize()
    }

    /// Mid-drag the sidebar is as wide as the room the window has made.
    private func trackResize() {
        guard let r = resizing else { return }
        let w = Double(r.drag.width(delta: r.delta, beside: onScreenFrame))
        if w != width { width = w }
    }

    /// One step without a pointer (the edge's adjustable action: VoiceOver,
    /// the keyboard). There is no button to come up, so the resize stays open
    /// until the window has answered (follow()), or `EdgeDrag.answerWait` has
    /// passed, and then ends as a drag does. A step taken while the last one
    /// is still open, waiting or ending with a call out (key repeat,
    /// VoiceOver's increments), adds to the width last asked, and the wait
    /// starts again.
    func nudge(by step: CGFloat) {
        guard edgeTimer == nil else { return }
        if var open = resizing {
            // Still open (its window not answered yet, or ending while a call
            // is out): the step adds to the width last asked, never to the
            // window's width mid-call, and none is lost.
            open.ending = false
            open.checked = false
            open.resent = false
            open.rechecked = false
            resizing = open
        } else if !beginResize() {
            return
        }
        guard let open = resizing else { return }
        resize(by: open.drag.stepped(open.delta, by: step))
        guard let r = resizing else { return }
        if steps == nil, r.drag.answered(r.asked, by: onScreenFrame) { return dragEnded() }
        resizing?.waits = true
        stepEnd?.cancel()
        let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.dragEnded() } }
        stepEnd = work
        DispatchQueue.main.asyncAfter(deadline: .now() + EdgeDrag.answerWait, execute: work)
    }

    /// Ends the resize now, with the window as it is on screen: the width
    /// saved is the room it really made. A browser that has stopped answering
    /// is taken as last seen.
    func endResize() {
        stepEnd?.cancel()
        stepEnd = nil
        guard let r = resizing else { return }
        if browserAnswers { window.watcher?.refresh(window) }
        trackResize()
        resizing = nil
        chosenWidth = width
        sidebar.widthChosen(width, for: self)
        let now = onScreenFrame
        DragTrace.log("edge drag: window \(window.number) \(r.drag.side) wanted \(Int(r.delta)), window \(r.drag.window) -> \(now), "
                      + "sidebar \(Int(r.drag.width)) -> \(Int(width))")
        restFrame = now
        remember()
        layout()
        releaseFlagIfIdle()
    }

    // MARK: - Layout

    /// Every sidebar to its place: beside its window and among the other
    /// windows, or out of sight. One reading of the window list for them all.
    private func layout() { sidebar.arrange() }

    /// The window moved or resized: the panel stays beside it, on a Space
    /// that isn't showing too.
    func follow() {
        trackResize()
        // Narrower than its browser was seen to stop at: that was no minimum.
        if let s = stops, onScreenFrame.width < s - 1 { stops = nil }
        // A single step still open: its answer ends the step.
        if let r = resizing, r.waits, steps == nil, r.drag.answered(r.asked, by: onScreenFrame) { dragEnded() }
        // A slide places the panel itself, frame by frame. Mid-drag, beside
        // the window as it is on screen.
        guard slideRun == nil, panel?.isVisible == true else { return }
        // Masked to where the browser really is before it is moved (`revealOpening`), then after.
        revealOpening()
        placePanel(placement(beside: resizing != nil ? onScreenFrame : window.target.frame))
        revealOpening()
    }

    /// Shows the panel in its place, lets it sleep on its window's Space, or
    /// takes it away (SidebarPresence). `onScreen`: the windows on screen,
    /// front to back. `settled`: the Spaces have stopped moving.
    func present(onScreen: [UInt32], settled: Bool) {
        guard slideRun == nil else { return }
        let t = window.target
        // The frame already read (a read more is a call to the browser).
        Self.provenWidths.saw(t.bundleId, width: t.frame.width)
        let p = placement(beside: t.frame)
        let decision = SidebarPresence.decide(window: window.number, panel: panel.flatMap { $0.isVisible ? UInt32(exactly: $0.windowNumber) : nil },
                                              onScreen: onScreen, hidden: hidden || awaitsBrowser || t.fullScreen || t.minimized || t.appHidden,
                                              settled: settled)
        switch decision {
        case .away:
            isShown = false
            panel?.fadeOut()
        case .asleep:
            isShown = false
            if panel?.isVisible == true { placePanel(p) }
        case .shown(let rehome, let reorder):
            isShown = true
            // Masked to where the browser really is before it is moved beside the frame asked (`revealOpening`).
            if self.panel != nil { revealOpening(ordering: true) }
            let panel = placePanel(p)
            if !panel.isVisible { revealOpening(ordering: true) }
            if rehome { panel.reenter(at: place(panel)) } else if reorder, panel.isVisible { panel.order(at: place(panel)) }
            panel.fadeIn(at: place(panel))
        }
        revealOpening()
    }

    /// The panel's place among the windows: next to this one.
    private func place(_ panel: SidebarPanel) -> SidebarPanel.Place {
        .init(relation: SidebarPresence.relation, window: window.number)
    }

    /// Where the panel goes beside a window at `frame` (this window's, or
    /// where it is about to be).
    private func placement(beside frame: CGRect) -> SidebarPlacement {
        SidebarGeometry.place(window: frame, width: width, side: sidebar.side, scale: display(for: frame)?.scale ?? 1)
    }

    /// Puts the panel there, attached to the window's edge. Returns the panel.
    @discardableResult
    private func placePanel(_ p: SidebarPlacement) -> SidebarPanel {
        if placedSide != p.side { placedSide = p.side }
        let fresh = self.panel == nil
        let panel = self.panel ?? makePanel()
        let attached = p.side
        // Beside the window, the panel reaches over the window's rounded
        // corners to fill what they leave open (SidebarSeam), so it is that
        // much wider.
        let reach = SidebarSeam.reach(for: p, radius: cornerRadius)
        if fresh || panel.attachedSide != attached || panel.reach != reach || panel.radius != cornerRadius || panel.scale != p.scale {
            panel.attach(to: attached, reach: reach, radius: cornerRadius, scale: p.scale)
        }
        let frame = SidebarSeam.panel(for: p, reach: reach)
        // Set first: the move notifications arrive inside setFrame.
        placedPanelFrame = frame
        let was = panel.frame
        // A pure move is cheap; only a real resize lays the tab list out again.
        if panel.frame.size != frame.size {
            panel.setFrame(frame, display: true, animate: false)
        } else if panel.frame.origin != frame.origin {
            panel.setFrameOrigin(frame.origin)
        }
        if DragTrace.enabled, panel.frame != was, !tracker.isDragging(window) {
            DragTrace.log("place: window \(window.number) reported \(window.target.frame), on screen \(WindowServer.frame(window.number).map { "\($0)" } ?? "?"), "
                + "panel asked \(frame) got \(panel.frame), scale \(p.scale), over the window \(reach) pt")
        }
        return panel
    }

    private func makePanel() -> SidebarPanel {
        let host = SidebarHostingView(rootView: SidebarView().environmentObject(self))
        // The browser window sets the panel's size; the content must never grow it.
        host.sizingOptions = []
        let panel = SidebarPanel(contentView: host)
        panel.setStyle(style)
        // A press brings the panel in front of every window: back to its place.
        panel.onClick = { [weak self] in self?.tracker.orderMayHaveChanged() }
        // A press on the sidebar of a window behind brings that window, and
        // the sidebar with it, in front of the others.
        panel.onPress = { [weak self] in self?.bringWindowForward() }
        // macOS brings a clicked panel in front of every window as the button comes up: back under its window.
        panel.onRelease = { [weak self] in self?.backUnderWindow() }
        self.panel = panel
        for name in [NSWindow.didMoveNotification, NSWindow.didResizeNotification] {
            panelTokens.append(NotificationCenter.default.addObserver(forName: name, object: panel, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.panelFrameChanged() }
            })
        }
        return panel
    }

    // MARK: - Over the page

    /// The sidebar over the page, while it is hidden or its window is in full
    /// screen (SidebarPeek, SidebarPeekWatcher): a panel of its own, so the
    /// one beside the window keeps its place and its motion.
    private(set) var peekPanel: SidebarPanel?

    /// The panel the sidebar is in now: over the page while it is there, else beside its window.
    var shownPanel: SidebarPanel? { peekPanel?.isVisible == true ? peekPanel : panel }

    /// Where the pointer rests to bring the sidebar over the page (nil: its
    /// edge isn't the screen's), and where it goes then. Nil while it can't
    /// come: shown beside its window, on its way there, minimized or hidden with its app.
    func peekPlaces() -> (zone: CGRect?, frame: CGRect)? {
        let t = window.target
        guard hidden || t.fullScreen, !t.minimized, !t.appHidden, slideRun == nil, opening == nil,
              let d = display(for: t.frame) else { return nil }
        let side = sidebar.side
        return (SidebarPeek.zone(window: t.frame, display: d.frame, side: side),
                SidebarPeek.frame(window: t.frame, width: CGFloat(chosenWidth), side: side))
    }

    /// Slides the sidebar in over the page at `frame`, in front of its window.
    func showPeek(at frame: CGRect) {
        let side = sidebar.side
        let p = peekPanel ?? makePeekPanel()
        let t = window.target
        // A full-screen window has square corners.
        p.attach(to: side, reach: 0, radius: t.fullScreen ? 0 : cornerRadius, scale: display(for: frame)?.scale ?? 2)
        p.setStyle(style)
        p.peekRest = (frame, side)
        if !p.isVisible { p.setFrame(SidebarPeek.slid(frame, side: side, by: SidebarPeek.slide), display: false) }
        p.fadeIn(at: .init(relation: .above, window: window.number))
    }

    /// Slides it out again; `now`: gone at once (the sidebar is shown beside
    /// its window, or another window or app came in front).
    func endPeek(now: Bool = false) {
        guard let p = peekPanel, p.isVisible else { return }
        if now { p.hideNow() } else { p.fadeOut() }
    }

    private func makePeekPanel() -> SidebarPanel {
        let host = SidebarHostingView(rootView: SidebarView().environmentObject(self))
        host.sizingOptions = []
        let p = SidebarPanel(contentView: host, peek: true)
        peekPanel = p
        return p
    }

    // MARK: - Moved from outside

    /// The frame the panel was last given here. Any other frame came from
    /// outside: a window-snapping tool or anything else using Accessibility.
    private var placedPanelFrame: CGRect?
    private var panelTokens: [NSObjectProtocol] = []
    /// Key monitors the sidebar's view puts up while it shows (⌘Z, ↓ from the
    /// New Tab field), by name. Kept here, not in the view's state, and taken
    /// down in `close`: a closed window's panel goes away without its view
    /// being told it disappeared, so a monitor the view kept stayed up, and
    /// its handler kept this sidebar and everything it shows alive (31 of 31
    /// closed sidebars still alive in `leaks`, MAC-MINI-16, 2026-12-14).
    private var keyMonitors: [String: Any] = [:]

    /// Puts up the view's monitor `name` in place of the one it had, or only
    /// takes that one down (nil).
    func setKeyMonitor(_ name: String, _ monitor: Any?) {
        if let old = keyMonitors.removeValue(forKey: name) { NSEvent.removeMonitor(old) }
        if let monitor { keyMonitors[name] = monitor }
    }

    /// Key monitors up now (tests).
    var keyMonitorCount: Int { keyMonitors.count }
    private var outsideMove: DispatchWorkItem?

    /// A snap or move aimed at the sidebar is meant for the pair: once the
    /// tool is done (it may set the position and the size separately), the
    /// browser window and the sidebar fill the panel's new frame together, the
    /// sidebar keeping its width on its side, as snapping the browser does.
    private func panelFrameChanged() {
        guard let panel, let placed = placedPanelFrame, !SidebarGeometry.same(panel.frame, placed) else { return }
        // macOS moves windows itself when displays change; that is no snap.
        guard Date().timeIntervalSince(sidebar.screensChangedAt) > 1 else { return }
        outsideMove?.cancel()
        let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.movePairToPanel() } }
        outsideMove = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: work)
    }

    func movePairToPanel() {
        guard let panel, let placed = placedPanelFrame, !SidebarGeometry.same(panel.frame, placed), !hidden, isShown else { return }
        let inner = SidebarGeometry.windowAfterPanelMoved(from: placed, to: panel.frame, window: window.target.frame, width: width,
                                                          side: placedSide)
        systemSlack = 0
        move(to: inner, keep: nil, deadline: cap) { [weak self] in self?.remember() }
        layout()
    }

    // MARK: - Actions from the sidebar

    /// Paints the sidebar as its Sidebar Profile's theme says: by default in
    /// the browser profile's frame color (none: the standard sidebar
    /// material), so it reads as part of that window. Called when what it
    /// shows changes and when the library does (`library`: the one about to
    /// be published, when it is).
    func restyle(library: SidebarLibrary? = nil) {
        let lib = library ?? SidebarLibraryModel.shared.library
        let browser = look.match?.profile
        // Until the window's tabs are known, which Sidebar Profile it shows isn't either.
        // A theme being tried (a slider held) shows before it is saved.
        let theme = look.match == nil ? .standard
            : lib.profile(for: browser?.ref).map { p in
                ProLicense.theme(of: p, access: ProModel.shared.access, trying: SidebarThemeDraft.shared.themes[p.id])
            } ?? .standard
        let inputs = StyleInputs(browserColor: browser?.color, theme: theme)
        guard inputs != styledFrom else { return }
        styledFrom = inputs
        let new = theme.style(browserColor: browser?.color)
        if palette != new.palette { palette = new.palette }
        style = new
        panel?.setStyle(new)
        peekPanel?.setStyle(new)
    }
    private struct StyleInputs: Equatable { var browserColor: UInt32?; var theme: SidebarTheme }
    private var styledFrom: StyleInputs?
    private var style = SidebarStyle.standard

    /// The sidebar was pressed: its browser window comes to the front, unless
    /// it is there already (the browser in front, this its focused window).
    /// The panel back in its place directly under its window, without
    /// reading the window list (it may not show macOS's raise yet), nor
    /// asking the browser (an Accessibility round trip): the window tracker
    /// knows which window is in front. Only while that window is in front:
    /// one behind is still coming forward (`bringWindowForward`), and its
    /// sidebar follows when it has.
    ///
    /// AppKit hands a window's reordering to the window server with the next
    /// Core Animation commit, not when it is asked for. After a folder's
    /// click that commit waits for SwiftUI to lay the list out again, so the
    /// sidebar sat over the browser's edge for 32 to 243 ms (median ~60 ms,
    /// measured live on MAC-MINI-24 in Dia and Chrome; Nick, 2026-12-03).
    /// Committing now sends the reorder at once: ~7 ms, as for a tab row.
    func backUnderWindow() {
        guard let panel, panel.isVisible, slideRun == nil, tracker.frontWindow === window else { return }
        panel.order(at: place(panel))
        CATransaction.flush()
    }

    func bringWindowForward() {
        guard let watcher = window.watcher else { return }
        if tracker.frontPid == watcher.pid, watcher.isFocusedMain(window) { return }
        watcher.activate(window)
    }

    /// After a click or a typed link in the sidebar, hand the keyboard back to
    /// the browser, in this window.
    func returnFocusToBrowser() {
        window.watcher?.activate(window)
        // The browser is usually the active app already, so activating it takes
        // nothing from this non-activating panel: let the keyboard go by hand.
        if let panel, panel.isKeyWindow { panel.reenter(at: place(panel)) }
        if let p = peekPanel, p.isVisible, p.isKeyWindow { p.reenter(at: .init(relation: .above, window: window.number)) }
    }

    /// Switches to the saved link's tab when it has one in this window, else
    /// opens it here (`SidebarLook.Match.open`). Either way that tab is the
    /// link's from now on, wherever it navigates. A click on a Favorite or
    /// saved link, and a Favorite's shortcut, come here.
    /// `m`: this window's match, resolved against its Sidebar Profile.
    func openOrSwitch(_ link: SavedLink, _ m: SidebarLook.Match) {
        let tabs = TabsModel.shared
        switch m.open(link) {
        case .switchTo(let t):
            SidebarHoldsModel.shared.hold(t, for: link.id, in: m.session)
            tabs.activate(t, in: m.session)
        case .openHere(let windowId):
            tabs.open(link, in: m.session, windowId: windowId)
        }
        returnFocusToBrowser()
    }

    /// A middle-click on a saved link (#45): opens it behind the tab you are
    /// on, like a middle-clicked link in a page. Already open in this window,
    /// there is nothing to open.
    func openBehind(_ link: SavedLink, _ m: SidebarLook.Match) {
        guard case .openHere(let windowId) = m.open(link) else { return }
        TabsModel.shared.openInBackground(link, in: m.session, windowId: windowId)
    }
}

/// One tab's title as its row shows it (`SidebarInstance.title(of:)`).
@MainActor
final class TabTitle: ObservableObject {
    @Published private(set) var text: String
    /// Its title changed while it was in the background (`TabMarks.unread`): a dot on its row until it is active.
    @Published private(set) var unread = false
    /// The name you gave the tab (Rename Tab, `TabNames`): shown in place of `text`.
    @Published private(set) var name: String?
    init(_ text: String, name: String? = nil) {
        self.text = text
        self.name = name
    }
    /// What the row says: your name for the tab, else the page's title.
    var shown: String { name ?? text }
    func set(_ new: String) { if new != text { text = new } }
    func rename(_ new: String?) { if new != name { name = new } }
    func update(_ new: String, active: Bool) {
        let mark = TabMarks.unread(marked: unread, old: text, new: new, active: active)
        if mark != unread { unread = mark }
        set(new)
    }
}

/// The note a sidebar shows for a moment when one of its shortcuts worked.
@MainActor
final class SidebarToast: ObservableObject {
    @Published private(set) var shown: (toast: ShortcutToast, position: ShortcutToasts.Position, id: UUID)?

    /// Shows `toast` for `ShortcutToasts.duration`; a newer one replaces it.
    func show(_ toast: ShortcutToast, at position: ShortcutToasts.Position) {
        let id = UUID()
        shown = (toast, position, id)
        // VoiceOver hears it too: the note never takes the keyboard.
        AccessibilityNotification.Announcement(toast.spoken).post()
        DispatchQueue.main.asyncAfter(deadline: .now() + ShortcutToasts.duration) { [weak self] in
            if self?.shown?.id == id { self?.shown = nil }
        }
    }
}

/// How wide a sidebar is, for the edge's own view (`SidebarInstance.edge`).
@MainActor
final class SidebarEdgeWidth: ObservableObject {
    @Published fileprivate(set) var width: Double
    init(_ width: Double) { self.width = width }
}
