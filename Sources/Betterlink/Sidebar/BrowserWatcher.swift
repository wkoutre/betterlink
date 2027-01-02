import AppKit
import ApplicationServices
import BetterlinkCore
import TabSyncCore

/// One browser window being followed.
@MainActor
final class TrackedWindow {
    /// Its identity while it exists, never reused.
    let id: Int
    let element: AXUIElement
    /// Its window-server number.
    let number: CGWindowID
    /// What reads and moves it (Accessibility; a fake browser in tests).
    let handle: WindowHandle
    /// Nil once its browser is no longer followed.
    private(set) weak var watcher: BrowserWatcher?
    var target: WindowTracker.Target
    var settleWork: DispatchWorkItem?
    /// Followed for its title and place only, with no sidebar yet: whether it
    /// is a browser window is for the browser to say, through the pairing
    /// (`BrowserWatcher.said`).
    fileprivate(set) var awaitsWord = false

    private static var lastId = 0

    init(element: AXUIElement, number: CGWindowID, watcher: BrowserWatcher, handle: WindowHandle? = nil) {
        Self.lastId += 1
        id = Self.lastId
        self.element = element
        self.number = number
        self.handle = handle ?? AXHandle(element: element, number: number)
        self.watcher = watcher
        target = .init(id: id, pid: watcher.pid, bundleId: watcher.bundleId, appName: watcher.name,
                       title: "", frame: .zero, fullScreen: false, minimized: false, appHidden: false)
    }

    /// When its title is read: at once while its browser is in front, else at
    /// the next pairing (`readTitleIfChanged`).
    var titleReads = WindowTitleReads()

    /// Its title as Accessibility gives it. Dia's can name a Space the window
    /// no longer shows, so `target.title` puts the Space Dia says in front.
    private var axTitle = ""
    /// For a Dia window: its AppleScript id (`DiaWindows.windowID`), and what
    /// Dia last said it shows.
    private(set) lazy var diaWindowID: String? = BrowserWatcher.isDia(watcher?.bundleId ?? "")
        ? DiaWindows.windowID(axIdentifier: AXWindow.copy(element, "AXIdentifier" as String)) : nil
    private var diaShown: DiaWindows.Shown?

    func updateTitle(_ title: String) {
        axTitle = title
        applyTitle()
    }

    private func applyTitle() {
        target.title = diaShown.map { DiaWindows.title(axTitle, showing: $0.name, spaces: $0.names, tab: $0.tabTitle) } ?? axTitle
        target.diaSpace = diaShown?.name
        target.diaTabURL = diaShown?.tabURL
    }

    /// Dia said which Space each window shows. True when this one's changed.
    func diaShown(_ all: [String: DiaWindows.Shown]) -> Bool {
        guard let id = diaWindowID, let shown = all[id], shown != diaShown else { return false }
        diaShown = shown
        let was = target
        applyTitle()
        return target != was
    }

    /// Reads the window again. False when it can't be read now.
    @discardableResult
    func read() -> Bool {
        guard let frame = AXWindow.frame(of: handle) else { return false }
        target.frame = frame
        updateTitle(AXWindow.copy(element, kAXTitleAttribute) ?? "")
        titleReads.readWhole()
        target.fullScreen = handle.isFullScreen() ?? false
        target.minimized = AXWindow.copy(element, kAXMinimizedAttribute) ?? false
        target.appHidden = watcher?.isHidden ?? false
        return true
    }

    /// Reads the title again when it changed while its browser was behind
    /// another app: the pairing is the only one to use it, so it is read when
    /// a pairing is about to (`WindowTitleReads`).
    func readTitleIfChanged() {
        guard titleReads.pairing(readable: watcher?.isStalled == false) else { return }
        updateTitle(AXWindow.copy(element, kAXTitleAttribute) ?? "")
    }

    /// Whether it has its browser's focus now, for the pairing.
    var isFocused: Bool { watcher?.hasFocus === self }
}

