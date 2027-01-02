import AppKit
import BetterlinkCore
import Combine
import SwiftUI
import TabSyncCore

/// The Command Bar: a small panel over the browser window that finds, as you
/// type, any open tab in every attached browser and profile, the window's
/// saved links, actions on the tab you are on, the browser's own pages and
/// betterlink's pages, and does the one picked (`CommandBar` ranks them).
/// A typed address opens; other words can be searched for. Opened with its
/// shortcut (⌃⌥F unless changed) while an attached browser is in front, the
/// sidebar's magnifying glass, or `betterlink bar show`. Like the sidebar it
/// never takes the browser out of the front until something is picked.
@MainActor
final class CommandBarPanel {
    static let shared = CommandBarPanel()

    private var panel: Panel?
    private let state = CommandBarState()
    /// Where it was opened, read once as it opens: what its actions act on.
    private var place: SidebarController.BarPlace?
    private var keys: Any?
    /// Follows browsers connecting while it is open (`connected`).
    private var watch: AnyCancellable?
    private var connectedKey = ""
    /// Follows the sidebar's shortcuts while it is open (`readKeys`).
    private var keysWatch: AnyCancellable?

    var isShown: Bool { panel?.isVisible == true }

    /// `window`: the attached browser window it opens over (Cocoa
    /// coordinates), or nil to open in the middle of the screen with the
    /// pointer, when no attached browser window is in front.
    func toggle(over window: CGRect?) { isShown ? close() : show(over: window) }

    func show(over window: CGRect?) {
        TabsModel.shared.start()
        place = SidebarController.shared.barPlace()
        state.open(place: place, fixed: fixedEntries(place), pages: pagesSession(place))
        readKeys()
        let panel = self.panel ?? makePanel()
        self.panel = panel
        // Made each time it opens and dropped when it closes, so tab changes
        // redraw nothing while it is closed.
        panel.contentView = NSHostingView(rootView: CommandBarView(state: state) { [weak self] r in self?.pick(r) })
        // The screen showing the most of the window, else the one with the pointer.
        let screens = NSScreen.screens
        var screen: NSScreen? = nil
        if let w = window {
            screen = screens.filter { $0.frame.intersects(w) }
                .max { $0.frame.intersection(w).area < $1.frame.intersection(w).area }
        }
        if screen == nil {
            screen = screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main
        }
        if let visible = screen?.visibleFrame {
            let m = Metrics.current
            let tallest = Self.height(rows: m.visibleRows, metrics: m, limit: visible.height * 0.8)
            area = Self.place(over: window, screen: visible, tallest: tallest)
        } else {
            area = nil
        }
        state.resized = nil
        state.show([])
        state.resized = { [weak self] rows in self?.fit(rows: rows) }
        fit(rows: 0)
        // Laid out before it is on screen and key. Its first layout resizes
        // the panel to its rows and asks for the field's focus; run inside the
        // key panel with the pointer over the rows, SwiftUI dropped that focus
        // request and typing went nowhere (traced on MAC-MINI-16: no
        // makeFirstResponder call at all; 4 of 8 opens without this, 78 of 78 with it).
        panel.contentView?.layoutSubtreeIfNeeded()
        panel.makeKeyAndOrderFront(nil)
        watchKeys(true)
        loadRecent()
        // Opened right after betterlink starts, no browser has connected yet
        // (`start()` only begins connecting), so the place, its actions and the
        // browser's pages were read from nothing: "Extensions" found nothing on
        // every first open (MAC-MINI-16, 5 of 5 launches). Read them again as
        // browsers connect, keeping what is typed.
        connectedKey = Self.connectedKey(TabsModel.shared.sessions)
        watch = TabsModel.shared.$sessions.receive(on: RunLoop.main).sink { [weak self] list in self?.connected(list) }
        // A shortcut changed while it is open (`betterlink sidebar settings
        // set`, a Pro license) shows in its rows at once. objectWillChange
        // comes before the change; on the next turn of the run loop it is made.
        keysWatch = SidebarController.shared.objectWillChange.merge(with: ProModel.shared.objectWillChange)
            .receive(on: RunLoop.main).sink { [weak self] _ in self?.readKeys() }
    }

    /// The sidebar's shortcuts that work now, for the rows that do the same
    /// (`CommandBar.shortcut`): as saved, less any macOS refused to register
    /// (another app holds the keys), so a row never shows keys that do nothing.
    private func readKeys() {
        let s = SidebarController.shared
        var k = CommandBar.Keys.working(enabled: s.enabled, toggle: s.shortcut, find: s.findShortcut, favorites: s.favoriteShortcuts,
                                        picked: s.picked, pro: ProModel.shared.isPro)
        if s.hotKeyProblem != nil { k.toggle = nil }
        if s.findHotKeyProblem != nil { k.find = nil }
        for p in s.pickedProblems.keys { k.picked[p] = nil }
        let favorites = place?.profile.map(CommandBar.favoritePositions) ?? [:]
        if state.keys != k { state.keys = k }
        if state.favorites != favorites { state.favorites = favorites }
    }

    /// What decides the bar's actions and pages: which browser profiles are
    /// connected and what their extensions run. Tabs changing don't change it.
    nonisolated static func connectedKey(_ sessions: [BrowserSession]) -> String {
        sessions.map { s in [s.socketPath, s.ops.sorted().joined(separator: ","), s.acts.sorted().joined(separator: ",")].joined(separator: "|") }
            .sorted().joined(separator: ";")
    }

    private func connected(_ sessions: [BrowserSession]) {
        let key = Self.connectedKey(sessions)
        guard isShown, key != connectedKey else { return }
        connectedKey = key
        place = SidebarController.shared.barPlace()
        state.reread(place: place, fixed: fixedEntries(place), pages: pagesSession(place))
        readKeys()
        loadRecent()
        if state.stack.isEmpty, !state.query.isEmpty { find(state.query) }
    }

    /// The browser's recently closed tabs and reading list, read as it opens.
    private func loadRecent() {
        guard let p = place, p.session.can(act: "recent") else { return }
        let s = p.session
        Task { @MainActor in
            let a = await TabsModel.shared.ask(.act("recent"), to: s)
            guard a.ok, let r = a.result, self.isShown else { return }
            self.state.recent = Self.recentEntries(r)
        }
    }

