import AppKit
import BetterlinkCore
import Combine
import SwiftUI
import TabSyncCore

/// The betterlink sidebar: a panel beside every browser window of every attached
/// browser, each moving with its window and showing that window's tabs
/// (SidebarInstance). Here: the settings they share, which of the browser's
/// own windows each one is, and their places on screen. Settings live in
/// UserDefaults (they describe this Mac's screen, not rules).
@MainActor
final class SidebarController: ObservableObject {
    static let shared = SidebarController()

    @Published var enabled: Bool { didSet { save(); enabled ? start() : stop() } }
    @Published var side: SidebarSide { didSet { save(); instances.values.forEach { $0.refit() } } }
    /// The browsers the sidebar attaches to, by bundle id.
    @Published var attachTo: Set<String> {
        didSet {
            // Saved only once the user changes it, so until then every browser
            // installed later is attached too (review F5).
            defaults.set(Array(attachTo).sorted(), forKey: "sidebar.browsers")
            // A browser no longer attached is let go: its windows get their
            // space back (review F1).
            tracker.browserBundleIds = attachTo
        }
    }
    /// The sidebar takes over the browser's tabs: its own tab strip is switched
    /// to collapsed vertical tabs (see TabStripTakeover); the sidebar sits
    /// beside that column, never over it.
    @Published var takeOverTabs: Bool { didSet { save(); takenOver = []; takeOverFront() } }
    /// A link from another app whose page is already open in the browser
    /// profile it was routed to switches to that tab instead of opening a
    /// second one (`RoutedTab`). Off by default. It needs the browsers' tabs,
    /// so turning it on starts the tab sync even with the sidebar off.
    @Published var switchToOpenTab: Bool { didSet { save(); if switchToOpenTab { TabsModel.shared.start() } } }
    /// Shows and hides the sidebar of the window in front, while an attached
    /// browser is in front.
    @Published var shortcut: Shortcut { didSet { save(); hotKey.shortcut = shortcut; updateHotKey() } }
    /// Opens the Find Tab panel (every open tab, in every attached browser
    /// and profile), while an attached browser is in front.
    @Published var findShortcut: Shortcut { didSet { save(); findHotKey.shortcut = findShortcut; updateHotKey() } }
    /// Visit the Favorites of the window in front: ⌘1 opens its first
    /// Favorite or switches to its tab, and so on to the ninth. Registered
    /// only for Favorites that exist, while an attached browser is in front.
    @Published var favoriteShortcuts: FavoriteShortcuts { didSet { save(); updateHotKey() } }
    /// A hidden sidebar, or a full-screen window's, comes over the page while
    /// the pointer rests against the screen's edge on its side (SidebarPeek).
    @Published var peekOnEdge: Bool { didSet { save(); updatePeek() } }
    /// A tab you open as a new tab (⌘T, the browser's +, the New Tab field)
    /// moves to the top of the list, under the pinned tabs, in the browser's
    /// order too (`NewTabsFirst`). Off by default.
    @Published var newTabsFirst: Bool { didSet { save() } }
    /// Add Tab to Favorites, Previous Tab, Next Tab, Tab Above and Tab Below:
    /// none until picked; registered only while an attached browser is in front.
    @Published var picked: [PickedShortcut: Shortcut] { didSet { save(); updateHotKey() } }
    /// Previous Tab and Next Tab show the tab switcher: the window's tabs as
    /// cards with a picture of each page, most recent first, while their keys
    /// are held; each press moves the choice, and letting go switches
    /// (`TabSwitcherPanel`). Off: they step back and forward through the tabs
    /// had in front, like Back and Forward (`TabHistory`). On by default.
    @Published var tabPreviews: Bool { didSet { save(); if !tabPreviews { TabSwitcherPanel.shared.cancel() } } }
    /// The note a sidebar shows when one of its shortcuts worked: on, at the
    /// top, for every shortcut until changed (`ShortcutToasts`).
    @Published var toasts: ShortcutToasts { didSet { save() } }

    /// The Sidebar page's switch for one kind of shortcut's note.
    func toastShown(_ kind: ShortcutToasts.Kind) -> Binding<Bool> {
        Binding(get: { !self.toasts.off.contains(kind.name) },
                set: { self.toasts.set(kind, shown: $0) })
    }

    @Published private(set) var trusted = WindowTracker.isTrusted
    /// False when this macOS no longer says which window is which
    /// (`AXWindow.number`): then no window gets a sidebar.
    let canTellWindowsApart = AXWindow.numbersWindows
    /// False when the window server can't be asked for a window's corner
    /// radius on this Mac (`WindowServer.readsCorners`): then every sidebar
    /// is cut for `SidebarSeam.fallbackRadius`.
    let readsWindowCorners = WindowServer.readsCorners
    /// Why the shortcut couldn't be registered, for the setting.
    @Published private(set) var hotKeyProblem: String?
    /// Why the Find Tab shortcut couldn't be registered.
    @Published private(set) var findHotKeyProblem: String?
    /// Why a Favorite's shortcut couldn't be registered, or clashes with the others.
    @Published private(set) var favoriteHotKeyProblem: String?
    /// Why a picked shortcut couldn't be registered, or clashes.
    @Published private(set) var pickedProblems: [PickedShortcut: String] = [:]

    /// What a window gets when nothing was chosen for it: hidden or shown
    /// (`betterlink sidebar settings set --shown`, or the menu item with no
    /// browser in front), and how wide (the last width an edge was dragged to).
    private(set) var collapsed: Bool
    private(set) var width: Double

    let tracker: WindowTracker
    /// A sidebar for each window followed, by `WindowTracker.Target.id`.
    private var instances: [Int: SidebarInstance] = [:]
    /// The windows the sidebar has narrowed. It outlives the app, so a window
    /// narrowed before a relaunch is still known as narrowed (review: geometry
    /// alone can't tell a narrowed window from a freshly snapped one).
    private var memory = FitMemory()
    /// What was chosen for single windows: hidden or shown, and the width.
    private var chosen = WindowMemory()
    /// When macOS last rearranged the displays: it moves windows itself then.
    private(set) var screensChangedAt = Date.distantPast
    private var tokens: [NSObjectProtocol] = []
    private let hotKey = SidebarHotKey()
    private let findHotKey = SidebarHotKey(number: 2, shortcut: .findTabDefault)
    /// One for each of the first nine Favorites, numbered 3 to 11.
    private let favoriteHotKeys = (0..<FavoriteShortcuts.count).map { SidebarHotKey(number: UInt32(3 + $0)) }
    private let peek = SidebarPeekWatcher()
    /// The picked shortcuts, after the Favorites' 3 to 11: 12 on.
    private let pickedHotKeys: [PickedShortcut: SidebarHotKey] = Dictionary(uniqueKeysWithValues:
        PickedShortcut.all.enumerated().map { ($1, SidebarHotKey(number: UInt32(12 + $0))) })
    /// The tabs each browser profile had in front lately, by session.
    private var recent: [String: TabHistory] = [:]
    /// The same, most recent first and nothing dropped, for the tab switcher.
    private var recency: [String: TabRecency] = [:]
    /// Where Tab Above or Tab Below last went, in which window and from which
    /// tab: until the browser reports that the tab in front changed, the next
    /// press steps on from there, so pressing ⌘↓ twice quickly moves two rows.
    private var stepped: (window: Int, from: Int, to: Int)?
    /// A separate domain while `BETTERLINK_HOME` is set, like the menu bar icon.
    private let defaults = MenuBarIcon.defaults()