/// Watches one running browser's windows through one AXObserver: windows
/// coming and going, focused, moved, resized, minimized, renamed, hidden. Only
/// its browser windows are followed, the ones with tabs (`WindowKinds`): an
/// extension's palette, an app window or DevTools on its own is not.
@MainActor
final class BrowserWatcher {
    let pid: pid_t
    let bundleId: String
    let name: String
    private let app: NSRunningApplication
    private let element: AXUIElement
    private unowned let tracker: WindowTracker
    private var observer: AXObserver?

    private(set) var windows: [TrackedWindow] = []
    /// What each of the browser's standard windows has been seen to be, by
    /// window number.
    private var kinds = WindowKinds()
    /// The next look at each window not known yet, by window number.
    private var looks: [CGWindowID: DispatchWorkItem] = [:]
    /// Which window has the focus, and which window with a sidebar last had
    /// it (`BrowserFocus.State`). Every change is told to the tracker.
    private var focus = BrowserFocus.State()
    /// The window with a sidebar that last had the browser's focus, whether
    /// or not the browser is in front.
    var focused: TrackedWindow? { focus.shown.flatMap(window(id:)) }
    /// The followed window that has the browser's focus now: nil while a
    /// standard window that isn't followed has it (a palette, an app window).
    /// The browser then says its popup has the focus, and the window that
    /// last had it must not pass for the one meant.
    var hasFocus: TrackedWindow? { focus.has.flatMap(window(id:)) }

    private func window(id: Int) -> TrackedWindow? { windows.first { $0.id == id } }
    /// The windows awaiting the browser's word, by window number: since when,
    /// and the end of the wait.
    private var awaited: [CGWindowID: (since: CFTimeInterval, end: DispatchWorkItem)] = [:]
    /// Whether `act` is to run once the pairing that spoke is done.
    private var acting = false

    var isHidden: Bool { app.isHidden }

    init(_ app: NSRunningApplication, tracker: WindowTracker) {
        self.app = app
        self.tracker = tracker
        pid = app.processIdentifier
        bundleId = app.bundleIdentifier ?? ""
        name = app.localizedName ?? "Browser"
        element = AXUIElementCreateApplication(pid)
        // A hung browser in the background must not hold everything up.
        AXWindow.limitWaiting(on: element)
    }

    private var reach = BrowserReach()
    /// The browser did not answer in time. Until it is heard from again (any
    /// event, or its answer to the ask left with it), it is not asked on Space
    /// and display changes: each call would wait out its time on the main
    /// thread.
    var isStalled: Bool { reach.isStalled }
    /// Its events are listened for.
    var isWatching: Bool { observer != nil }

    /// A call got no answer in time: one ask is left with the browser, off
    /// the main thread, and its answer says when to look again. An idle
    /// browser behind another app sends no event that would (issue 202).
    func missed() {
        guard reach.missed() else { return }
        DragTrace.log("reach: \(bundleId) did not answer in time, waiting for it")
        ask()
    }