    /// Recently closed tabs and the reading list as rows.
    nonisolated static func recentEntries(_ r: JSONValue) -> [CommandBar.Entry] {
        let closed = (r["closed"]?.array ?? []).compactMap { c -> CommandBar.Entry? in
            guard let id = c["sessionId"]?.string, let url = c["url"]?.string else { return nil }
            let title = c["title"]?.string ?? ""
            return .init(id: "closed:" + id, kind: .closed, title: title.isEmpty ? TabSearch.shown(url) : title, detail: TabSearch.shown(url), url: url)
        }
        let reading = (r["reading"]?.array ?? []).compactMap { e -> CommandBar.Entry? in
            guard let url = e["url"]?.string else { return nil }
            let title = e["title"]?.string ?? ""
            return .init(id: "reading:" + url, kind: .reading, title: title.isEmpty ? TabSearch.shown(url) : title, detail: TabSearch.shown(url), url: url)
        }
        return closed + reading
    }

    /// Bookmarks and history for what is typed, from the browser's own
    /// indexes. Asked a beat after typing stops; an answer for words since
    /// changed is dropped.
    fileprivate func find(_ query: String) {
        guard let s = place?.session, s.can(act: "find") else { return }
        let text = query.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { state.remote = []; return }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(120))
            guard self.state.query.trimmingCharacters(in: .whitespaces) == text, self.state.stack.isEmpty else { return }
            let a = await TabsModel.shared.ask(.act("find", ["text": .string(text)]), to: s)
            guard a.ok, let r = a.result, self.state.query.trimmingCharacters(in: .whitespaces) == text else { return }
            self.state.remote = Self.foundEntries(r)
        }
    }

    nonisolated static func foundEntries(_ r: JSONValue) -> [CommandBar.Entry] {
        func rows(_ key: String, _ kind: CommandBar.Kind) -> [CommandBar.Entry] {
            (r[key]?.array ?? []).enumerated().compactMap { i, e in
                guard let url = e["url"]?.string else { return nil }
                let title = e["title"]?.string ?? ""
                return .init(id: "\(kind.rawValue):\(e["id"]?.string ?? String(i)):\(url)", kind: kind,
                             title: title.isEmpty ? TabSearch.shown(url) : title, detail: TabSearch.shown(url), url: url)
            }
        }
        return rows("bookmarks", .bookmark) + rows("history", .history)
    }

    /// Where it opened: its top stays put while it grows and shrinks with
    /// the results.
    private var area: Place?

    /// Where the panel opens: the middle it centers on, the height its top
    /// edge sits at, and the screen area it keeps inside.
    struct Place: Equatable {
        var midX: CGFloat
        var top: CGFloat
        var visible: CGRect
    }

    /// Centered on the part of `window` on screen, its top a little below the
    /// window's, as it sat on the whole screen before (Nick, 2026-12-10: it
    /// opened in the middle of the screen, away from a browser window off to
    /// one side). With no window, or one wholly off this screen, the screen's
    /// visible area stands in for it. The top is low enough on the screen for
    /// the panel at its `tallest` to fit above the bottom, so a window low on
    /// the screen never pushes the results off it.
    nonisolated static func place(over window: CGRect?, screen visible: CGRect, tallest: CGFloat) -> Place {
        let shown = window.map { $0.intersection(visible) } ?? .null
        let region = shown.isNull || shown.width < 1 || shown.height < 1 ? visible : shown
        var top = region.maxY - region.height * 0.18
        top = max(top, visible.minY + tallest)
        top = min(top, visible.maxY)
        return Place(midX: region.midX, top: top, visible: visible)
    }

    /// The panel's frame for a place and size: centered on `midX`, moved
    /// sideways as far as needed to stay on the screen.
    nonisolated static func frame(width: CGFloat, height: CGFloat, at place: Place) -> CGRect {
        let v = place.visible
        let w = min(width, v.width)
        let x = min(max(place.midX - w / 2, v.minX), v.maxX - w)
        return CGRect(x: x, y: place.top - height, width: w, height: height)
    }

    /// Sizes the panel to what it shows: the field and the hint while nothing
    /// is typed, then up to `Metrics.visibleRows` results before they scroll.
    /// Its top edge stays where it was, so the field never moves under the
    /// pointer or the eye.
    private func fit(rows: Int) {
        guard let panel, let place = area else { return }
        let m = Metrics.current
        let height = Self.height(rows: rows, metrics: m, limit: place.visible.height * 0.8)
        let frame = Self.frame(width: m.width, height: height, at: place)
        if panel.frame != frame { panel.setFrame(frame, display: panel.isVisible) }
    }

    /// The panel's sizes at the chosen text size (`DS.scaled`), held in one
    /// place so the view draws exactly what `height` adds up.
    struct Metrics: Equatable {
        var width: CGFloat
        /// The search field and the space around it.
        var header: CGFloat
        /// The line under the field: the scopes on the first page, the page's name on the others.
        var bar: CGFloat
        /// One result: two lines of text beside the site's icon.
        var row: CGFloat
        /// The space above and below the list of results.
        var listInset: CGFloat
        /// The line with the hint, or the reason there are no results.
        var message: CGFloat
        /// The keys at the bottom.
        var footer: CGFloat
        /// Results shown before the list scrolls.
        var visibleRows = 8

        @MainActor static var current: Metrics {
            Metrics(width: DS.scaled(600),
                    header: DS.Size.sizeControlLg + DS.Space.space3 * 2,
                    bar: DS.scaled(30),
                    row: DS.scaled(44),
                    listInset: DS.Space.space2,
                    // As tall as one result, so the first match doesn't jump the panel.
                    message: DS.scaled(44) + DS.Space.space2 * 2,
                    footer: DS.scaled(32))
        }
    }

    /// The panel's height: the field, the scopes or page line, then the
    /// results (or a one-line message when there are none), then the keys.
    /// Never taller than `limit`.
    nonisolated static func height(rows: Int, metrics m: Metrics, limit: CGFloat) -> CGFloat {
        let body = rows > 0 ? CGFloat(min(rows, m.visibleRows)) * m.row + m.listInset * 2 : m.message
        // One point for the line between each part.
        return min(m.header + m.bar + 1 + body + 1 + m.footer, limit)
    }

    /// What the panel says while it shows no results.
    nonisolated static func message(query: String, tabs: Int, browsers: Int) -> (title: String, detail: String) {
        if !query.trimmingCharacters(in: .whitespaces).isEmpty {
            return ("Nothing matches", "Try fewer words, or part of an address.")
        }
        if browsers == 0 {
            return ("Type to find a betterlink page", "Set up Tabs on the Sidebar page to find tabs and act on them too.")
        }
        let what = tabs == 1 ? "your 1 open tab" : "your \(tabs) open tabs"
        let place = browsers == 1 ? "1 browser profile" : "\(browsers) browser profiles"
        return ("Type to find a tab, a page or an action", "Searches \(what) in \(place), saved links, bookmarks, history and settings.")
    }

    func close() {
        watchKeys(false)
        watch = nil
        keysWatch = nil
        panel?.orderOut(nil)
        state.stack = []
        state.forward = []
        // After whatever closed it (a click on a row) has finished with the view.
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.isShown else { return }
            self.panel?.contentView = nil
        }
    }

    // MARK: - What it holds, and doing it

    /// The browser profile whose own pages it lists: the place's, when that
    /// is a Chromium browser, else the first connected Chromium one, so
    /// "Extensions" finds Chrome's page even over Safari or Firefox.
    private func pagesSession(_ p: SidebarController.BarPlace?) -> BrowserSession? {
        func chromium(_ s: BrowserSession) -> Bool { Browser.known.first { $0.name == s.browser }?.family == .chromium }
        if let s = p?.session, chromium(s) { return s }
        return TabsModel.shared.sessions.first(where: chromium)
    }

    /// The entries that don't change while it is open: saved links, actions,
    /// betterlink's pages, the browser's pages and the ones it has had open.
    /// Tabs are read live; recently closed tabs and bookmarks come from the browser.
    private func fixedEntries(_ p: SidebarController.BarPlace?) -> [CommandBar.Entry] {
        var out: [CommandBar.Entry] = []
        if let profile = p?.profile {
            for l in profile.allLinks {
                out.append(.init(id: "saved:" + l.id.uuidString, kind: .saved, title: l.title, detail: TabSearch.shown(l.url), url: l.url))
            }
        }
        out += CommandBar.actions(p.map(context) ?? CommandBar.Context())
        out += BetterlinkPages.entries
        if pagesSession(p) != nil {
            let pages = CommandBar.browserPages(.chromium)
            out += pages
            out += CommandBar.visitedEntries(Self.rememberVisited(), listed: pages.map(\.detail))
        }
        return out
    }

    /// Remembers the browser's own pages open now (brave://rewards…) and
    /// hands back what is remembered (on this Mac only, never private windows).
    private static func rememberVisited() -> [String: CommandBar.Visited] {
        let d = MenuBarIcon.defaults()
        let saved = (d.data(forKey: "bar.visited")).flatMap { try? JSONDecoder().decode([String: CommandBar.Visited].self, from: $0) } ?? [:]
        let seen = TabsModel.shared.sessions.flatMap { s in
            s.store.orderedWindows.flatMap { w in w.tabs.map { (url: $0.url, title: $0.title, incognito: w.window.incognito) } }
        }
        let next = CommandBar.remember(saved, seen: seen, now: Date().timeIntervalSince1970 * 1000)
        if next != saved, let data = try? JSONEncoder().encode(next) { d.set(data, forKey: "bar.visited") }
        return next
    }

    private func context(_ p: SidebarController.BarPlace) -> CommandBar.Context {
        var c = CommandBar.Context()
        c.ops = p.session.ops
        c.acts = p.session.acts
        c.hasWindow = p.windowId != nil
        let chromium = Browser.known.first { $0.name == p.session.browser }?.family == .chromium
        if chromium { c.newTabPage = "chrome://newtab/" }
        if let tab = p.tab {
            c.hasTab = !tab.url.isEmpty
            c.muted = tab.muted
            c.audible = tab.audible
            c.pinned = tab.pinned
            c.grouped = tab.groupId != TabGroup.none
            if let profile = p.profile, let m = p.match {
                c.canSave = !profile.isNoProfile && !profile.favoritesFull && !m.links.claimed.contains(tab.id)
            }
            c.sendTo = sendTargets(p, tab).map { TabsModel.shared.label(of: $0) }
        }
        let sidebar = SidebarController.shared
        c.sidebarOn = sidebar.enabled && p.instance != nil
        c.sidebarShown = p.instance.map { !$0.hidden } ?? false
        let history = SidebarLibraryModel.shared.history
        c.undo = history.undo.last?.label
        c.redo = history.redo.last?.label
        c.recentBack = sidebar.canStepRecent(back: true, in: p.session)
        c.recentForward = sidebar.canStepRecent(back: false, in: p.session)
        c.tabSwitcher = sidebar.tabPreviews
        return c
    }

    private func sendTargets(_ p: SidebarController.BarPlace, _ tab: BrowserTab) -> [BrowserSession] {
        p.session.can(.open) ? TabsModel.shared.sendTargets(for: tab, from: p.session, incognito: p.match?.incognito ?? false) : []
    }

    /// How the actions reach the place's browser.
    private func driver(_ s: BrowserSession) -> CommandBarActions.Driver {
        CommandBarActions.Driver(send: { cmd in await TabsModel.shared.ask(cmd, to: s) },
                                 copy: { text in DispatchQueue.main.async { TabsModel.copy(text) } })
    }

    private func corePlace(_ p: SidebarController.BarPlace) -> CommandBarActions.Place {
        // The session as it is now, so counts (Close Other Tabs) are current.
        let s = TabsModel.shared.sessions.first { $0.socketPath == p.session.socketPath } ?? p.session
        return CommandBarActions.Place(session: s, windowId: p.windowId, tab: p.tab)
    }

    private func pick(_ r: CommandBar.Result) {
        let e = r.entry
        if e.kind == .action, e.opens { return open(e, learn: true) }
        state.learn(e)
        if e.kind == .action { return runAction(e) }
        close()
        run(e)
    }

    /// Opens the page of choices `e` stands for.
    private func open(_ e: CommandBar.Entry, learn: Bool, fromForward: Bool = false) {
        guard let p = place else { return NSSound.beep() }
        Task { @MainActor in
            do {
                let page = try await CommandBarActions.page(e.id, at: corePlace(p), driver(p.session))
                if learn { self.state.learn(e) }
                self.state.push(.init(source: e, page: page), fromForward: fromForward)
            } catch {
                self.state.say("Couldn't open it: \(error)")
            }
        }
    }

    /// Back one page (Escape, Delete in an empty field, ⌘[, the mouse's back
    /// button). False when on the first page.
    @discardableResult
    func goBack() -> Bool {
        guard let page = state.stack.popLast() else { return false }
        state.forward.append(page.source)
        state.query = ""
        refreshTop()
        return true
    }

    /// Forward to the page Back left (⌘], the mouse's forward button).
    func goForward() {
        guard let source = state.forward.popLast() else { return }
        open(source, learn: false, fromForward: true)
    }

    /// The page now on top shows what the choice just made changed.
    private func refreshTop() {
        guard let p = place, let top = state.stack.last else { return }
        Task { @MainActor in
            if let page = try? await CommandBarActions.page(top.source.id, at: corePlace(p), driver(p.session)),
               self.state.stack.last?.source == top.source {
                self.state.stack[self.state.stack.count - 1].page = page
            }
        }
    }

    /// An action, or a choice on a page.
    private func runAction(_ e: CommandBar.Entry) {
        let id = e.id
        if id == "cancel" { goBack(); return }
        // The app's own.
        switch id {
        case "do:bar.clearLearned":
            state.clearLearned()
            state.stack = []; state.forward = []; state.query = ""
            state.say("Learned ranking cleared")
            return
        case "bar.shortcut":
            close()
            BetterlinkWindow.open(.sidebar)
            return
        default: break
        }
        guard let p = place else { return NSSound.beep() }
        if id.hasPrefix("ext.options/") || id.hasPrefix("ext.details/") {
            Task { @MainActor in
                guard let url = await CommandBarActions.extensionPage(id, on: p.session, self.driver(p.session)) else { return self.state.say("No such page") }
                self.close()
                TabsModel.shared.open(url, in: p.session, windowId: p.windowId)
                NSRunningApplication(processIdentifier: pid_t(p.session.browserPid))?.activate()
            }
            return
        }
        let s = p.session
        switch id {
        case "tab.copyCleanLink":
            close()
            if let tab = p.tab { TabsModel.copyClean(tab.url) }
            return
        case "tab.copyLink":
            close()
            if let tab = p.tab { TabsModel.copy(tab.url) }
            return
        case "tab.favorite":
            close()
            if let tab = p.tab { SidebarController.shared.saveTab(tab, in: p) }
            return
        case "sidebar.show", "sidebar.hide":
            close()
            if let i = p.instance { SidebarController.shared.toggle(i) }
            return
        // What their shortcuts do, with the same note in the sidebar (no keys on it when none is set).
        case "sidebar.undo", "sidebar.redo":
            close()
            SidebarController.shared.undo(forward: id == "sidebar.redo", fromBar: true)
            return
        case "tab.recentBack", "tab.recentForward":
            close()
            SidebarController.shared.stepRecent(back: id == "tab.recentBack", fromBar: true)
            return
        case "tab.above", "tab.below":
            close()
            SidebarController.shared.stepInSidebar(by: id == "tab.above" ? -1 : 1, fromBar: true)
            return
        default:
            if id.hasPrefix("tab.send."), let n = Int(id.dropFirst("tab.send.".count)), let tab = p.tab {
                close()
                let targets = sendTargets(p, tab)
                if targets.indices.contains(n) { TabsModel.shared.send(tab, from: s, to: targets[n]) }
                return
            }
        }
        let where_ = corePlace(p)
        Task { @MainActor in
            let outcome = await CommandBarActions.run(id, at: where_, self.driver(s))
            switch outcome {
            case .close:
                self.close()
                NSRunningApplication(processIdentifier: pid_t(s.browserPid))?.activate()
            case .keep(let message):
                self.state.say(message)
            case .pop(let message):
                self.goBack()
                self.state.forward = []
                if let message { self.state.say(message) }
            case .reset(let message):
                self.state.stack = []; self.state.forward = []; self.state.query = ""
                if let message { self.state.say(message) }
            case .failed(let why):
                self.state.say(why)
                NSSound.beep()
            case .notHere:
                NSSound.beep()
            }
        }
    }

    /// Does what a found entry stands for, in the window the bar opened over.
    private func run(_ e: CommandBar.Entry) {
        let model = TabsModel.shared
        let p = place
        func bringBrowserForward(_ s: BrowserSession) {
            NSRunningApplication(processIdentifier: pid_t(s.browserPid))?.activate()
        }
        switch e.kind {
        case .tab:
            let parts = e.id.split(separator: "|", maxSplits: 1).map(String.init)
            guard parts.count == 2, let id = Int(parts[1]),
                  let s = model.sessions.first(where: { $0.socketPath == parts[0] }),
                  let tab = s.store.orderedWindows.lazy.flatMap(\.tabs).first(where: { $0.id == id }) else { return }
            model.activate(tab, in: s)
            bringBrowserForward(s)
        case .saved:
            guard let p, let profile = p.profile, let link = profile.allLinks.first(where: { "saved:" + $0.id.uuidString == e.id }) else { return }
            if let i = p.instance, let m = p.match { i.openOrSwitch(link, m) } else { model.open(link, in: p.session, windowId: p.windowId) }
            bringBrowserForward(p.session)
        case .open, .bookmark, .reading, .history:
            guard let p else { return NSSound.beep() }
            model.open(e.kind == .open ? e.detail : e.url, in: p.session, windowId: p.windowId)
            bringBrowserForward(p.session)
        case .search:
            // The browser's own search engine where its extension can ask for
            // it (Traveler's search); else as the sidebar's New Tab field does.
            guard let p else { return NSSound.beep() }
            if p.session.can(act: "search") {
                var args: [String: JSONValue] = ["text": .string(e.detail)]
                if let w = p.windowId { args["windowId"] = .number(Double(w)) }
                model.send(.act("search", args), to: p.session)
            } else {
                model.open(e.detail, in: p.session, windowId: p.windowId)
            }
            bringBrowserForward(p.session)
        case .closed:
            guard let p else { return }
            model.send(.act("restoreClosed", ["sessionId": .string(String(e.id.dropFirst("closed:".count)))]), to: p.session)
            bringBrowserForward(p.session)
        case .browserPage:
            // In the place's browser when it is a Chromium one, else in the
            // Chromium browser whose pages are listed.
            guard let s = pagesSession(p) else { return }
            let url = CommandBar.isInternalPage(e.detail) ? CommandBar.chromeSpelling(e.detail) : e.detail
            model.open(url, in: s, windowId: s.socketPath == p?.session.socketPath ? p?.windowId : nil)
            bringBrowserForward(s)
        case .setting:
            if let page = BetterlinkPages.page(e.id) { BetterlinkWindow.open(page) }
        case .action:
            break
        }
    }

    private func makePanel() -> Panel {
        let p = Panel(contentRect: NSRect(x: 0, y: 0, width: 600, height: 420),
                      styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        p.level = .floating
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.hidesOnDeactivate = false
        p.isReleasedWhenClosed = false
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        p.onResign = { [weak self] in self?.close() }
        return p
    }

    /// The keys before the text field's editor takes them: the arrows (and
    /// ⌃N ⌃P), Return, Escape (back a page, then close), Tab (the next
    /// scope), Delete in an empty field (back), ⌘[ ⌘] and the mouse's side
    /// buttons (back and forward through pages), ⌘⌫ (close the tab chosen).
    private func watchKeys(_ on: Bool) {
        if let keys { NSEvent.removeMonitor(keys); self.keys = nil }
        guard on else { return }
        keys = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .otherMouseUp]) { [weak self] e in
            guard let self, let panel = self.panel, e.window === panel else { return e }
            if e.type == .otherMouseUp {
                if e.buttonNumber == 3 { self.goBack(); return nil }
                if e.buttonNumber == 4 { self.goForward(); return nil }
                return e
            }
            let mods = e.modifierFlags.intersection([.command, .control, .option, .shift])
            switch (e.keyCode, mods) {
            case (125, []), (45, [.control]): self.state.move(1); return nil // ↓, ⌃N
            case (126, []), (35, [.control]): self.state.move(-1); return nil // ↑, ⌃P
            case (53, _): if !self.goBack() { self.close() }; return nil // ⎋
            case (36, _), (76, _): // ↩, enter
                if let item = self.state.current { self.pick(item) }
                return nil
            case (48, []), (48, [.shift]): // ⇥, ⇧⇥
                if self.state.stack.isEmpty { self.state.scope = self.state.scope.next(mods.contains(.shift) ? -1 : 1) }
                return nil
            case (33, [.command]): self.goBack(); return nil // ⌘[
            case (30, [.command]): self.goForward(); return nil // ⌘]
            case (51, [.command]): // ⌘⌫ closes the tab chosen
                if let r = self.state.current, r.entry.kind == .tab { self.closeTab(r.entry) }
                return nil
            case (51, []) where self.state.query.isEmpty && !self.state.stack.isEmpty:
                self.goBack(); return nil
            default: return e
            }
        }
    }

    private func closeTab(_ e: CommandBar.Entry) {
        let parts = e.id.split(separator: "|", maxSplits: 1).map(String.init)
        let model = TabsModel.shared
        guard parts.count == 2, let id = Int(parts[1]), let s = model.sessions.first(where: { $0.socketPath == parts[0] }),
              let tab = s.store.orderedWindows.lazy.flatMap(\.tabs).first(where: { $0.id == id }) else { return }
        model.close([tab], in: s)
        state.say("Tab closed")
    }

    /// A borderless panel that can take the keyboard, and says when it lost it.
    final class Panel: NSPanel {
        var onResign: (() -> Void)?
        override var canBecomeKey: Bool { true }
        override func resignKey() {
            super.resignKey()
            onResign?()
        }
    }
}

