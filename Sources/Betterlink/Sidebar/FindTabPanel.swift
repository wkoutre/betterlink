import AppKit
import SwiftUI
import TabSyncCore

/// Find Tab: a small panel over the browser window that finds any open tab
/// in every attached browser and profile as you type, and switches to it.
/// Opened with its shortcut (⌃⌥F unless changed) while an attached browser is
/// in front, or from the sidebar's menu. Like the sidebar it never takes the
/// browser out of the front until a tab is picked.
@MainActor
final class FindTabPanel {
    static let shared = FindTabPanel()

    private var panel: Panel?
    private let state = FindTabState()
    private var keys: Any?

    var isShown: Bool { panel?.isVisible == true }

    /// `window`: the attached browser window it opens over (Cocoa
    /// coordinates), or nil to open in the middle of the screen with the
    /// pointer, when no attached browser window is in front.
    func toggle(over window: CGRect?) { isShown ? close() : show(over: window) }

    func show(over window: CGRect?) {
        TabsModel.shared.start()
        state.query = ""
        state.selected = 0
        let panel = self.panel ?? makePanel()
        self.panel = panel
        // Made each time it opens and dropped when it closes, so tab changes
        // redraw nothing while it is closed.
        panel.contentView = NSHostingView(rootView: FindTabView(state: state) { [weak self] item in self?.pick(item) })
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
        if browsers == 0 {
            return ("No browser is connected", "Set up Tabs on the Sidebar page to search your open tabs.")
        }
        if query.trimmingCharacters(in: .whitespaces).isEmpty {
            let what = tabs == 1 ? "your 1 open tab" : "your \(tabs) open tabs"
            let place = browsers == 1 ? "1 browser profile" : "\(browsers) browser profiles"
            return ("Type part of a tab's title or address", "Searches \(what) in \(place).")
        }
        return ("No open tab matches", "Try fewer words, or part of the address.")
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

    private func pick(_ item: TabSearch.Item) {
        close()
        let model = TabsModel.shared
        guard let session = model.sessions.first(where: { $0.socketPath == item.socketPath }) else { return }
        model.activate(item.tab, in: session)
        NSRunningApplication(processIdentifier: pid_t(session.browserPid))?.activate()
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
final class FindTabState: ObservableObject {
    @Published var query = "" { didSet { if query != oldValue { selected = 0 } } }
    @Published var selected = 0
    /// The results as last drawn, for the keys.
    private(set) var results: [TabSearch.Item] = []
    /// Called with the number of results when it changes, to size the panel.
    var resized: ((Int) -> Void)?

    func show(_ new: [TabSearch.Item]) {
        let count = results.count
        results = new
        if selected >= new.count { selected = max(0, new.count - 1) }
        if new.count != count { resized?(new.count) }
    }

    var current: TabSearch.Item? { results.indices.contains(selected) ? results[selected] : nil }

    func move(_ by: Int) {
        guard !results.isEmpty else { return }
        selected = min(max(selected + by, 0), results.count - 1)
    }
}

private struct FindTabView: View {
    @ObservedObject var state: FindTabState
    @ObservedObject private var tabs = TabsModel.shared
    let pick: (TabSearch.Item) -> Void

    var body: some View {
        let m = FindTabPanel.Metrics.current
        let all = TabSearch.items(tabs.sessions)
        let results = TabSearch.find(state.query, in: all, limit: 30)
        let labels = Dictionary(tabs.sessions.map { ($0.socketPath, tabs.label(of: $0)) }, uniquingKeysWith: { a, _ in a })
        VStack(spacing: 0) {
            DSSearchField(label: "Find a tab", text: $state.query, prompt: "Find a tab in any browser")
                .padding(DS.Space.space3)
                .frame(height: m.header)
            rule
            if results.isEmpty {
                let says = FindTabPanel.message(query: state.query, tabs: all.count, browsers: tabs.sessions.count)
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
                            ForEach(Array(results.enumerated()), id: \.offset) { i, item in
                                FindTabRow(item: item, label: labels[item.socketPath] ?? "", chosen: i == state.selected,
                                           height: m.row) { pick(item) }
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
        .onChange(of: results.map { [$0.socketPath, String($0.tab.id)] }) { _, _ in state.show(results) }
    }

    private var rule: some View { Rectangle().fill(DS.Palette.borderSubtle).frame(height: 1) }

    /// The keys that work here, at the bottom like a menu's shortcuts.
    private var keys: some View {
        HStack(spacing: DS.Space.space4) {
            FindKeyHint(keys: ["↑", "↓"], says: "Move")
            FindKeyHint(keys: ["↩"], says: "Switch to tab")
            FindKeyHint(keys: ["esc"], says: "Close")
            Spacer(minLength: 0)
        }
        .padding(.horizontal, DS.Space.space4)
        .frame(maxWidth: .infinity)
        .background(DS.Palette.canvas)
    }
}

/// A key or two in the app's key caps (`KeyHint`), and what it does.
private struct FindKeyHint: View {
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

/// One open tab: its icon, title and site, and the browser profile it is in.
/// The row the keys are on has the selected fill and a Return mark.
private struct FindTabRow: View {
    let item: TabSearch.Item
    let label: String
    let chosen: Bool
    let height: CGFloat
    let pick: () -> Void
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let tab = item.tab
        let site = URL(string: tab.url)?.host() ?? TabSearch.shown(tab.url)
        let title = tab.title.isEmpty ? TabSearch.shown(tab.url) : tab.title
        Button(action: pick) {
            HStack(spacing: DS.Space.space3) {
                SavedIcon(icons: [tab.favIconUrl], title: site)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(DS.TextStyle.body)
                        .foregroundStyle(DS.Palette.text)
                        .lineLimit(1)
                    Text(site)
                        .font(DS.TextStyle.caption)
                        .foregroundStyle(DS.Palette.textTertiary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .layoutPriority(1)
                Spacer(minLength: DS.Space.space2)
                if tab.audible || tab.muted {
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