    private func ask() {
        let pid = pid
        Self.askQueue.async { [weak self] in
            let app = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(app, Float(BrowserReach.patience))
            var windows: CFTypeRef?
            let began = CACurrentMediaTime()
            let answer = AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &windows)
            let waited = CACurrentMediaTime() - began
            DispatchQueue.main.async { [weak self] in
                MainActor.assumeIsolated { self?.answered(answer != .cannotComplete, after: waited) }
            }
        }
    }

    /// Where the asks wait: each may wait as long as its browser takes.
    private static let askQueue = DispatchQueue(label: "betterlink.browser-asks", qos: .utility, attributes: .concurrent)

    private func answered(_ answered: Bool, after seconds: Double) {
        guard !stopped else { return }
        let next = reach.answered(answered, after: seconds)
        DragTrace.log(String(format: "reach: %@ %@ after %.0f ms: %@", bundleId, answered ? "answered" : "did not answer", seconds * 1000, "\(next)"))
        switch next {
        case .look:
            guard observer != nil else { return start() }
            scan()
            // Each read again, and a sidebar that waited for the browser opens.
            windows.forEach(tracker.scheduleSettle)
        case .ask(let wait):
            DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, !self.stopped else { return }
                    self.ask()
                }
            }
        case .rest: break
        }
    }

    /// Something other than Accessibility says the browser is there now (it
    /// finished launching, its extension connected): if it isn't watched, or
    /// stopped answering, it is asked again.
    private func isThere() {
        guard !stopped, observer == nil || isStalled else { return }
        reach.renew()
        missed()
    }

    /// Until a browser still launching has finished, when it couldn't be
    /// watched yet.
    private var launching: NSKeyValueObservation?

    private func couldNotStart() {
        if launching == nil, !app.isFinishedLaunching {
            launching = app.observe(\.isFinishedLaunching) { [weak self] _, _ in
                DispatchQueue.main.async { MainActor.assumeIsolated { self?.isThere() } }
            }
        }
        missed()
    }

    /// Starts watching, again when an earlier try failed: a browser that has
    /// only just launched may not answer yet. It is tried again when it
    /// answers, has finished launching, its extension connects, or it comes
    /// to the front.
    func start() {
        guard observer == nil else { return }
        var obs: AXObserver?
        let callback: AXObserverCallback = { _, element, notification, refcon in
            guard let refcon else { return }
            let watcher = Unmanaged<BrowserWatcher>.fromOpaque(refcon).takeUnretainedValue()
            let name = notification as String
            MainActor.assumeIsolated { watcher.event(name, element) }
        }
        guard AXObserverCreate(pid, callback, &obs) == .success, let obs else { return couldNotStart() }
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        // Dia: also what took the focus, on which Dia is asked what each
        // window shows (`DiaSpaceReader`).
        for n in Self.isDia(bundleId) ? Self.notifications + [kAXFocusedUIElementChangedNotification] : Self.notifications {
            let answer = AXObserverAddNotification(obs, element, n as CFString, refcon)
            guard answer == .cannotComplete else { continue }
            return couldNotStart()
        }
        launching = nil
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(obs), .defaultMode)
        observer = obs
        scan()
        // A window announced just before this may not have its title bar's
        // buttons yet, and is not announced again (`event`).
        if windows.isEmpty { DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.scan() } }
        if Self.isDia(bundleId) { DiaSpaceReader.shared.register(self) }
    }

    private static let notifications = [kAXFocusedWindowChangedNotification, kAXMainWindowChangedNotification, kAXWindowCreatedNotification,
                  kAXWindowMovedNotification, kAXWindowResizedNotification,
                  kAXWindowMiniaturizedNotification, kAXWindowDeminiaturizedNotification,
                  kAXApplicationHiddenNotification, kAXApplicationShownNotification,
                  // A window closed behind another moves no focus, and asked
                  // for on the window alone, Chrome's destroyed notification
                  // never came: asked for on the browser, it comes as the
                  // window starts to close (PR 210, measured on a Mac mini).
                  kAXUIElementDestroyedNotification]

    static func isDia(_ bundleId: String) -> Bool { bundleId == "company.thebrowser.dia" }

    /// Dia said which Space each of its windows shows: a window whose
    /// changed is paired again (its title now names that Space).
    func diaShown(_ all: [String: DiaWindows.Shown]) {
        for w in windows where w.diaShown(all) { tracker.onChange?(w.target) }
    }

    private var stopped = false

    func stop() {
        stopped = true
        launching = nil
        DiaSpaceReader.shared.unregister(self)
        if let obs = observer {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(obs), .defaultMode)
        }
        observer = nil
        focus = .init()
        for w in windows { w.settleWork?.cancel() }
        windows = []
        looks.values.forEach { $0.cancel() }
        looks = [:]
        awaited.values.forEach { $0.end.cancel() }
        awaited = [:]
    }

    // MARK: - Windows

    /// Finds the browser windows not followed yet. Accessibility lists only
    /// those on a Space that is showing, so a window missing from the list
    /// isn't gone.
    func scan() {
        guard observer != nil else { return }
        guard let all: [AXUIElement] = AXWindow.copy(element, kAXWindowsAttribute) else {
            if AXWindow.timedOut { missed() }
            return
        }
        consider(all, changed: false)
        if !isStalled { updateFocus() }
    }

    /// Lets go of windows the window server no longer has.
    func drop(missingFrom all: Set<UInt32>) {
        for w in windows where !all.contains(w.number) { remove(w) }
        forget(missingFrom: all)
    }

    /// Forgets what was known of windows the window server no longer has,
    /// and the looks still to come at them. The followed ones are let go by
    /// `remove`; this is for a window that was judged and never followed.
    func forget(missingFrom all: Set<UInt32>) {
        kinds.keep(all)
        for (n, look) in looks where !all.contains(n) {
            look.cancel()
            looks[n] = nil
        }
    }

    /// Lets go of followed windows that turned out not to be browser windows:
    /// followed while nothing could tell, and since then called a popup or an
    /// app window by the browser, or never seen with tabs once the browser
    /// showed some. Called on the settled pass, never mid-event. They are
    /// still open, so each gets its space back.
    func dropNotBrowser() {
        for w in windows where kinds.kind(of: w.number) == .notBrowser {
            DragTrace.log("kinds: \(bundleId) window \(w.number) is not a browser window after all: let go")
            letGo(w)
        }
    }

    /// Stops following a window that is still open.
    private func letGo(_ w: TrackedWindow) {
        for n in Self.windowEvents { if let obs = observer { AXObserverRemoveNotification(obs, w.element, n as CFString) } }
        remove(w, closed: false)
    }

    // MARK: - The browser's own word

    /// The browser's own word for this browser's windows, as the pairing has
    /// it now: what the extension calls the browser window each is paired
    /// with. `listening`: the extension is connected for this browser, so a
    /// word can come. Acted on after the pairing that says it is done.
    func said(_ words: [CGWindowID: WindowKinds.Word], listening: Bool) {
        let was = kinds
        if listening, !was.listening { isThere() }
        kinds.listening = listening
        kinds.said(words)
        guard kinds != was else { return }
        for (n, word) in words {
            guard let wait = awaited.removeValue(forKey: n) else { continue }
            wait.end.cancel()
            DragTrace.log(String(format: "kinds: %@ window %u waited %.0f ms for its word: %@", bundleId, n,
                                 (CACurrentMediaTime() - wait.since) * 1000, word == .normal ? "normal" : "not normal"))
        }
        guard !acting else { return }
        acting = true
        DispatchQueue.main.async { [weak self] in
            self?.acting = false
            self?.act()
        }
    }

    /// Acts on what each followed window is now known to be.
    private func act() {
        guard observer != nil else { return }
        for w in windows { judge(w.element, w.number) }
    }

    /// A window only the browser's word can tell is followed without a
    /// sidebar, and waits for that word no longer than `WindowKinds.wordWait`.
    private func awaitWord(for w: TrackedWindow) {
        let n = w.number
        let end = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self, let wait = self.awaited.removeValue(forKey: n) else { return }
                self.kinds.waited(n)
                DragTrace.log(String(format: "kinds: %@ window %u waited %.0f ms for its word: none came", self.bundleId, n,
                                     (CACurrentMediaTime() - wait.since) * 1000))
                self.act()
            }
        }
        awaited[n] = (CACurrentMediaTime(), end)
        DispatchQueue.main.asyncAfter(deadline: .now() + WindowKinds.wordWait, execute: end)
    }

    /// A window followed without a sidebar is a browser window: it gets one.
    private func show(_ w: TrackedWindow) {
        guard w.awaitsWord else { return }
        w.awaitsWord = false
        awaited.removeValue(forKey: w.number)?.end.cancel()
        let inFront = focus.gotSidebar(w.id)
        tracker.onKnown?(w)
        // It had the focus while it waited: it is the one in front now, so
        // the sidebar's shortcuts come on for it.
        if inFront {
            DragTrace.log("focus: window \(w.number) of \(bundleId), which has it, got its sidebar")
            tracker.focusChanged()
        }
        tracker.scheduleSettle(w)
    }

    /// Reads every window again, as far as the browser answers.
    func refresh() { for w in windows where !isStalled { refresh(w) } }

    /// Reads a window again, and reports it if anything changed.
    func refresh(_ w: TrackedWindow) {
        let old = w.target
        guard w.read() else {
            if AXWindow.timedOut { missed() }
            return
        }
        if w.target != old { tracker.onChange?(w.target) }
    }

    /// Looks at the standard windows among `wins` that are not followed, and
    /// follows the browser windows. All are read before any is judged: a
    /// palette read before the normal window beside it would get a sidebar
    /// for want of knowing that this browser shows its tabs.
    ///
    /// A window already judged not to be a browser window is not read again
    /// for being listed or focused (a palette left open would be walked on
    /// every switch between windows). `changed`: the event is one that can
    /// change what these very windows show, so they get their looks afresh.
    private func consider(_ wins: [AXUIElement], changed: Bool) {
        var found: [(win: AXUIElement, number: CGWindowID)] = []
        var read: [CGWindowID: WindowKinds.Reading] = [:]
        for win in wins where tracked(win) == nil {
            // A browser that has stopped answering is not asked about the rest.
            guard !isStalled else { break }
            AXWindow.limitWaiting(on: win) // kept as the window's element
            // One with a look to come is left to it.
            guard let n = AXWindow.number(of: win), looks[n] == nil, !found.contains(where: { $0.number == n }) else { continue }
            let look = changed || kinds.needsLook(n)
            guard look || kinds.kind(of: n) == .browser else { continue }
            guard AXWindow.isMain(win) else {
                // No answer is not a no: looked at again once it answers.
                if AXWindow.timedOut { missed() }
                continue
            }
            if kinds.isNew(n) { DragTrace.log("kinds: \(bundleId) window \(n) appeared") }
            if changed { kinds.startOver(n) }
            found.append((win, n))
            if look { read[n] = reading(win, n) }
        }
        guard !found.isEmpty else { return }
        // A browser not seen with tabs yet may show them by now in a window
        // followed while it was still opening: one is enough to know.
        if !kinds.readable, !read.values.contains(where: \.holdsTabs) {
            for w in windows {
                let r = reading(w.element, w.number)
                read[w.number] = r
                if r?.holdsTabs == true { break }
            }
        }
        take(read)
        for f in found { judge(f.win, f.number) }
    }

    /// One look at a window. Nil when it is gone, or its browser isn't answering.
    private func reading(_ win: AXUIElement, _ n: CGWindowID) -> WindowKinds.Reading? {
        guard !isStalled else { return nil }
        let r = AXWindow.tabs(in: win)
        if r == nil, AXWindow.timedOut { missed() }
        let cost = AXWindow.lastWalk
        DragTrace.log(String(format: "kinds: %@ window %u walked: %d calls, %.1f ms%@", bundleId, n, cost.calls, cost.ms, r == nil ? ", not read" : ""))
        return r
    }

    /// Takes in what a look found. When it is the first to show this browser's
    /// tabs, the windows followed so far are judged by them too.
    private func take(_ read: [CGWindowID: WindowKinds.Reading]) {
        let was = kinds.readable
        kinds.saw(read)
        for (n, r) in read {
            DragTrace.log("kinds: \(bundleId) window \(n): tab groups \(r.tabGroups), tabs \(r.tabs): \(kinds.kind(of: n))")
        }
        if kinds.readable != was { act() }
    }

    /// Acts on what a window is now known to be. A browser window is followed
    /// and gets its sidebar. One that only the browser's word can tell is
    /// followed without one, so the pairing can give that word. One that is
    /// not a browser window is left alone: if it had a sidebar it goes on the
    /// settled pass, and if it was only awaiting its word it is let go at
    /// once. A window whose tabs haven't been seen gets its next look.
    private func judge(_ win: AXUIElement, _ n: CGWindowID) {
        let w = tracked(win)
        switch kinds.kind(of: n) {
        case .browser:
            if let w { show(w) } else { follow(win, number: n, awaitingWord: false) }
        case .unknown:
            if w == nil, kinds.awaitsWord(n) { follow(win, number: n, awaitingWord: true) }
        case .notBrowser:
            if let w { w.awaitsWord ? letGo(w) : tracker.orderMayHaveChanged() }
        }
        lookAgain(at: win, n)
    }

    /// One more look at a window whose tabs haven't been seen, after the wait
    /// `WindowKinds` gives it (none once it is known). A one-shot timer:
    /// nothing runs once every window is known.
    private func lookAgain(at win: AXUIElement, _ n: CGWindowID) {
        guard looks[n] == nil, let wait = kinds.wait(for: n) else { return }
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.observer != nil else { return }
                self.looks[n] = nil
                guard let r = self.reading(win, n) else {
                    // Closed meanwhile. (A browser that isn't answering is
                    // looked at again once it does.)
                    if !self.isStalled, self.tracked(win) == nil { self.kinds.forget(n) }
                    return
                }
                self.take([n: r])
                let followed = self.tracked(win) != nil
                self.judge(win, n)
                // Followed only now, after the focus was last read (at launch
                // a window is still unknown then): whether it has the focus
                // is read again, else it waited for the next focus move.
                if !followed, self.tracked(win) != nil { self.updateFocus() }
            }
        }
        looks[n] = work
        DispatchQueue.main.asyncAfter(deadline: .now() + wait, execute: work)
    }

    private static let windowEvents = [kAXMovedNotification, kAXResizedNotification, kAXTitleChangedNotification, kAXUIElementDestroyedNotification]

    private func follow(_ win: AXUIElement, number: CGWindowID, awaitingWord: Bool) {
        guard tracked(win) == nil else { return }
        let w = TrackedWindow(element: win, number: number, watcher: self)
        guard w.read() else {
            if AXWindow.timedOut { missed() }
            return
        }
        w.awaitsWord = awaitingWord
        // A new Dia window: what Dia last said it shows, and ask again.
        if Self.isDia(bundleId) {
            _ = w.diaShown(DiaSpaceReader.shared.last)
            DiaSpaceReader.shared.request()
        }
        windows.append(w)
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        for n in Self.windowEvents {
            if let obs = observer { AXObserverAddNotification(obs, win, n as CFString, refcon) }
        }
        if awaitingWord { awaitWord(for: w) }
        tracker.onAdded?(w)
        tracker.scheduleSettle(w)
    }

    /// `closed`: the window is gone (Accessibility said so, or the window
    /// server no longer has it), rather than only no longer followed. Once:
    /// a window let go already is left alone, whichever says it second.
    func remove(_ w: TrackedWindow, closed: Bool = true) {
        guard windows.contains(where: { $0 === w }) else { return }
        w.settleWork?.cancel()
        windows.removeAll { $0 === w }
        focus.removed(w.id)
        awaited.removeValue(forKey: w.number)?.end.cancel()
        if closed { kinds.forget(w.number) }
        tracker.removed(w, closed: closed)
    }

    /// A look for closed windows is due (`dropClosed`), for the destroyed
    /// notifications told so far.
    private var lookingForClosed = false

    /// Lets go of the followed windows Accessibility says no longer exist
    /// (`WindowGone`): asked when the browser says a window was destroyed or
    /// the focus moved, which it does as a window starts to close, well
    /// before the window server lets the window go.
    ///
    /// Asked off the main thread, the window that had the focus first, and
    /// each one found gone is let go as soon as it is found (`WindowGone.order`).
    /// A browser closing a window answers for its others only once it is done:
    /// Chrome 9 to 56 ms a window, Dia 80 to 200 (MAC-MINI-16, 2026-12-11).
    /// Asked on the main thread, that wait held back everything else there,
    /// the sidebar leaving the screen and the extension's own word that the
    /// window closed (`SidebarController.browserClosed`) among it, and a window
    /// whose browser never answered held it for the whole call limit.
    private func dropClosed() {
        guard !isStalled, !windows.isEmpty else { return }
        let ids = WindowGone.order(windows.map(\.id), focused: focused?.id)
        let asks = ids.compactMap { id in windows.first { $0.id == id }.map { Ask(id: id, number: $0.number, element: $0.element) } }
        let app = bundleId
        Self.closedQueue.async { [weak self] in
            for a in asks {
                let began = CACurrentMediaTime()
                let answer = Self.answer(a.element)
                if DragTrace.enabled {
                    DragTrace.log(String(format: "closed?: window %u of %@ answered %@ in %.1f ms", a.number, app, "\(answer)", (CACurrentMediaTime() - began) * 1000))
                }
                guard WindowGone.closed([(id: a.id, answer: answer)]) == [a.id] else { continue }
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        guard let self, let w = self.windows.first(where: { $0.id == a.id }) else { return }
                        DragTrace.log("closed: Accessibility says window \(w.number) of \(app) no longer exists")
                        self.remove(w)
                    }
                }
            }
        }
    }

    /// One followed window to ask about, off the main thread.
    private struct Ask: @unchecked Sendable { let id: Int; let number: CGWindowID; let element: AXUIElement }

    /// Where `dropClosed` asks: one at a time for every browser, so a
    /// closing browser's waits never stack up on threads.
    private static let closedQueue = DispatchQueue(label: "betterlink.closed-windows", qos: .userInteractive)

    /// The app's window in `attr` (focused, main), off the main thread.
    nonisolated private static func window(_ app: AXUIElement, _ attr: String) -> AXUIElement? {
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, attr as CFString, &v) == .success, let v,
              CFGetTypeID(v) == AXUIElementGetTypeID() else { return nil }
        return (v as! AXUIElement)
    }

    /// What Accessibility answers for the window now.
    nonisolated private static func answer(_ win: AXUIElement) -> WindowGone.Answer {
        var role: CFTypeRef?
        switch AXUIElementCopyAttributeValue(win, kAXRoleAttribute as CFString, &role) {
        case .invalidUIElement: return .invalid
        case .cannotComplete: return .noAnswer
        default: return .there
        }
    }

    private func tracked(_ win: AXUIElement) -> TrackedWindow? { windows.first { CFEqual($0.element, win) } }

    /// `read`: the focused and main windows, asked already (off the main
    /// thread); asked here when nil.
    private func updateFocus(read: (AXUIElement?, AXUIElement?)? = nil) {
        // The focused window, then the main one (`BrowserFocus`).
        var reads: [BrowserFocus.Read?] = []
        let wins: [AXUIElement?] = read.map { [$0.0, $0.1] }
            ?? [kAXFocusedWindowAttribute, kAXMainWindowAttribute].map { AXWindow.copy(element, $0) }
        for win in wins {
            guard let win, let n = AXWindow.number(of: win) else { reads.append(nil); continue }
            consider([win], changed: false)
            reads.append(BrowserFocus.Read(followed: tracked(win).map(\.id), judged: !kinds.isNew(n)))
        }
        let has: TrackedWindow?
        switch BrowserFocus.answer(focused: reads[0], main: reads[1]) {
        case .followed(let id): has = window(id: id)
        case .elsewhere: has = nil
        // A popup or panel can have the focus with no main window reported:
        // the last one keeps it.
        case .kept: has = focused
        }
        let named = has.map { w in reads.contains { $0?.followed == w.id } } ?? false
        guard focus.moved(to: has?.id, sidebar: named && has?.awaitsWord == false) else { return }
        DragTrace.log(has.map { "focus: macOS says window \($0.number) of \(bundleId) has it" }
                      ?? "focus: macOS says a window of \(bundleId) that isn't followed has it")
        tracker.focusChanged()
    }

    /// Whether `w` is the browser's focused, main window: the one its menu
    /// commands act on.
    func isFocusedMain(_ w: TrackedWindow) -> Bool {
        guard let f: AXUIElement = AXWindow.copy(element, kAXFocusedWindowAttribute) else { return false }
        return CFEqual(f, w.element) && (AXWindow.copy(w.element, kAXMainAttribute) as Bool?) == true
    }

    /// Brings the window, and with it the browser, to the front.
    func activate(_ w: TrackedWindow) {
        if !isFocusedMain(w) { AXWindow.raise(w.element) }
        app.activate()
    }

    // MARK: - Events

    private func event(_ name: String, _ el: AXUIElement) {
        // It speaks again: look for what was missed meanwhile.
        if reach.heard() { scan() }
        switch name {
        case kAXFocusedWindowChangedNotification, kAXMainWindowChangedNotification:
            // Closing a window moves the focus off it: the browser says so
            // while macOS is still fading the window out.
            dropClosed()
            // Which window has the focus now is asked off the main thread too,
            // after the closed ones: a browser closing a window answers it
            // only once it is done (Chrome 51 to 77 ms, MAC-MINI-16,
            // 2026-12-11), and asked here, that wait held back the sidebar
            // leaving the screen.
            let app = element
            Self.closedQueue.async { [weak self] in
                let focus = (Self.window(app, kAXFocusedWindowAttribute), Self.window(app, kAXMainWindowAttribute))
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        guard let self, self.observer != nil else { return }
                        self.updateFocus(read: focus)
                        self.tracker.orderMayHaveChanged()
                    }
                }
            }
        case kAXWindowCreatedNotification:
            scan()
            // Followed or not (a window on another Space isn't): the browser has one more.
            tracker.focusChanged()
            // A window is often announced before it has its title bar's buttons.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.scan() }
        case kAXUIElementDestroyedNotification:
            // Asked for each followed window and for the whole browser. The
            // rest say an element is gone, and Accessibility then says which
            // followed windows no longer exist (`dropClosed`). The window
            // server's count stays the last word for one it misses.
            if let w = tracked(el) {
                DragTrace.log("closed: macOS says window \(w.number) of \(bundleId) is gone")
                remove(w)
            } else if !lookingForClosed {
                // Something else is gone: an element in a window, often a
                // dozen in a row as a window closes. At most one look is
                // waiting at a time, a few reads of followed windows each.
                lookingForClosed = true
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    self.lookingForClosed = false
                    DragTrace.log("closed: \(self.bundleId) says something is gone, looking for closed windows")
                    self.dropClosed()
                }
            }
        case kAXApplicationHiddenNotification, kAXApplicationShownNotification:
            refresh()
            // A window first seen while its browser was hidden settles now.
            if name == kAXApplicationShownNotification { windows.forEach(tracker.scheduleSettle) }
            tracker.orderMayHaveChanged()
        case kAXTitleChangedNotification:
            guard let w = tracked(el) else { return }
            // Behind another app, read at the next pairing (`WindowTitleReads`).
            guard w.titleReads.titleChanged(browserInFront: tracker.frontPid == pid) else { return }
            let title: String = AXWindow.copy(el, kAXTitleAttribute) ?? ""
            let was = w.target
            w.updateTitle(title)
            guard w.target != was else { return }
            tracker.onChange?(w.target)
        case kAXFocusedUIElementChangedNotification:
            // Dia: something took the focus, as on every switch of a
            // window's Space (64 of 64, MAC-MINI-16), which its title often
            // doesn't follow. Dia is asked which Space each window shows.
            DiaSpaceReader.shared.request()
        default: // moved, resized, minimized, back from the Dock
            guard let w = tracked(el) else {
                // A window judged not to be a browser window may show its tabs
                // now: it is back from the Dock, or was resized (leaving full
                // screen is a resize). A move changes nothing it shows.
                if name == kAXWindowDeminiaturizedNotification || name == kAXWindowResizedNotification,
                   let n = AXWindow.number(of: el), looks[n] == nil, kinds.kind(of: n) == .notBrowser {
                    consider([el], changed: true)
                }
                return
            }
            guard !tracker.isDragging(w) else { return }
            refresh(w)
            tracker.scheduleSettle(w)
        }
    }
}