/// What is typed, which page and scope it shows, and which result is chosen.
@MainActor
final class CommandBarState: ObservableObject {
    @Published var query = "" {
        didSet {
            guard query != oldValue else { return }
            selected = 0
            if stack.isEmpty { CommandBarPanel.shared.find(query) }
        }
    }
    @Published var selected = 0
    @Published var scope: CommandBar.Scope = .all { didSet { if scope != oldValue { selected = 0 } } }
    /// A page of choices on top of the first page.
    struct Shown: Equatable {
        var source: CommandBar.Entry
        var page: CommandBarActions.Page
    }
    @Published var stack: [Shown] = [] { didSet { selected = 0 } }
    /// The pages Back left, for Forward; any new page clears them.
    var forward: [CommandBar.Entry] = []
    /// Everything but the tabs, read as it opened.
    var fixed: [CommandBar.Entry] = []
    /// Recently closed tabs and the reading list, as the browser told.
    @Published var recent: [CommandBar.Entry] = []
    /// Bookmarks and history for what is typed.
    @Published var remote: [CommandBar.Entry] = []
    /// A word on what just happened ("Zoom 110%"), in the bottom line.
    @Published var note: String?
    /// The sidebar's shortcuts that work, shown in the rows that do the same.
    @Published var keys = CommandBar.Keys.none
    /// Each Favorite's position in the window's Sidebar Profile, for its shortcut.
    @Published var favorites: [String: Int] = [:]
    /// The browser whose own pages are listed, for the rows' label.
    var pagesBrowser: String?
    /// The place's browser runs `find` and `search`, so bookmarks, history and the web are in reach.
    var canSearch = false
    /// Learned ranking (`CommandBarLearning`), on this Mac only.
    private(set) var learned = CommandBarLearning.Store()
    /// The results as last drawn, for the keys.
    private(set) var results: [CommandBar.Result] = []
    /// Called with the number of results when it changes, to size the panel.
    var resized: ((Int) -> Void)?
    private static let learnedKey = "bar.learned"

