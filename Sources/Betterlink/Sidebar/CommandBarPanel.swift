import AppKit
import BetterlinkCore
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

    var isShown: Bool { panel?.isVisible == true }

    /// `window`: the attached browser window it opens over (Cocoa
    /// coordinates), or nil to open in the middle of the screen with the
    /// pointer, when no attached browser window is in front.
    func toggle(over window: CGRect?) { isShown ? close() : show(over: window) }

    func show(over window: CGRect?) {
        TabsModel.shared.start()
        place = SidebarController.shared.barPlace()
        state.query = ""
        state.selected = 0
        state.fixed = fixedEntries(place)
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
            Metrics(width: DS.scaled(560),
                    header: DS.Size.sizeControlLg + DS.Space.space3 * 2,
                    row: DS.scaled(44),
                    listInset: DS.Space.space2,
                    // As tall as one result, so the first match doesn't jump the panel.
                    message: DS.scaled(44) + DS.Space.space2 * 2,
                    footer: DS.scaled(32))
        }
    }

    /// The panel's height: the field, then the results (or a one-line message
    /// when there are none), then the keys. Never taller than `limit`.
    nonisolated static func height(rows: Int, metrics m: Metrics, limit: CGFloat) -> CGFloat {
        let body = rows > 0 ? CGFloat(min(rows, m.visibleRows)) * m.row + m.listInset * 2 : m.message
        // One point for the line between each part.
        return min(m.header + 1 + body + 1 + m.footer, limit)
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
        return ("Type to find a tab, a page or an action", "Searches \(what) in \(place), saved links and settings.")
    }

    func close() {
        watchKeys(false)
        panel?.orderOut(nil)
        // After whatever closed it (a click on a row) has finished with the view.
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.isShown else { return }
            self.panel?.contentView = nil
        }
    }

    // MARK: - What it holds, and doing it

    /// The entries that don't change while it is open: saved links, actions,
    /// the browser's pages and betterlink's pages. Tabs are read live.
    private func fixedEntries(_ p: SidebarController.BarPlace?) -> [CommandBar.Entry] {
        var out: [CommandBar.Entry] = []
        if let profile = p?.profile {
            for l in profile.allLinks {
                out.append(.init(id: "saved:" + l.id.uuidString, kind: .saved, title: l.title, detail: TabSearch.shown(l.url)))
            }
        }
        if let p { out += CommandBar.actions(context(p)) }
        out += BetterlinkPages.entries
        if let p, let family = Browser.known.first(where: { $0.name == p.session.browser })?.family {
            out += CommandBar.browserPages(family)
        }
        return out
    }

    private func context(_ p: SidebarController.BarPlace) -> CommandBar.Context {
        var c = CommandBar.Context()
        c.ops = p.session.ops
        let chromium = Browser.known.first { $0.name == p.session.browser }?.family == .chromium
        if chromium { c.newTabPage = "chrome://newtab/" }
        if let tab = p.tab {
            c.hasTab = !tab.url.isEmpty
            c.muted = tab.muted
            c.audible = tab.audible
            if let profile = p.profile, let m = p.match {
                c.canSave = !profile.isNoProfile && !profile.favoritesFull && !m.links.claimed.contains(tab.id)
            }
            c.sendTo = sendTargets(p, tab).map { TabsModel.shared.label(of: $0) }
        }
        let sidebar = SidebarController.shared
        c.sidebarOn = sidebar.enabled && p.instance != nil
        c.sidebarShown = p.instance.map { !$0.hidden } ?? false
        return c
    }

    private func sendTargets(_ p: SidebarController.BarPlace, _ tab: BrowserTab) -> [BrowserSession] {
        p.session.can(.open) ? TabsModel.shared.sendTargets(for: tab, from: p.session, incognito: p.match?.incognito ?? false) : []
    }

    private func pick(_ r: CommandBar.Result) {
        close()
        run(r.entry)
    }

    /// Does what an entry stands for, in the window the bar opened over.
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
        case .open, .search:
            // As the sidebar's New Tab field: an address opens, words are searched for.
            guard let p else { return NSSound.beep() }
            model.open(e.detail, in: p.session, windowId: p.windowId)
            bringBrowserForward(p.session)
        case .browserPage:
            guard let p else { return }
            model.open(e.detail, in: p.session, windowId: p.windowId)
            bringBrowserForward(p.session)
        case .setting:
            if let page = BetterlinkPages.page(e.id) { BetterlinkWindow.open(page) }
        case .action:
            guard let p else { return }
            runAction(e.id, p)
        }
    }

    private func runAction(_ id: String, _ p: SidebarController.BarPlace) {
        let model = TabsModel.shared
        let s = p.session
        if id == "tab.new" { model.open("chrome://newtab/", in: s, windowId: p.windowId); return }
        if id == "sidebar.show" || id == "sidebar.hide" { if let i = p.instance { SidebarController.shared.toggle(i) }; return }
        guard let tab = p.tab else { return }
        switch id {
        case "tab.copyCleanLink": TabsModel.copyClean(tab.url)
        case "tab.copyLink": TabsModel.copy(tab.url)
        case "tab.favorite": SidebarController.shared.saveTab(tab, in: p)
        case "tab.reload": model.reload(tab, in: s)
        case "tab.duplicate": model.duplicate(tab, in: s)
        case "tab.mute": model.setMuted(true, tab, in: s)
        case "tab.unmute": model.setMuted(false, tab, in: s)
        case "tab.newWindow": model.moveToNewWindow(tab, in: s)
        case "tab.close": model.close([tab], in: s)
        default:
            if id.hasPrefix("tab.send."), let n = Int(id.dropFirst("tab.send.".count)) {
                let targets = sendTargets(p, tab)
                if targets.indices.contains(n) { model.send(tab, from: s, to: targets[n]) }
            }
        }
    }

    private func makePanel() -> Panel {
        let p = Panel(contentRect: NSRect(x: 0, y: 0, width: 560, height: 420),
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

    /// The arrows, Return and Escape, before the text field's editor takes them.
    private func watchKeys(_ on: Bool) {
        if let keys { NSEvent.removeMonitor(keys); self.keys = nil }
        guard on else { return }
        keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            guard let self, let panel = self.panel, e.window === panel else { return e }
            switch e.keyCode {
            case 125: self.state.move(1); return nil // ↓
            case 126: self.state.move(-1); return nil // ↑
            case 53: self.close(); return nil // ⎋
            case 36, 76: // ↩, enter
                if let item = self.state.current { self.pick(item) }
                return nil
            default: return e
            }
        }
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

/// What is typed and which result is chosen.
@MainActor
final class CommandBarState: ObservableObject {
    @Published var query = "" { didSet { if query != oldValue { selected = 0 } } }
    @Published var selected = 0
    /// Everything but the tabs, read as it opened.
    var fixed: [CommandBar.Entry] = []
    /// The results as last drawn, for the keys.
    private(set) var results: [CommandBar.Result] = []
    /// Called with the number of results when it changes, to size the panel.
    var resized: ((Int) -> Void)?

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
                                    title: t.title.isEmpty ? TabSearch.shown(t.url) : t.title, detail: TabSearch.shown(t.url))
        }
    }

    var body: some View {
        let m = CommandBarPanel.Metrics.current
        let all = TabSearch.items(tabs.sessions)
        let byId = Dictionary(all.map { ($0.socketPath + "|" + String($0.tab.id), $0) }, uniquingKeysWith: { a, _ in a })
        let entries = Self.tabEntries(all) + state.fixed
        let results = CommandBar.rank(state.query, entries, canSearch: !tabs.sessions.isEmpty, limit: 40)
        let labels = Dictionary(tabs.sessions.map { ($0.socketPath, tabs.label(of: $0)) }, uniquingKeysWith: { a, _ in a })
        VStack(spacing: 0) {
            DSSearchField(label: "Command Bar", text: $state.query, prompt: "Find a tab, page or action, or type an address")
                .padding(DS.Space.space3)
                .frame(height: m.header)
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
                                              label: tab.map { labels[$0.socketPath] ?? "" } ?? r.entry.kind.label,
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

    /// A saved link's own icon, a symbol for the rest. Tabs draw their site's.
    private func icon(for e: CommandBar.Entry) -> CommandBarRow.Icon {
        switch e.kind {
        case .tab: return .site([])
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

    /// The keys that work here, at the bottom like a menu's shortcuts.
    private var keys: some View {
        HStack(spacing: DS.Space.space4) {
            BarKeyHint(keys: ["↑", "↓"], says: "Move")
            BarKeyHint(keys: ["↩"], says: "Go")
            BarKeyHint(keys: ["esc"], says: "Close")
            Spacer(minLength: 0)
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
        switch id {
        case "tab.new": return "plus"
        case "tab.copyCleanLink": return "link.badge.plus"
        case "tab.copyLink": return "link"
        case "tab.favorite": return "star"
        case "tab.reload": return "arrow.clockwise"
        case "tab.duplicate": return "plus.square.on.square"
        case "tab.mute": return "speaker.slash"
        case "tab.unmute": return "speaker.wave.2"
        case "tab.newWindow": return "macwindow.badge.plus"
        case "tab.close": return "xmark"
        case "sidebar.show", "sidebar.hide": return "sidebar.left"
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
        .sync: "sync macs settings folder dropbox icloud drive",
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