    private init() {
        let saved = SidebarSettings.load(defaults)
        // BETTERLINK_TRACE only: a browser to attach to that no installed betterlink does (`MotionTrace`'s runs).
        let traceAttach = DragTrace.enabled ? ProcessInfo.processInfo.environment["BETTERLINK_TRACE_ATTACH"].map { Set([$0]) } : nil
        let attach = traceAttach ?? saved.browsers ?? Self.defaultBrowsers()
        tracker = WindowTracker(browserBundleIds: attach)
        attachTo = attach
        collapsed = defaults.bool(forKey: "sidebar.collapsed")
        shortcut = saved.shortcut
        findShortcut = saved.findShortcut
        favoriteShortcuts = saved.favoriteShortcuts
        picked = saved.picked
        tabPreviews = saved.tabPreviews
        toasts = saved.toasts
        takeOverTabs = saved.takeOverTabs
        peekOnEdge = saved.peekOnEdge
        newTabsFirst = saved.newTabsFirst
        switchToOpenTab = saved.switchToOpenTab
        enabled = saved.enabled
        side = saved.side
        let w = defaults.double(forKey: "sidebar.width")
        width = SidebarGeometry.allows(w) ? w : 280
        memory = defaults.data(forKey: "sidebar.fitMemory").flatMap { try? JSONDecoder().decode(FitMemory.self, from: $0) } ?? FitMemory()
        chosen = defaults.data(forKey: "sidebar.windowMemory").flatMap { try? JSONDecoder().decode(WindowMemory.self, from: $0) } ?? WindowMemory()
        let alive = WindowServer.all()
        memory.prune(alive: alive)
        chosen.prune(alive: alive)
        tracker.onAdded = { [weak self] w in self?.added(w) }
        tracker.onKnown = { [weak self] w in self?.known(w) }
        tracker.onRemoved = { [weak self] w, closed in self?.removed(w, closed: closed) }
        tracker.onChange = { [weak self] t in self?.changed(t) }
        tracker.onSettle = { [weak self] t in self?.settled(t) }
        tracker.onFocus = { [weak self] in self?.focusChanged() }
        tracker.onScreen = { [weak self] settled in self?.arrange(settled: settled) }
        tracker.onDragStart = { [weak self] id in self?.instances[id]?.panel?.windowNumber }
        hotKey.onPress = { [weak self] in self?.toggle() }
        MotionTrace.listen { [weak self] n in
            guard let self, let i = self.instances.values.first(where: { $0.window.number == n }) else {
                return DragTrace.log("trace toggle: no sidebar for window \(n)")
            }
            self.toggle(i)
        }
        hotKey.shortcut = shortcut
        // Over the attached browser window in front; with none in front, in
        // the middle of the screen with the pointer.
        findHotKey.onPress = { [weak self] in CommandBarPanel.shared.toggle(over: self?.front?.browserFrame) }
        findHotKey.shortcut = findShortcut
        for (n, hk) in favoriteHotKeys.enumerated() { hk.onPress = { [weak self] in self?.visitFavorite(n) } }
        pickedHotKeys[.saveTab]?.onPress = { [weak self] in self?.saveFrontTab() }
        pickedHotKeys[.recentBack]?.onPress = { [weak self] in self?.previousOrNext(back: true) }
        pickedHotKeys[.recentForward]?.onPress = { [weak self] in self?.previousOrNext(back: false) }
        pickedHotKeys[.tabAbove]?.onPress = { [weak self] in self?.stepInSidebar(by: -1) }
        pickedHotKeys[.tabBelow]?.onPress = { [weak self] in self?.stepInSidebar(by: 1) }
        pickedHotKeys[.undo]?.onPress = { [weak self] in self?.undo(forward: false) }
        pickedHotKeys[.redo]?.onPress = { [weak self] in self?.undo(forward: true) }
        pickedHotKeys[.copyCleanLink]?.onPress = { [weak self] in self?.copyFrontLink() }
        tokens.append(NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                                             object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.screensChangedAt = Date() }
        })
        // Pro began or ended: themes and the Favorites shortcuts follow it.
        tokens.append(NotificationCenter.default.addObserver(forName: ProModel.changed, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.restyleAll()
                self.updateFavoriteKeys()
            }
        })
        // `betterlink bar show`.
        tokens.append(DistributedNotificationCenter.default().addObserver(
            forName: AgentCommand.barNotice, object: nil, queue: .main
        ) { [weak self] note in
            let token = note.object as? String
            MainActor.assumeIsolated {
                CommandBarPanel.shared.show(over: self?.front?.browserFrame)
                DistributedNotificationCenter.default().postNotificationName(
                    AgentCommand.barShownNotice, object: token, userInfo: nil, deliverImmediately: true)
            }
        })
        // macOS posts this whenever any app's Accessibility permission changes.
        tokens.append(DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name("com.apple.accessibility.api"), object: nil, queue: .main
        ) { [weak self] _ in
            // The new value is readable a moment after the notification.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                MainActor.assumeIsolated { self?.trustMayHaveChanged() }
            }
        })
        applyForAll() // set while betterlink wasn't running
    }

    /// Called at launch: sets back any browser's enhanced user interface a
    /// betterlink that stopped mid-motion left off (`EnhancedUI.recover`),
    /// and brings the sidebar back if it was on.
    func restore() {
        EnhancedUI.shared.recover()
        if enabled { start() }
        // Links from other apps look for their tab from the first one on.
        if switchToOpenTab { TabsModel.shared.start() }
    }

    func requestTrust() { WindowTracker.requestTrust() }

    /// Every sidebar paints its theme again (Pro began or ended, a theme being tried).
    func restyleAll() { for i in instances.values { i.restyle() } }

    /// Every installed browser the sidebar attaches to until the list is
    /// changed (`Browser.attachesByDefault`).
    static func defaultBrowsers() -> Set<String> {
        Set(AppModel.installedBrowsers().filter(\.attachesByDefault).map(\.bundleId))
    }

    /// Picks up settings another process wrote (`betterlink sidebar settings
    /// set`, through AgentCommand): only what differs is set, so each change
    /// takes effect as it does from the Sidebar page.
    func reloadSettings() {
        // Every value read before any is applied: applying one saves them all.
        let saved = SidebarSettings.load(defaults)
        if let a = saved.browsers, a != attachTo { attachTo = a }
        if saved.side != side { side = saved.side }
        if saved.takeOverTabs != takeOverTabs { takeOverTabs = saved.takeOverTabs }
        if saved.peekOnEdge != peekOnEdge { peekOnEdge = saved.peekOnEdge }
        if saved.newTabsFirst != newTabsFirst { newTabsFirst = saved.newTabsFirst }
        if saved.switchToOpenTab != switchToOpenTab { switchToOpenTab = saved.switchToOpenTab }
        if saved.shortcut != shortcut { shortcut = saved.shortcut }
        if saved.findShortcut != findShortcut { findShortcut = saved.findShortcut }
        if saved.favoriteShortcuts != favoriteShortcuts { favoriteShortcuts = saved.favoriteShortcuts }
        if saved.picked != picked { picked = saved.picked }
        if saved.tabPreviews != tabPreviews { tabPreviews = saved.tabPreviews }
        if saved.toasts != toasts { toasts = saved.toasts }
        if saved.enabled != enabled { enabled = saved.enabled }
        // `betterlink tabs rename` names tabs from another process.
        TabNamesModel.shared.reload()
        applyForAll()
    }

    /// `--shown` and `--width` are for every window, also one that had its own:
    /// AgentTabs marks them, since the saved value alone may not have changed.
    /// Hiding and showing slide as the shortcut does.
    private func applyForAll() {
        if defaults.bool(forKey: "sidebar.shownForAll") {
            defaults.removeObject(forKey: "sidebar.shownForAll")
            setCollapsed(defaults.bool(forKey: "sidebar.collapsed"))
        }
        let w = defaults.double(forKey: "sidebar.width")
        if defaults.bool(forKey: "sidebar.widthForAll"), SidebarGeometry.allows(w) {
            defaults.removeObject(forKey: "sidebar.widthForAll")
            width = w
            chosen.forgetWidths()
            saveChosen()
            instances.values.forEach { $0.setWidth(w) }
        }
    }

    // MARK: - Show and hide

    /// The window the shortcut and the menu item act on: the focused window of
    /// the attached browser in front.
    private var front: SidebarInstance? { tracker.frontWindow.flatMap { instances[$0.id] } }

    /// The menu item: for the window in front, or with no browser in front for
    /// every window.
    var toggleTitle: String {
        if let i = front { return i.hidden || i.awaitsBrowser ? "Show Sidebar" : "Hide Sidebar" }
        return allHidden ? "Show Sidebars" : "Hide Sidebars"
    }

    /// Every window's sidebar is hidden, also when the shortcut hid them one at
    /// a time; with no windows, as the setting says.
    private var allHidden: Bool { WindowMemory.allHidden(instances.values.map(\.hidden), setting: collapsed) }

    /// The shortcut and the menu item: hide the sidebar and give the window its
    /// space back, or show it and make room again.
    func toggle() {
        guard enabled else { return }
        guard let i = front else { return setCollapsed(!allHidden) }
        toggle(i)
    }

    /// Hides or shows one window's sidebar, and keeps that choice for the window.
    func toggle(_ i: SidebarInstance) {
        // Over the page no longer: it slides in beside the window, or away.
        peek.watch(nil)
        if i.awaitsBrowser { i.openNow() } else { i.toggle() }
        chosen.set(hidden: i.hidden, window: i.window.number, pid: i.window.target.pid)
        saveChosen()
        updatePickedKeys()
    }

    /// Every window's sidebar, and those of windows still to come.
    private func setCollapsed(_ hide: Bool) {
        collapsed = hide
        defaults.set(hide, forKey: "sidebar.collapsed")
        chosen.forgetHidden()
        saveChosen()
        for i in instances.values where i.hidden != hide { i.toggle() }
        updatePickedKeys()
    }

    /// The shortcut is registered only while an attached browser is the front
    /// app, so it never takes the keys from another app, betterlink's own
    /// shortcut setting included (review F2).
    private func updateHotKey() {
        let on = enabled && front != nil
        if on != hotKey.isRegistered {
            DragTrace.log("hot keys: \(on ? "on" : "off"), front window \(tracker.frontWindow.map { "\($0.number)" } ?? "none")")
        }
        hotKey.setRegistered(on)
        if hotKeyProblem != hotKey.problem { hotKeyProblem = hotKey.problem }
        findHotKey.setRegistered(on)
        if findHotKeyProblem != findHotKey.problem { findHotKeyProblem = findHotKey.problem }
        updateFavoriteKeys()
        updatePickedKeys()
    }

    /// The Undo and Redo shortcuts: the sidebar's last step, taken back or
    /// done again, as ⌘Z does in the sidebar. A beep when there is nothing.
    /// `fromBar`: picked in the Command Bar, whose note shows also without keys.
    func undo(forward: Bool, fromBar: Bool = false) {
        let done = SidebarLibraryModel.shared.turn(forward: forward)
        guard let step = done.step, done.problem == nil else { NSSound.beep(); return }
        if let i = front { tell(ShortcutToasts.kind(forward ? .redo : .undo), in: i, forward ? "Redo" : "Undo", detail: step.label, fromBar: fromBar) }
    }

    /// The picked shortcuts: each registered while an attached browser is in
    /// front, unless another sidebar shortcut has its keys.
    func updatePickedKeys() {
        var problems: [PickedShortcut: String] = [:]
        for p in PickedShortcut.all {
            guard let hk = pickedHotKeys[p] else { continue }
            let s = picked[p]
            var problem = p.problem(s, toggle: shortcut, find: findShortcut, favorites: favoriteShortcuts, picked: picked)
            if let s { hk.shortcut = s }
            // Tab Above and Tab Below follow the list on screen, so a hidden
            // sidebar leaves their keys to the browser.
            let needsList = p == .tabAbove || p == .tabBelow
            let on = front.map { !needsList || !($0.hidden || $0.awaitsBrowser) } ?? false
            hk.setRegistered(enabled && on && s != nil && problem == nil)
            if problem == nil, s != nil { problem = hk.problem }
            problems[p] = problem
        }
        if pickedProblems != problems { pickedProblems = problems }
    }

    /// Notes each browser profile's tab in front, for Previous and Next Tab.
    private func noteRecent(_ sessions: [BrowserSession]) {
        for s in sessions {
            // The browser reported the tab Tab Above or Below went to, or another.
            if let st = stepped, let a = s.store.entry(st.window)?.tabs.first(where: \.active), a.id != st.from { stepped = nil }
            guard let w = s.store.orderedWindows.first(where: \.window.focused),
                  let tab = w.tabs.first(where: \.active) else { continue }
            recent[s.socketPath, default: TabHistory()].visited(tab.id)
            recency[s.socketPath, default: TabRecency()].visited(tab.id)
        }
        let live = Set(sessions.map(\.socketPath))
        recent = recent.filter { live.contains($0.key) }
        recency = recency.filter { live.contains($0.key) }
    }

    /// A press of Previous Tab or Next Tab: the tab switcher with previews
    /// on, else a step back or forward.
    private func previousOrNext(back: Bool) {
        guard tabPreviews else { return stepRecent(back: back) }
        guard let keys = picked[back ? .recentBack : .recentForward] else { return }
        TabSwitcherPanel.shared.press(forward: !back, keys: keys)
    }

    /// Where the tab switcher opens: the window in front, its browser
    /// profile, and its tabs in the order the switcher shows them
    /// (`TabRecency.order`), each as the browser last said with the name you
    /// gave it, if any.
    struct SwitcherPlace {
        var instance: SidebarInstance
        var session: BrowserSession
        var windowId: Int
        var tabs: [BrowserTab]
        var names: [Int: String]
    }

    func switcherPlace() -> SwitcherPlace? {
        guard enabled, let i = front, let f = favorites(of: i), let w = f.match.window else { return nil }
        let s = f.match.session
        let order = (recency[s.socketPath] ?? TabRecency()).order(window: w.tabs.map(\.id), active: w.tabs.first(where: \.active)?.id)
        let byId = Dictionary(w.tabs.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let tabs = order.compactMap { byId[$0] }
        var names: [Int: String] = [:]
        for t in tabs { if let n = i.name(of: t) { names[t.id] = n } }
        return SwitcherPlace(instance: i, session: s, windowId: w.id, tabs: tabs, names: names)
    }

    /// The tab switcher switched without showing itself (the keys were let go
    /// at once): the note says so, as Previous Tab and Next Tab always did.
    func switched(to tab: BrowserTab, back: Bool, in i: SidebarInstance, fromBar: Bool = false) {
        tell(ShortcutToasts.kind(back ? .recentBack : .recentForward), in: i, back ? "Previous tab" : "Next tab",
             detail: i.name(of: tab) ?? i.current(tab).title, fromBar: fromBar)
    }

    /// Whether `i` is still the window in front (the tab switcher closes
    /// when another window or app comes forward).
    func isFront(_ i: SidebarInstance) -> Bool { front === i }

    /// Previous or Next Tab has a tab to go to in `s`, for the Command Bar's rows.
    func canStepRecent(back: Bool, in s: BrowserSession) -> Bool {
        if tabPreviews { return (switcherPlace()?.tabs.count ?? 0) >= 2 }
        let open = Set(s.store.orderedWindows.flatMap { $0.tabs.map(\.id) })
        var h = recent[s.socketPath] ?? TabHistory()
        return (back ? h.back(open: open) : h.forward(open: open)) != nil
    }

    /// Previous or Next Tab: the tab the browser profile of the window in
    /// front had before or after, skipping closed tabs.
    func stepRecent(back: Bool, fromBar: Bool = false) {
        // A pick in the Command Bar does what a quick press of the keys does.
        if tabPreviews, fromBar { return TabSwitcherPanel.shared.switchAtOnce(forward: !back) }
        guard enabled, let i = front, let f = favorites(of: i) else { return }
        let s = f.match.session
        let open = Set(s.store.orderedWindows.flatMap { $0.tabs.map(\.id) })
        var h = recent[s.socketPath] ?? TabHistory()
        let id = back ? h.back(open: open) : h.forward(open: open)
        recent[s.socketPath] = h
        guard let id, let tab = s.store.orderedWindows.lazy.flatMap(\.tabs).first(where: { $0.id == id }) else { return }
        TabsModel.shared.activate(tab, in: s)
        tell(ShortcutToasts.kind(back ? .recentBack : .recentForward), in: i, back ? "Previous tab" : "Next tab", detail: i.name(of: tab) ?? i.current(tab).title, fromBar: fromBar)
    }

    /// Tab Above and Tab Below: the open tab `step` rows from the one in
    /// front, in the order the window's sidebar shows them (Favorites, the
    /// saved links in open folders, then the window's own tabs with their
    /// groups), not the browser's tab order. Closed links, links in closed
    /// folders and tabs in collapsed groups are skipped, as the list skips
    /// them; the ends wrap around.
    func stepInSidebar(by step: Int, fromBar: Bool = false) {
        guard enabled, let i = front, !i.hidden, let f = favorites(of: i), let w = f.match.window else { return }
        let m = f.match
        let loose = w.tabs.filter { !m.links.claimed.contains($0.id) }
        // Icons only, the column has no group headers: every loose tab shows.
        let tabRows: [SidebarRowID] = i.compact
            ? loose.map { .tab($0.id) }
            : SidebarView.tabRows(TabGroupRuns.rows(loose, groups: w.groups))
        let rows = SidebarRows.visible(f.profile, active: m.activeLinks, tabRows: tabRows)
        let active = w.tabs.first(where: \.active)?.id
        var from = active
        if let st = stepped, st.window == w.id, st.from == active { from = st.to }
        guard let to = SidebarRows.stepTab(from: from, by: step, in: SidebarRows.openTabs(in: rows, links: m.links)),
              let tab = m.byId[to] else { return }
        stepped = (w.id, active ?? -1, to)
        TabsModel.shared.activate(tab, in: m.session)
        tell(ShortcutToasts.kind(step < 0 ? .tabAbove : .tabBelow), in: i, step < 0 ? "Tab above" : "Tab below", detail: i.name(of: tab) ?? i.current(tab).title, fromBar: fromBar)
    }

    /// The tab you are on in the window in front becomes a Favorite of its
    /// sidebar and stays that Favorite's tab, as the tab menu's Add to
    /// Favorites does. A tab already a saved link's saves nothing.
    private func saveFrontTab() {
        guard enabled, let i = front, let f = favorites(of: i),
              let tab = f.match.window?.tabs.first(where: \.active), !tab.url.isEmpty,
              !f.match.links.claimed.contains(tab.id) else { return }
        // Full (`SidebarProfile.maxFavorites`), or no Sidebar Profile to save
        // in: the refusal a Mac makes for a key that can't act.
        guard !f.profile.favoritesFull, !f.profile.isNoProfile else { NSSound.beep(); return }
        let link = SidebarView.saved(i.current(tab), name: i.name(of: tab))
        let lib = SidebarLibraryModel.shared
        lib.change(profile: f.profile.id, undoable: true) { $0.addFavorite(link) }
        guard lib.library.allLinkIDs.contains(link.id) else { return }
        SidebarHoldsModel.shared.hold(tab, for: link.id, in: f.match.session)
        tell(ShortcutToasts.kind(.saveTab), in: i, "Added to Favorites", detail: link.title)
    }

    /// Copy Clean Link: the address of the tab you are on in the window in
    /// front, without tracking parameters (`CleanLink`), on the clipboard.
    private func copyFrontLink() {
        guard enabled, let i = front, let f = favorites(of: i),
              let tab = f.match.window?.tabs.first(where: \.active), !tab.url.isEmpty else { NSSound.beep(); return }
        let url = i.current(tab).url
        // The sidebar's note says it where the keys were pressed; without
        // one (hidden, or notes off) the screen's toast still does.
        let said = tell(ShortcutToasts.kind(.copyCleanLink), in: i, "Clean link copied", detail: CleanLink.summary(CleanLink.clean(url).removed))
        TabsModel.copyClean(url, toast: !said)
    }

    /// Where the Command Bar opened: the browser window in front, its tab,
    /// and its Sidebar Profile when it has a sidebar.
    struct BarPlace {
        var instance: SidebarInstance?
        var session: BrowserSession
        var windowId: Int?
        var tab: BrowserTab?
        var profile: SidebarProfile?
        var match: SidebarLook.Match?
    }

    /// The window in front with its sidebar's Sidebar Profile; with no
    /// sidebar there, the browser window the extension last reported focused.
    func barPlace() -> BarPlace? {
        if enabled, let i = front, let f = favorites(of: i) {
            return BarPlace(instance: i, session: f.match.session, windowId: f.match.window?.id,
                            tab: f.match.window?.tabs.first(where: \.active).map { i.current($0) },
                            profile: f.profile.isNoProfile ? nil : f.profile, match: f.match)
        }
        // No sidebar to say: the browser app in front, its focused or only
        // window. With betterlink's own window in front, the browser that was
        // in front before it.
        var pid = NSWorkspace.shared.frontmostApplication.map { Int($0.processIdentifier) }
        if pid == Int(ProcessInfo.processInfo.processIdentifier) { pid = TabsModel.shared.lastBrowserPid }
        return CommandBarActions.front(TabsModel.shared.sessions, frontPid: pid).map {
            BarPlace(session: $0.session, windowId: $0.windowId, tab: $0.tab)
        }
    }

    /// Add Tab to Favorites from the Command Bar, as the shortcut does.
    func saveTab(_ tab: BrowserTab, in p: BarPlace) {
        guard let i = p.instance, let profile = p.profile, let m = p.match, !profile.favoritesFull,
              !m.links.claimed.contains(tab.id) else { NSSound.beep(); return }
        let link = SidebarView.saved(i.current(tab), name: i.name(of: tab))
        let lib = SidebarLibraryModel.shared
        lib.change(profile: profile.id, undoable: true) { $0.addFavorite(link) }
        if lib.library.allLinkIDs.contains(link.id) { SidebarHoldsModel.shared.hold(tab, for: link.id, in: m.session) }
    }

    /// Each Favorite's shortcut is registered while its Favorite exists in the
    /// window in front: one with no Favorite stays the browser's (⌘5 with
    /// three Favorites still goes to the fifth tab). Called when the window
    /// in front, what it shows, or the library changes. `library`: the one
    /// about to be published, when it is.
    private func updateFavoriteKeys(library: SidebarLibrary? = nil) {
        let set = favoriteShortcuts
        let count: Int? = enabled && ProModel.shared.isPro ? front.flatMap { favorites(of: $0, library: library)?.profile.favorites.count } : nil
        // The show/hide and Find a Tab shortcuts keep their keys if a Favorite has the same.
        let on = Set(set.registered(favorites: count).filter { set[$0] != shortcut && set[$0] != findShortcut })
        var problem = set.problem(toggle: shortcut, find: findShortcut)
        for (n, hk) in favoriteHotKeys.enumerated() {
            if let s = set[n] { hk.shortcut = s }
            hk.setRegistered(on.contains(n))
            if problem == nil, let p = hk.problem, set[n] != nil { problem = p }
        }
        if favoriteHotKeyProblem != problem { favoriteHotKeyProblem = problem }
    }

    /// A window's Sidebar Profile and its tabs as they are now, also when its
    /// sidebar is hidden (a hidden sidebar's own look isn't kept up to date).
    /// A browser profile showing no Sidebar Profile has `SidebarProfile.noProfile`:
    /// its tabs, for Tab Above and Below, and no Favorites.
    private func favorites(of i: SidebarInstance, library: SidebarLibrary? = nil) -> (profile: SidebarProfile, match: SidebarLook.Match)? {
        guard let m = look(for: i).match else { return nil }
        let p = i.folders.applied(to: library ?? SidebarLibraryModel.shared.library).profile(for: m.profile?.ref) ?? SidebarProfile.noProfile
        return (p, m.resolving(p))
    }

    /// A Favorite's shortcut: its Favorite in the window in front, opened or
    /// switched to as a click on it does.
    private func visitFavorite(_ index: Int) {
        guard enabled, let i = front, let f = favorites(of: i), f.profile.favorites.indices.contains(index) else { return }
        let link = f.profile.favorites[index]
        i.openOrSwitch(link, f.match)
        tell(ShortcutToasts.favorites, in: i, "Favorite \(index + 1)", detail: link.title, keys: favoriteShortcuts[index])
    }

    /// The note in `i`'s sidebar that a shortcut of `kind` worked, unless
    /// notes are off for it or the sidebar is hidden. `keys`: the ones
    /// pressed, the picked shortcut's unless given. True when it shows.
    @discardableResult
    private func tell(_ kind: ShortcutToasts.Kind, in i: SidebarInstance, _ title: String, detail: String? = nil,
                      keys: Shortcut? = nil, fromBar: Bool = false) -> Bool {
        let k = keys ?? PickedShortcut.all.first(where: { $0.name == kind.name }).flatMap({ picked[$0] })
        // A key press always has keys; a Command Bar pick of an action with
        // no shortcut set says what it did without them.
        guard toasts.shows(kind), !i.hidden, k != nil || fromBar else { return false }
        i.showToast(ShortcutToast(title: title, detail: detail, keys: k?.display ?? ""), at: toasts.position)
        return true
    }

    /// Opens or closes folders from a click in one window's sidebar: in that
    /// window only (`WindowFolders`). The file takes the click too, as the
    /// state a new window starts with.
    func setOpen(_ change: SidebarOpenChange, from clicked: SidebarInstance) {
        let lib = SidebarLibraryModel.shared
        for i in instances.values where i !== clicked { i.absorbOpen(change, in: lib.library) }
        clicked.applyOpen(change, in: lib.library)
        remember(folders: clicked, in: lib.library)
        lib.setOpen(change)
    }

    /// Keeps which folders a window's sidebar has open across launches.
    func remember(folders i: SidebarInstance, in library: SidebarLibrary) {
        chosen.set(folders: i.folders.kept(in: library), window: i.window.number, pid: i.window.target.pid)
        saveChosen()
    }

    // MARK: - Lifecycle

    /// The tab sync, while the sidebar is on.
    private var feeds: [AnyCancellable] = []
    private var sessions: [BrowserSession] = []
    /// The browser windows the extension reported last (`WindowPairing.reported`).
    private var reported: Set<WindowPairing.Hit> = []
    private var profiles: [String: SidebarLook.Profile] = [:]
    /// Every profile name of each browser, by bundle id (TabsModel.browserProfileNames).
    private var browserProfileNames: [String: Set<String>] = [:]
    private var ledger = HoldLedger()

    private func start() {
        trusted = WindowTracker.isTrusted
        guard trusted else { WindowTracker.requestTrust(); return }
        TabsModel.shared.start()
        if feeds.isEmpty {
            // @Published says what is about to be set: use what the sink is given.
            feeds = [
                TabsModel.shared.$sessions.sink { [weak self] s in
                    guard let self else { return }
                    self.sessions = s
                    self.noteRecent(s)
                    self.traceListed()
                    // A window came or went on the browser's side, which it
                    // says at once and whatever has the focus: the windows
                    // are counted again (one the window server no longer has
                    // is closed), and a sidebar whose window is no longer on
                    // screen goes, even before Accessibility says it is gone.
                    let reported = WindowPairing.reported(in: s)
                    let cameOrWent = reported != self.reported
                    if cameOrWent, DragTrace.enabled { DragTrace.log("windows: the extension reports \(reported.count), was \(self.reported.count)") }
                    self.reported = reported
                    self.pair(countingWindows: cameOrWent)
                    if cameOrWent { self.tracker.orderMayHaveChanged() }
                },
                TabsModel.shared.$profiles.sink { [weak self] p in
                    self?.profiles = p.mapValues { SidebarLook.Profile(ref: $0.ref, name: $0.name, color: $0.color) }
                    // The pairing reads the profiles' names (a Dia window's
                    // title names its profile), and looks again with them.
                    self?.pair()
                },
                TabsModel.shared.$browserProfileNames.sink { [weak self] n in
                    self?.browserProfileNames = n
                    self?.pair()
                },
                SidebarHoldsModel.shared.$ledger.sink { [weak self] l in
                    self?.ledger = l
                    self?.refreshLooks()
                },
                // Each sidebar follows the library itself (`SidebarInstance.libraryChanged`).
                SidebarLibraryModel.shared.$library.sink { [weak self] lib in
                    self?.updateFavoriteKeys(library: lib)
                },
            ]
        }
        tracker.start()
    }

    private func stop() {
        feeds = []
        giveSpaceBack() // every window at once, not one after another as each is let go
        tracker.stop() // lets every window go (removed)
        takenOver = []
        arrange()
    }

    /// Gives every window the sidebar narrowed its space back. Called when
    /// the app quits or the sidebar is turned off.
    func giveSpaceBack() { giveSpaceBack(of: Array(instances.values)) }

    /// A tab was renamed or lost its name: every sidebar's rows say so.
    func tabNamesChanged() { instances.values.forEach { $0.namesChanged() } }

    /// Every window moved together (`AXWindow.placeNow`): the wait is the
    /// slowest window's, bounded however many there are and whatever their
    /// browsers do (review F3). A window whose browser didn't answer keeps
    /// its record, so it is recognised later instead of narrowed again, and
    /// is sent nothing more, also when it is let go (`stop()`, review F2).
    /// `clock` and `pause`: the time, and waiting (tests step their own).
    ///
    /// Each moved window's browser has its enhanced user interface held off
    /// for the moves (`EnhancedUI`, one hold per browser, read and set
    /// within the bound) and set back after, also within it: a browser that
    /// doesn't answer the read is hung, and is sent nothing. Returns the
    /// windows whose browser missed a call.
    @discardableResult
    func giveSpaceBack(of all: [SidebarInstance], clock: @escaping () -> Double = CACurrentMediaTime,
                       pause: @escaping (Double) -> Void = AXWindow.sleep) -> Set<ObjectIdentifier> {
        let began = clock()
        let moves = all.compactMap { $0.spaceBack() }
        let pids = Set(moves.map(\.pid))
        var hung: Set<pid_t> = []
        var held: [pid_t] = []
        for pid in pids.sorted() {
            // Its read, set and read back may each wait `placeCall`; none is begun that could end past the bound.
            guard clock() - began + 3 * AXWindow.placeCall <= AXWindow.placeBound else { break }
            let h = EnhancedUI.shared.hold(pid, by: self, wait: AXWindow.placeCall)
            held.append(pid)
            if h.missed { hung.insert(pid) }
        }
        // Time kept for setting each flag back (read back only if time is left: else a crash record keeps it).
        let reserve = Double(held.filter { !hung.contains($0) && EnhancedUI.shared.turnedOff($0) }.count) * AXWindow.placeCall
        let missed = AXWindow.placeNow(moves, hung: hung, began: began, reserve: reserve, clock: clock, pause: pause)
        // Every call setting a flag back, the windows' own holds' included (one may be the last owner when the
        // loop above ran out of time before its browser), is begun only when it can end within the bound.
        let inBound = { clock() - began + AXWindow.placeCall <= AXWindow.placeBound }
        for i in all {
            i.releaseFlag(wait: AXWindow.placeCall, within: inBound)
            if missed.contains(ObjectIdentifier(i.window.handle)) { i.letAlone() } else { i.unpair() }
        }
        for pid in held {
            EnhancedUI.shared.release(pid, by: self, wait: AXWindow.placeCall, retries: 0, sets: inBound, readsBack: inBound)
        }
        return missed
    }

    private func trustMayHaveChanged() {
        let now = WindowTracker.isTrusted
        guard now != trusted else { return }
        trusted = now
        if enabled && now { start() }
    }

    private func save() {
        defaults.set(enabled, forKey: "sidebar.enabled")
        defaults.set(side.rawValue, forKey: "sidebar.side")
        shortcut.save(defaults, key: "sidebar.shortcut")
        findShortcut.save(defaults, key: "sidebar.findShortcut")
        favoriteShortcuts.save(defaults)
        for p in PickedShortcut.all { p.save(picked[p], defaults) }
        defaults.set(tabPreviews, forKey: SidebarSettings.tabPreviewsKey)
        toasts.save(defaults)
        defaults.set(takeOverTabs, forKey: "sidebar.takeOverTabs")
        defaults.set(peekOnEdge, forKey: "sidebar.peek")
        defaults.set(newTabsFirst, forKey: "sidebar.newTabsFirst")
        defaults.set(switchToOpenTab, forKey: RoutedTab.defaultsKey)
    }

    private func saveMemory() {
        if let d = try? JSONEncoder().encode(memory) { defaults.set(d, forKey: "sidebar.fitMemory") }
    }

    private func saveChosen() {
        if let d = try? JSONEncoder().encode(chosen) { defaults.set(d, forKey: "sidebar.windowMemory") }
    }

    // MARK: - Windows

    /// Windows followed for their title and place only, by id: they get no
    /// sidebar until the browser's word, through the pairing, says they are
    /// browser windows (BrowserWatcher).
    private var awaiting: [Int: TrackedWindow] = [:]

    private func added(_ w: TrackedWindow) {
        guard !w.awaitsWord else {
            awaiting[w.id] = w
            return pair(countingWindows: true)
        }
        let t = w.target
        instances[w.id] = SidebarInstance(window: w, sidebar: self,
                                          hidden: chosen.hidden(window: w.number, pid: t.pid) ?? collapsed,
                                          width: chosen.width(window: w.number, pid: t.pid) ?? width,
                                          folders: chosen.folders(window: w.number, pid: t.pid))
        pair(countingWindows: true)
        arrange()
    }

    /// A window that waited for the browser's word is a browser window. If
    /// it has the focus, the watcher says so next (`focusChanged`), which
    /// takes over its tabs and turns the shortcuts on.
    private func known(_ w: TrackedWindow) {
        awaiting[w.id] = nil
        added(w)
    }

    /// `closed`: the window is gone; else only no longer followed, and it gets
    /// its space back.
    private func removed(_ w: TrackedWindow, closed: Bool) {
        guard let i = instances.removeValue(forKey: w.id) else {
            // One that was only awaiting the browser's word: no sidebar to close.
            if awaiting.removeValue(forKey: w.id) != nil {
                DragTrace.log("removed: window \(w.number) of \(w.target.bundleId), \(closed ? "closed" : "no longer followed"), awaiting its word")
                pair(countingWindows: true)
            }
            return
        }
        DragTrace.log("removed: window \(w.number) of \(w.target.bundleId), \(closed ? "closed" : "no longer followed")")
        i.close(closed: closed)
        takenOver.remove(w.id)
        awaitingTakeover.remove(w.id)
        if closed {
            windowClosed(w)
            chosen.forget(window: w.number)
            saveChosen()
        }
        pair(countingWindows: true)
        arrange()
    }

    private func changed(_ t: WindowTracker.Target) {
        guard let i = instances[t.id] else {
            if awaiting[t.id] != nil { pair() }
            return
        }
        let was = i.reported
        i.reported = t
        if was.title != t.title { pair() }
        // Minimized, full screen or hidden, or back: its sidebar goes or comes.
        // Else it only moved, and the panel with it.
        if was.fullScreen != t.fullScreen || was.minimized != t.minimized || was.appHidden != t.appHidden {
            if was.fullScreen != t.fullScreen { i.readCorner(t.fullScreen ? "full screen" : "out of full screen") }
            tracker.orderMayHaveChanged()
        } else {
            i.follow()
        }
    }

    private func settled(_ t: WindowTracker.Target) {
        // A browser that never says where its windows moved is asked now
        // (`PlaceRefresh`); its answer pairs again when it comes.
        let ask = PlaceRefresh.sessions(pid: Int(t.pid), app: t.appName, in: sessions)
        if !ask.isEmpty {
            DragTrace.log("places: \(t.appName) never says where its windows moved, asking \(ask.count) session(s)")
            TabsModel.shared.refresh(ask)
        }
        guard let i = instances[t.id] else {
            if awaiting[t.id] != nil { pair(countingWindows: true) }
            return
        }
        i.settle(t)
        pair(countingWindows: true) // by where it rests now
        if awaitingTakeover.remove(t.id) != nil { takeOverFront() }
    }

    private func focusChanged() {
        TabSwitcherPanel.shared.frontChanged()
        pair(countingWindows: true)
        takeOverFront()
        updateHotKey()
        updatePeek()
    }

    /// Records a window whose sidebar is open: where it is, and the pair's frame.
    func paired(_ w: TrackedWindow, browser: CGRect, pair: CGRect) {
        let e = FitMemory.Entry(bundleId: w.target.bundleId, window: w.number, inner: browser, outer: pair)
        guard memory.fitted(browser, window: w.number) != e else { return }
        memory.record(e)
        saveMemory()
    }

    /// The window's sidebar couldn't open (no room beside it): kept closed for
    /// that window, as if hidden with the shortcut.
    func refused(_ i: SidebarInstance) {
        chosen.set(hidden: true, window: i.window.number, pid: i.window.target.pid)
        saveChosen()
        updatePickedKeys() // Tab Above and Below go back to the browser
    }

    /// The window's sidebar is closed: nothing narrowed to remember.
    func unpaired(_ w: TrackedWindow) {
        memory.forget(window: w.number)
        saveMemory()
    }

    /// The record of a window whose sidebar was open (this launch or an
    /// earlier one) that is still where it was.
    func narrowedBefore(_ w: TrackedWindow, at frame: CGRect) -> FitMemory.Entry? { memory.fitted(frame, window: w.number) }

    /// The window closed (`removed`): its record is kept as a closed one's.
    func windowClosed(_ w: TrackedWindow) {
        memory.close(window: w.number, bundleId: w.target.bundleId, at: w.target.frame)
        saveMemory()
    }

    /// Every record dropped, for tests: a rig's window is no other rig's copy.
    func forgetNarrowed() { memory = FitMemory() }

    /// The pair's frame for a window whose sidebar opens for the first time,
    /// when its browser opened it at a narrowed window's frame or size
    /// (`FitMemory.before`).
    func pairBefore(_ w: TrackedWindow, at frame: CGRect) -> CGRect? {
        guard let pair = memory.before(frame, window: w.number, bundleId: w.target.bundleId) else { return nil }
        DragTrace.log("reopened: window \(w.number) of \(w.target.bundleId) came at a narrowed window's size, the pair's frame is \(pair)")
        saveMemory()
        return pair
    }

    /// A drag gave one window's sidebar this width: windows still to come take
    /// it too, and the others keep theirs, across a relaunch as well.
    func widthChosen(_ w: Double, for i: SidebarInstance) {
        for other in Array(instances.values) + [i] {
            chosen.set(width: other.chosenWidth, window: other.window.number, pid: other.window.target.pid)
        }
        width = w
        defaults.set(w, forKey: "sidebar.width")
        saveChosen()
    }

    // MARK: - Which tabs

    /// The extension says its browser window `windowId` closed: the window
    /// paired with it is let go now (`WindowPairing.followed(pairedWith:)`).
    /// In Dia this is the first definite word, since Dia answers
    /// Accessibility nothing while it closes a window; in Chrome it backs up
    /// Accessibility's.
    func browserClosed(session: String, windowId: Int) {
        let followed = instances.values.map(\.window) + awaiting.values
        guard let id = WindowPairing.followed(pairedWith: .init(session: session, windowId: windowId), in: found),
              let w = followed.first(where: { $0.id == id }) else { return }
        DragTrace.log("closed: window \(w.number) of \(w.target.bundleId) is browser window \(windowId), which closed")
        tracker.closed(w)
    }

    private var pairing = WindowPairing()
    private var found: [Int: WindowPairing.Found] = [:]
    private var pairAgain: DispatchWorkItem?
    /// The browsers' windows as the window server last listed them, on every
    /// Space: what a pairing counts the windows at a place against.
    private var server: [WindowPairing.ServerWindow] = []

    /// Works out again which of the browsers' own windows each window is
    /// (WindowPairing), then what each sidebar shows: whenever either side
    /// says something new (the tab lists, a window's title, its resting
    /// place, the focus, a window coming or going).
    ///
    /// `countingWindows`: reads the window server's list again first. Only on
    /// what can change it (a window made, closed, come to rest or focused, an
    /// app coming forward, the extension reporting one more or fewer), never
    /// when tab lists or titles arrive, however often, and never on a timer.
    /// A followed window the list no longer has is closed
    /// (`WindowPairing.closed`): it is let go, which comes back here.
    private func pair(countingWindows: Bool = false) {
        guard let h = Displays.primaryHeight else { return }
        // Every window followed, those still awaiting the browser's word too:
        // the pairing is what gives it.
        let followed = (instances.values.map(\.window) + awaiting.values).sorted { $0.id < $1.id }
        if countingWindows, followed.isEmpty {
            server = []
        } else if countingWindows {
            let began = CACurrentMediaTime()
            let pids = Set(followed.map(\.target.pid))
            let read = WindowServer.windows(of: Set(pids.map { Int($0) }))
            if DragTrace.enabled {
                DragTrace.log(String(format: "windows: the window server's list read in %.2f ms, %d of the browsers' at the standard layer",
                                     (CACurrentMediaTime() - began) * 1000, read?.filter { $0.layer == 0 }.count ?? -1))
            }
            // One awaiting the browser's word closes like any other.
            let gone = WindowPairing.closed(followed.map(\.number), in: read)
            if let w = followed.first(where: { gone.contains($0.number) }) {
                DragTrace.log("closed: the window server no longer has window \(w.number) of \(w.target.bundleId)")
                tracker.closed(w)
                return
            }
            if let read {
                server = read
                // A window that was judged and never followed says nothing
                // when it closes: what was known of it goes with the list.
                tracker.forget(missingFrom: Set(read.map(\.number)), of: pids)
            }
        }
        // Titles that changed behind another app are read now, for this look.
        followed.forEach { $0.readTitleIfChanged() }
        let windows = followed.map { w -> WindowPairing.Window in
            let t = w.target
            let ax = SidebarGeometry.ax(fromCocoa: t.frame, mainScreenHeight: h)
            return .init(id: t.id, pid: Int(t.pid), app: t.appName,
                         frame: WindowBounds(left: ax.minX, top: ax.minY, width: ax.width, height: ax.height),
                         title: t.title, focused: w.isFocused, shownURL: t.diaTabURL)
        }
        // Popups and app windows the extension reports are handed over too:
        // each accounts for its own window where the windows at a place are
        // counted, and what a window is paired with is the browser's word for it.
        let before = pairing.byFocus, was = found
        let others = WindowPairing.unlisted(server, followed: Set(followed.map(\.number)))
        // Each session's browser profile name: a Dia window's title names the
        // profile it shows, and Dia shows every profile in one window.
        let names = Dictionary(sessions.compactMap { s in s.instance.flatMap { profiles[$0] }.map { (s.id, $0.name) } },
                               uniquingKeysWith: { a, _ in a })
        // And every profile its browser has: a Dia title naming none of
        // them shows a Space on some profile's data, told by its tab's title.
        let all = Dictionary(sessions.compactMap { s in s.instance.flatMap { profiles[$0] }.flatMap { p in browserProfileNames[p.ref.browser].map { (s.id, $0) } } },
                             uniquingKeysWith: { a, _ in a })
        found = pairing.update(windows, others: others, in: sessions, now: CACurrentMediaTime(), profileNames: names, browserProfiles: all)
        reportLost(windows, was: was, others: others, now: CACurrentMediaTime())
        checkUnseen(windows, others: others, now: CACurrentMediaTime())
        if DragTrace.enabled {
            let numbers = Dictionary(followed.map { ($0.id, $0.number) }, uniquingKeysWith: { a, _ in a })
            let number = { (id: Int) in numbers[id].map { String($0) } ?? "?" }
            for (id, f) in found where was[id] != f { DragTrace.log("pair: window \(number(id)): \(f)") }
            let after = pairing.byFocus
            for (id, hit) in after where before[id] != hit { DragTrace.log("pairing: window \(number(id)) is window \(hit.windowId) of \(hit.session) by the focus") }
            for (id, hit) in before where after[id] != hit { DragTrace.log("pairing: window \(number(id)) is no longer window \(hit.windowId) of \(hit.session) by the focus") }
        }
        // The browser's own word for each window, and whether one can come.
        var words: [pid_t: [CGWindowID: WindowKinds.Word]] = [:]
        for w in followed {
            guard let word = WindowWord.word(for: found[w.id] ?? .unseen, in: sessions) else { continue }
            words[w.target.pid, default: [:]][w.number] = word == .normal ? .normal : .other
        }
        tracker.said(words) { [sessions] in !WindowPairing.candidates(pid: Int($0.pid), app: $0.name, in: sessions).isEmpty }
        refreshLooks()
        // A word on the focus counts once it has held: one more look then.
        pairAgain?.cancel()
        pairAgain = pairing.settlesAt.map { at in
            let work = DispatchWorkItem { [weak self] in self?.pair() }
            DispatchQueue.main.asyncAfter(deadline: .now() + max(0, at - CACurrentMediaTime()) + 0.01, execute: work)
            return work
        }
    }

    // MARK: - A sidebar that can't see its tabs

    /// Since when each shown sidebar has said it can't see its window's tabs.
    private var unseenSince: [Int: Double] = [:]
    private var lastUnseenReport = -Double.infinity
    private var lastLostReport = -Double.infinity

    /// A shown sidebar whose pairing let go while its window is still
    /// followed (Nick, macOS 27, Dia: every tab click blanked the sidebar
    /// for a moment until it was hidden and shown) writes what the pairing
    /// saw, at most every `UnseenReporting.again`, so the cause can be read off.
    private func reportLost(_ windows: [WindowPairing.Window], was: [Int: WindowPairing.Found], others: [Int: [WindowBounds]],
                            now: Double) {
        var lost: [Int: WindowPairing.Hit] = [:]
        for w in windows where instances[w.id]?.isShown == true {
            guard case .window(let hit)? = was[w.id] else { continue }
            if case .window? = found[w.id] { continue }
            lost[w.id] = hit
        }
        guard !lost.isEmpty else { return }
        DragTrace.log("lost: \(lost.count) shown sidebar(s) let go of their browser window")
        guard now - lastLostReport >= UnseenReporting.again - 1e-9 else { return }
        lastLostReport = now
        UnseenReport.write(reason: "lost", windows: windows, stuck: [], lost: lost, others: others, sessions: sessions,
                           byFocus: pairing.byFocus)
    }
    private var unseenLook: DispatchWorkItem?

    /// A shown sidebar that has said "can't see this window's tabs" for
    /// `UnseenReporting.grace` while its browser is connected writes what the
    /// pairing saw to ~/Library/Logs/betterlink/sidebar-unseen.json, so the
    /// cause can be read off (`UnseenReport`).
    private func checkUnseen(_ windows: [WindowPairing.Window], others: [Int: [WindowBounds]], now: Double) {
        // What the sidebar says, not only the pairing: a Dia profile without
        // the extension says so (`missingExtension`), and isn't stuck.
        // A copy that said hello and sent no tabs is stuck too: written up
        // with what it waits on (`BrowserSession.stall`).
        let stuck = windows.filter { w in
            instances[w.id].map { i in
                guard i.isShown else { return false }
                switch look(for: i) {
                case .unseen, .waitingForTabs: return true
                default: return false
                }
            } ?? false
        }
        unseenSince = unseenSince.filter { id, _ in stuck.contains { $0.id == id } }
        for w in stuck where unseenSince[w.id] == nil { unseenSince[w.id] = now }
        unseenLook?.cancel()
        unseenLook = nil
        guard !stuck.isEmpty else { return }
        let plan = UnseenReporting.plan(stuck: stuck.map { unseenSince[$0.id] ?? now }, lastReport: lastUnseenReport, now: now)
        if plan.report {
            lastUnseenReport = now
            UnseenReport.write(reason: "unseen", windows: windows, stuck: Set(stuck.map(\.id)), others: others,
                               sessions: sessions, byFocus: pairing.byFocus)
        }
        if let at = plan.lookAgainAt {
            let work = DispatchWorkItem { [weak self] in self?.pair() }
            unseenLook = work
            DispatchQueue.main.asyncAfter(deadline: .now() + max(0, at - now) + 0.01, execute: work)
        }
    }

    /// The browser windows the extension has listed, for the trace.
    private var listed: Set<String> = []

    /// Trace only: says when the extension first lists a window, and as what
    /// (normal, popup, app). Set against the watcher's "appeared" line for the
    /// same window, it gives how long the browser's own word takes to arrive.
    private func traceListed() {
        guard DragTrace.enabled else { return }
        var now: Set<String> = []
        for s in sessions {
            for w in s.store.orderedWindows {
                let key = "\(s.browser) pid \(s.browserPid) window \(w.id)"
                now.insert(key)
                if !listed.contains(key) { DragTrace.log("ext: \(key) listed as \(w.window.type ?? "no type")") }
            }
        }
        listed = now
    }

    /// Only the sidebars on screen, and each only when what it shows differs:
    /// a tab changing in one window redraws no other window's sidebar.
    private func refreshLooks() {
        for i in instances.values where i.isShown { i.show(look(for: i)) }
        // The window in front may show another Sidebar Profile, or its first.
        updateFavoriteKeys()
    }

    /// What a window's sidebar shows, from the tab sync as it is now.
    private func look(for i: SidebarInstance) -> SidebarLook {
        let t = i.window.target
        let w = WindowPairing.Window(id: t.id, pid: Int(t.pid), app: t.appName, frame: nil, title: t.title, shownURL: t.diaTabURL)
        return .make(found[t.id] ?? .unseen, pid: Int(t.pid), app: t.appName, title: t.title, diaSpace: t.diaSpace, sessions: sessions, profiles: profiles,
                     browserProfiles: browserProfileNames, ledger: ledger,
                     showsNobodysSpace: { [pairing] in pairing.showsNobodysSpace(w, browserProfiles: $0) })
    }

    // MARK: - On screen

    func isOnScreen(_ w: TrackedWindow) -> Bool { w.handle.isOnScreen }

    /// Puts every sidebar in its place: beside its window and next to it among
    /// the other windows, or out of sight. `settled`: a moment after the event,
    /// when windows and Spaces have stopped moving. Reads the window list once
    /// for all of them, and only on an event.
    func arrange(settled: Bool = false) {
        PerfTrace.span(settled ? "arrange, settled" : "arrange") { arrangeNow(settled: settled) }
    }

    private func arrangeNow(settled: Bool) {
        if !instances.isEmpty {
            let onScreen = WindowServer.onScreen()
            for i in instances.values { i.present(onScreen: onScreen, settled: settled) }
        }
        // What tabs show keeps to the moment only while someone can be
        // watching it change: a sidebar on screen and a browser in front.
        let interval = PublishPacer.interval(sidebarOnScreen: instances.values.contains(where: \.isShown), browserInFront: tracker.browserInFront)
        if TabsModel.shared.interval != interval { TabsModel.shared.interval = interval }
        refreshLooks()
        updateHotKey()
        updatePeek()
    }

    /// Watches the pointer for the window in front while its sidebar can come
    /// over the page, and for nothing otherwise (SidebarPeekWatcher).
    private func updatePeek() {
        let i = enabled && peekOnEdge ? front : nil
        peek.watch(i.flatMap { $0.peekPlaces() != nil ? $0 : nil })
    }

    // MARK: - Taking over the tabs

    /// Windows already taken over, by id.
    private var takenOver: Set<Int> = []
    /// Windows with a takeover run in progress, by id.
    private var takingOver: Set<Int> = []
    /// Windows whose run ended because the browser didn't answer.
    private var awaitingTakeover: Set<Int> = []
    /// Browsers (bundle ids) where a press did not do what it was for: their
    /// tab strips are left alone for the rest of this launch.
    private var takeoverGaveUp: Set<String> = []

    /// The window that has the focus, its browser in front: the only one the
    /// browser's menu acts on. Each window gets its run when it comes forward.
    private func takeOverFront() {
        guard takeOverTabs, let w = tracker.frontWindow, instances[w.id] != nil, !takenOver.contains(w.id) else { return }
        takeOver(w)
    }

    /// Switches a window's tab strip to vertical tabs and collapses it
    /// (Chromium browsers). The sidebar sits beside the collapsed column and
    /// never covers it (Nick, 2026-11-24).
    ///
    /// One look at a time (`TabStripTakeoverFlow`), each from what the window
    /// is seen to be (`TabStripReading`): an item is pressed only when the
    /// window shows the other state, and the next looks check the press did
    /// what it was for. Seen not to have, it is pressed back and that browser
    /// is left alone. A window whose state can't be seen is left as it is (Nick,
    /// 2026-11-25: Brave with vertical tabs on was switched back and forth on
    /// every return).
    ///
    /// The browser's menu acts on whichever of its windows is focused and only
    /// catches up a moment after a window comes forward, so nothing is read or
    /// pressed until this window is the focused main window of the browser in
    /// front, and each look waits for the browser to lay the strip out.
    private func takeOver(_ w: TrackedWindow) {
        // One run per window at a time: a second, started on coming back to the
        // window within a look, would press what the first just pressed.
        guard Browser.known(bundleId: w.target.bundleId)?.family == .chromium, !takeoverGaveUp.contains(w.target.bundleId),
              takingOver.insert(w.id).inserted else { return }
        takeOverLook(w, look: 0, flow: .init())
    }

    private func takeOverLook(_ w: TrackedWindow, look: Int, flow: TabStripTakeoverFlow) {
        let id = w.id
        guard look < 20 else { takingOver.remove(id); return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self, weak w] in
            guard let self else { return }
            // Another window or app came forward, this one closed, or the
            // setting went off: the run ends here, and the next time starts
            // from what the window then shows.
            guard let w, self.takeOverTabs, self.tracker.frontWindow === w, self.instances[id] != nil else { self.takingOver.remove(id); return }
            guard w.watcher?.isFocusedMain(w) == true else {
                if AXWindow.timedOut { return self.takeoverMissed(w) }
                return self.takeOverLook(w, look: look + 1, flow: flow)
            }
            let t = w.target
            var flow = flow
            let began = CACurrentMediaTime()
            let reading = TabStripTakeover.read(pid: t.pid, window: w.element)
            if TabStripTakeover.missed { return self.takeoverMissed(w) }
            let step = flow.step(reading)
            DragTrace.log(String(format: "takeover: look %d read in %.1f ms: %@ -> %@", look, (CACurrentMediaTime() - began) * 1000,
                                 reading.summary, "\(step)"))
            switch step {
            case .press(let item):
                guard TabStripTakeover.press(item, pid: t.pid) else {
                    // An item that can't be pressed after all: nothing more for this window.
                    return TabStripTakeover.missed ? self.takeoverMissed(w) : self.finishTakeover(id)
                }
                DragTrace.log("takeover: pressed \(item) in \(t.bundleId)")
                self.takeOverLook(w, look: look + 1, flow: flow)
            case .pressBack(let item):
                let undone = TabStripTakeover.press(item, pid: t.pid)
                DragTrace.log("takeover: \(item) did not show in \(t.bundleId); pressed back \(undone), left alone from now")
                self.takeoverGaveUp.insert(t.bundleId)
                self.finishTakeover(id)
            case .lookAgain:
                self.takeOverLook(w, look: look + 1, flow: flow)
            case .done:
                self.finishTakeover(id) // as wanted, or can't be told
            case .undecided:
                self.takingOver.remove(id) // not written off: its next time in front looks again
            }
        }
    }

    /// The browser stopped answering: the run ends, for each look would hold
    /// up the main thread again. A new one starts once it answers and the
    /// window is settled (`BrowserWatcher.missed`), from what it then shows.
    private func takeoverMissed(_ w: TrackedWindow) {
        DragTrace.log("takeover: \(w.target.bundleId) did not answer, left until it does")
        takingOver.remove(w.id)
        awaitingTakeover.insert(w.id)
        w.watcher?.missed()
    }

    private func finishTakeover(_ id: Int) {
        takenOver.insert(id)
        takingOver.remove(id)
    }
}