    func open(place: SidebarController.BarPlace?, fixed: [CommandBar.Entry], pages: BrowserSession?) {
        query = ""
        selected = 0
        scope = .all
        stack = []
        forward = []
        recent = []
        remote = []
        note = nil
        self.fixed = fixed
        pagesBrowser = pages.map { CommandBar.shortName($0.browser) }
        canSearch = place != nil
        learned = CommandBarLearning.clean(MenuBarIcon.defaults().data(forKey: Self.learnedKey))
    }

    /// The same, read again as a browser connects, keeping what is typed and shown.
    func reread(place: SidebarController.BarPlace?, fixed: [CommandBar.Entry], pages: BrowserSession?) {
        self.fixed = fixed
        pagesBrowser = pages.map { CommandBar.shortName($0.browser) }
        canSearch = place != nil
        // A redraw: the view ranks from `fixed`, which isn't published.
        objectWillChange.send()
    }

    func push(_ s: Shown, fromForward: Bool) {
        if !fromForward { forward = [] }
        query = ""
        note = nil
        stack.append(s)
    }

    func say(_ text: String) { note = text }

    /// Remembers a pick for the words typed.
    func learn(_ e: CommandBar.Entry) {
        guard stack.isEmpty else { return }
        learned = CommandBarLearning.record(learned, query: query, key: e.learnKey)
        if let data = try? JSONEncoder().encode(learned) { MenuBarIcon.defaults().set(data, forKey: Self.learnedKey) }
    }

    func clearLearned() {
        learned = CommandBarLearning.Store()
        MenuBarIcon.defaults().removeObject(forKey: Self.learnedKey)
    }

    func show(_ new: [CommandBar.Result]) {
        let count = results.count
        results = new
        if selected >= new.count { selected = max(0, new.count - 1) }
        if new.count != count { resized?(new.count) }
    }

    var current: CommandBar.Result? { results.indices.contains(selected) ? results[selected] : nil }

    func move(_ by: Int) {
        guard !results.isEmpty else { return }
        selected = min(max(selected + by, 0), results.count - 1)
    }
}

private struct CommandBarView: View {
    @ObservedObject var state: CommandBarState
    @ObservedObject private var tabs = TabsModel.shared
    let pick: (CommandBar.Result) -> Void

    /// One entry for each open tab: "socket|tab id", so a pick finds it again.
    static func tabEntries(_ items: [TabSearch.Item]) -> [CommandBar.Entry] {
        items.map { item in
            let t = item.tab
            return CommandBar.Entry(id: item.socketPath + "|" + String(t.id), kind: .tab,
                                    title: t.title.isEmpty ? TabSearch.shown(t.url) : t.title, detail: TabSearch.shown(t.url), url: t.url, incognito: item.incognito)
        }
    }

    /// The rows for what is typed, on the page shown.
    private func ranked(_ all: [TabSearch.Item]) -> [CommandBar.Result] {
        if let top = state.stack.last {
            let q = state.query.trimmingCharacters(in: .whitespaces)
            if q.isEmpty { return top.page.entries.map { CommandBar.Result(entry: $0, positions: []) } }
            return CommandBar.rank(q, top.page.entries, canSearch: false, limit: 60)
        }
        var entries = Self.tabEntries(all) + state.fixed + state.recent + state.remote
        if let browser = state.pagesBrowser, let s = CommandBar.settingsSearch(state.query, browser: browser),
           state.scope == .all || state.scope == .settings {
            // Last among the pages: the browser's own settings search.
            entries.append(s)
        }
        if state.query.trimmingCharacters(in: .whitespaces).isEmpty, state.scope == .all {
            return emptyRows(all)
        }
        return CommandBar.rank(state.query, entries, canSearch: state.canSearch, limit: 60, scope: state.scope, learned: state.learned)
    }

    /// With nothing typed: the tabs you were on lately, then Traveler's suggested actions.
    private func emptyRows(_ all: [TabSearch.Item]) -> [CommandBar.Result] {
        let recentTabs = Self.tabEntries(all.filter { !$0.tab.active }.prefix(6).map { $0 })
        let actions = state.fixed.filter { $0.kind == .action }
        let suggested = CommandBar.suggested.compactMap { id in actions.first { $0.id == id } }
        let rest = actions.filter { a in !CommandBar.suggested.contains(a.id) }
        return (recentTabs + suggested + rest).map { CommandBar.Result(entry: $0, positions: []) }
    }

    var body: some View {
        let m = CommandBarPanel.Metrics.current
        let all = TabSearch.items(tabs.sessions)
        let byId = Dictionary(all.map { ($0.socketPath + "|" + String($0.tab.id), $0) }, uniquingKeysWith: { a, _ in a })
        let results = ranked(all)
        let labels = Dictionary(tabs.sessions.map { ($0.socketPath, tabs.label(of: $0)) }, uniquingKeysWith: { a, _ in a })
        VStack(spacing: 0) {
            DSSearchField(label: "Command Bar", text: $state.query, prompt: state.stack.last.map { "Search \($0.page.title)" } ?? "Find a tab, page or action, or type an address")
                .padding([.horizontal, .top], DS.Space.space3)
                .frame(height: m.header)
            subline.frame(height: m.bar)
            rule
            if results.isEmpty {
                let says = CommandBarPanel.message(query: state.query, tabs: all.count, browsers: tabs.sessions.count)
                VStack(spacing: 2) {
                    Text(says.title).font(DS.TextStyle.bodyStrong).foregroundStyle(DS.Palette.textSecondary)
                    Text(says.detail).font(DS.TextStyle.caption).foregroundStyle(DS.Palette.textTertiary)
                }
                .multilineTextAlignment(.center)
                .lineLimit(1)
                .padding(.horizontal, DS.Space.space4)
                .frame(maxWidth: .infinity)
                .frame(height: m.message)
                .accessibilityElement(children: .combine)
            } else {
                ScrollViewReader { scroller in
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(Array(results.enumerated()), id: \.offset) { i, r in
                                let tab = byId[r.entry.id]
                                CommandBarRow(result: r, tab: tab?.tab, icon: icon(for: r.entry),
                                              label: tab.map { labels[$0.socketPath] ?? "" } ?? label(for: r.entry),
                                              shortcut: state.stack.isEmpty ? CommandBar.shortcut(for: r.entry, state.keys, favorites: state.favorites) : nil,
                                              chosen: i == state.selected, height: m.row) { pick(r) }
                                    .id(i)
                            }
                        }
                        .padding(.horizontal, DS.Space.space2)
                        .padding(.vertical, m.listInset)
                    }
                    .scrollIndicators(.never)
                    .onChange(of: state.selected) { _, i in scroller.scrollTo(i) }
                }
                .frame(maxHeight: .infinity)
            }
            rule
            keys.frame(height: m.footer)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(RoundedRectangle(cornerRadius: DS.Radius.radiusLg, style: .continuous).fill(DS.Palette.panel))
        .overlay(RoundedRectangle(cornerRadius: DS.Radius.radiusLg, style: .continuous).strokeBorder(DS.Palette.borderSubtle))
        .clipShape(RoundedRectangle(cornerRadius: DS.Radius.radiusLg, style: .continuous))
        .onAppear { state.show(results) }
        .onChange(of: results.map(\.entry.id)) { _, _ in state.show(results) }
    }

    /// Under the field: the scopes Tab cycles on the first page; on a page
    /// of choices, the way back and the page's name.
    @ViewBuilder private var subline: some View {
        HStack(spacing: DS.Space.space1) {
            if let top = state.stack.last {
                Button { CommandBarPanel.shared.goBack() } label: {
                    HStack(spacing: DS.Space.space1) {
                        Image(systemName: "chevron.left").font(DS.TextStyle.caption)
                        Text(state.stack.count > 1 ? state.stack[state.stack.count - 2].page.title : "All")
                            .font(DS.TextStyle.caption)
                    }
                    .foregroundStyle(DS.Palette.textSecondary)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .focusable(false)
                .accessibilityLabel("Back")
                Text("/").font(DS.TextStyle.caption).foregroundStyle(DS.Palette.textTertiary).accessibilityHidden(true)
                Text(top.page.title).font(DS.TextStyle.caption.weight(.semibold)).foregroundStyle(DS.Palette.text).lineLimit(1)
            } else {
                ForEach(CommandBar.Scope.allCases, id: \.self) { s in
                    Button { state.scope = s } label: {
                        Text(s.title)
                            .font(state.scope == s ? DS.TextStyle.caption.weight(.semibold) : DS.TextStyle.caption)
                            .foregroundStyle(state.scope == s ? DS.Palette.text : DS.Palette.textSecondary)
                            .padding(.horizontal, DS.Space.space2)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(state.scope == s ? DS.Palette.selected : .clear))
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .focusable(false)
                    .accessibilityAddTraits(state.scope == s ? [.isButton, .isSelected] : .isButton)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, DS.Space.space3)
    }

    /// What a row says it is: a browser page says its browser's name.
    private func label(for e: CommandBar.Entry) -> String {
        if state.stack.isEmpty == false { return "" }
        if e.kind == .browserPage { return state.pagesBrowser ?? e.kind.label }
        return e.kind.label
    }

    /// A saved link's own icon, a symbol for the rest. Tabs draw their site's.
    private func icon(for e: CommandBar.Entry) -> CommandBarRow.Icon {
        switch e.kind {
        case .tab, .closed, .bookmark, .reading, .history: return .site([])
        case .saved:
            let link = SidebarLibraryModel.shared.library.profiles.lazy.flatMap(\.allLinks)
                .first { "saved:" + $0.id.uuidString == e.id }
            return .site([link?.icon])
        case .action: return .symbol(BarSymbols.action(e.id))
        case .setting: return .symbol(BetterlinkPages.page(e.id)?.symbol ?? "gearshape")
        case .browserPage: return .symbol("globe")
        case .open: return .symbol("arrow.up.right.square")
        case .search: return .symbol("magnifyingglass")
        }
    }

    private var rule: some View { Rectangle().fill(DS.Palette.borderSubtle).frame(height: 1) }

    /// The keys that work here, at the bottom like a menu's shortcuts, and
    /// on the right a word on what just happened.
    private var keys: some View {
        HStack(spacing: DS.Space.space4) {
            BarKeyHint(keys: ["↑", "↓"], says: "Move")
            BarKeyHint(keys: ["↩"], says: state.current?.entry.opens == true ? "Open" : "Go")
            if state.stack.isEmpty {
                BarKeyHint(keys: ["⇥"], says: "Scope")
                BarKeyHint(keys: ["esc"], says: "Close")
            } else {
                BarKeyHint(keys: ["esc"], says: "Back")
            }
            Spacer(minLength: 0)
            if let note = state.note {
                Text(note)
                    .font(DS.TextStyle.caption)
                    .foregroundStyle(DS.Palette.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .accessibilityAddTraits(.updatesFrequently)
            }
        }
        .padding(.horizontal, DS.Space.space4)
        .frame(maxWidth: .infinity)
        .background(DS.Palette.canvas)
    }
}

/// The symbol each action shows.
enum BarSymbols {
    static func action(_ id: String) -> String {
        if id.hasPrefix("tab.send.") { return "arrow.right.square" }
        if id.hasPrefix("ext:") || id.hasPrefix("ext.") { return "puzzlepiece.extension" }
        if id.hasPrefix("privacy") { return "hand.raised" }
        if id.hasPrefix("site") || id.hasPrefix("do:site") { return "lock.shield" }
        if id.hasPrefix("data.") || id.hasPrefix("do:data") { return "trash" }
        if id.hasPrefix("group.") { return "square.stack" }
        if id.hasPrefix("dl.") { return "arrow.down.circle" }
        if id.hasPrefix("win.") { return "macwindow" }
        if id.hasPrefix("do:") { return "checkmark" }
        switch id {
        case "tab.new": return "plus"
        case "tab.reopen": return "arrow.uturn.backward"
        case "tab.copyCleanLink": return "link.badge.plus"
        case "tab.copyLink", "tab.copyMarkdown": return "link"
        case "tab.favorite": return "star"
        case "tab.pin", "tab.unpin": return "pin"
        case "tab.reload", "tab.hardReload": return "arrow.clockwise"
        case "tab.back": return "chevron.backward"
        case "tab.forward": return "chevron.forward"
        case "tab.duplicate": return "plus.square.on.square"
        case "tab.mute": return "speaker.slash"
        case "tab.unmute": return "speaker.wave.2"
        case "tab.bookmark": return "bookmark"
        case "tab.readLater": return "eyeglasses"
        case "tab.newWindow": return "macwindow.badge.plus"
        case "tab.zoomIn": return "plus.magnifyingglass"
        case "tab.zoomOut": return "minus.magnifyingglass"
        case "tab.zoomReset": return "1.magnifyingglass"
        case "tab.close", "tabs.closeOthers", "tabs.closeRight", "tabs.closeDuplicates", "cancel": return "xmark"
        case "tabs.discard": return "moon.zzz"
        case "sidebar.show", "sidebar.hide": return "sidebar.left"
        case "sidebar.undo": return "arrow.uturn.backward.circle"
        case "sidebar.redo": return "arrow.uturn.forward.circle"
        case "tab.recentBack": return "arrow.left.circle"
        case "tab.recentForward": return "arrow.right.circle"
        case "tab.above": return "arrow.up"
        case "tab.below": return "arrow.down"
        case "bar.clearLearned": return "arrow.counterclockwise"
        case "bar.shortcut": return "keyboard"
        default: return "bolt"
        }
    }
}

/// betterlink's own pages, as the Command Bar and `betterlink bar search`
/// find them: each page's title, and words for what is on it.
enum BetterlinkPages {
    static let words: [RootView.Page: String] = [
        .rules: "link rules routing domains modifier keys hold ask where fallback",
        .profiles: "browser profiles chrome brave dia firefox safari",
        .defaultApps: "default apps file types md mailto handlers open with",
        .sidebar: "sidebar tabs favorites folders shortcuts keys theme import arc bookmarks tabs extension attach",
        .sync: "sync macs settings folder dropbox icloud google drive backup",
        .general: "general appearance dark light text size privacy updates pro license menu bar login toast",
        .permissions: "permissions accessibility automation allow",
        .config: "config.ts typescript script",
        .agents: "agents cli command skill claude codex terminal",
        .log: "log recent links history",
        .changelog: "changelog what's new release notes",
        .about: "about version help",
    ]

    static var entries: [CommandBar.Entry] {
        // The Log page shows only while it is turned on, on General.
        RootView.Page.allCases.filter { $0 != .log }.map {
            CommandBar.Entry(id: "setting:" + $0.rawValue, kind: .setting, title: $0.title,
                             detail: "betterlink", keywords: "settings " + (words[$0] ?? ""))
        }
    }

    static func page(_ id: String) -> RootView.Page? {
        id.hasPrefix("setting:") ? RootView.Page(rawValue: String(id.dropFirst("setting:".count))) : nil
    }
}

/// A key or two in the app's key caps (`KeyHint`), and what it does.
private struct BarKeyHint: View {
    let keys: [String]
    let says: String
    var body: some View {
        HStack(spacing: DS.Space.space1) {
            ForEach(keys, id: \.self) { KeyHint($0) }
            Text(says).font(DS.TextStyle.caption).foregroundStyle(DS.Palette.textTertiary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(keys.joined(separator: " ")): \(says)")
    }
}

/// One result: its icon, title (matched letters stronger) and detail, and on
/// the trailing side the browser profile a tab is in or what kind it is. The
/// row the keys are on has the selected fill and a Return mark.
private struct CommandBarRow: View {
    enum Icon { case site([String?]), symbol(String) }
    let result: CommandBar.Result
    let tab: BrowserTab?
    let icon: Icon
    let label: String
    /// The keys that do the same, drawn as a menu draws an item's shortcut.
    let shortcut: Shortcut?
    let chosen: Bool
    let height: CGFloat
    let pick: () -> Void
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var title: AttributedString {
        var a = AttributedString()
        let marked = Set(result.positions)
        for (i, ch) in result.entry.title.enumerated() {
            var piece = AttributedString(String(ch))
            if marked.contains(i) { piece.inlinePresentationIntent = .stronglyEmphasized }
            a += piece
        }
        return a
    }

    var body: some View {
        let e = result.entry
        Button(action: pick) {
            HStack(spacing: DS.Space.space3) {
                switch icon {
                case .site(let icons):
                    SavedIcon(icons: tab.map { [$0.favIconUrl] } ?? icons, title: e.detail.isEmpty ? e.title : e.detail)
                case .symbol(let name):
                    Image(systemName: name)
                        .font(DS.TextStyle.body)
                        .foregroundStyle(DS.Palette.textSecondary)
                        .frame(width: DS.scaled(16), height: DS.scaled(16))
                        .accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(DS.TextStyle.body)
                        .foregroundStyle(DS.Palette.text)
                        .lineLimit(1)
                    if !e.detail.isEmpty {
                        Text(e.detail)
                            .font(DS.TextStyle.caption)
                            .foregroundStyle(DS.Palette.textTertiary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
                .layoutPriority(1)
                Spacer(minLength: DS.Space.space2)
                if let tab, tab.audible || tab.muted {
                    Image(systemName: tab.muted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                        .font(DS.TextStyle.caption)
                        .foregroundStyle(DS.Palette.textTertiary)
                        .accessibilityLabel(tab.muted ? "Muted" : "Playing sound")
                }
                if let shortcut {
                    HStack(spacing: 2) {
                        ForEach(Array(shortcut.caps.enumerated()), id: \.offset) { KeyHint($0.element) }
                    }
                    .fixedSize()
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Shortcut \(shortcut.display)")
                }
                if !label.isEmpty {
                    Text(label)
                        .font(DS.TextStyle.caption)
                        .foregroundStyle(DS.Palette.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .padding(.horizontal, DS.Space.space2)
                        .padding(.vertical, 2)
                        // On the highlighted row a tint would sink into its fill (accentTint
                        // and selected are a shade apart in light): raised stands off it.
                        .background(Capsule().fill(chosen ? DS.Palette.raised : DS.Palette.hover))
                        // Ahead of the title for room: a long title squeezed
                        // the badge to a sliver ("S" for Saved, MAC-MINI-16).
                        // Badges are a kind or a browser profile's short name.
                        .layoutPriority(2)
                }
                Image(systemName: "return")
                    .font(DS.TextStyle.caption)
                    .foregroundStyle(DS.Palette.textTertiary)
                    .frame(width: DS.scaled(16))
                    .opacity(chosen ? 1 : 0)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, DS.Space.space3)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: height)
            .background(RoundedRectangle(cornerRadius: DS.Radius.radiusSm, style: .continuous)
                .fill(chosen ? DS.Palette.selected : hovering ? DS.Palette.hover : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .onHover { hovering = $0 }
        .animation(Motion.hover(reduceMotion), value: hovering)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(chosen ? [.isButton, .isSelected] : .isButton)
    }
}
