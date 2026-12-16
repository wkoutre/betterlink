import AppKit
import BetterlinkCore
import SwiftUI

/// The small panel a link held with the Ask Where keys opens (`AskWhere`):
/// the link, a field to narrow the list, and where it can go. Up and Down
/// move, Return picks, a click picks. Escape, or clicking anywhere else,
/// backs out: the link isn't opened (`AskWhere.opensIn`).
@MainActor
final class AskWherePanel {
    static let shared = AskWherePanel()

    private var panel: CommandBarPanel.Panel?
    private let state = AskWhereState()
    private var done: ((AskWhere.Outcome) -> Void)?
    private var keys: Any?
    private var clicks: Any?

    /// Shows the panel near the pointer, like Find Tab without taking the
    /// app in front out of the front. A link that comes while it is showing
    /// without a click sends the first one on as usual, then asks about the
    /// new one (a link clicked in another app is a click outside, which
    /// backs out of the first).
    func show(link: String, choices: [AskWhere.Choice], profileName: @escaping (ProfileRef) -> String,
              then: @escaping (AskWhere.Outcome) -> Void) {
        finish(.replaced)
        done = then
        state.all = choices
        state.query = ""
        state.selected = 0
        let p = panel ?? makePanel()
        panel = p
        p.contentView = NSHostingView(rootView: AskWhereView(state: state, link: link, profileName: profileName) { [weak self] in
            self?.finish(.chose($0))
        })
        let size = NSSize(width: DS.scaled(380), height: DS.scaled(380))
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        let area = screen?.visibleFrame ?? NSRect(origin: .zero, size: size)
        var origin = NSPoint(x: mouse.x - size.width / 2, y: mouse.y - size.height - 12)
        origin.x = min(max(origin.x, area.minX + 8), area.maxX - size.width - 8)
        origin.y = min(max(origin.y, area.minY + 8), area.maxY - size.height - 8)
        p.setFrame(NSRect(origin: origin, size: size), display: false)
        p.makeKeyAndOrderFront(nil)
        watchKeys(true)
    }

    /// Closes the panel and hands on how it closed. Once.
    private func finish(_ outcome: AskWhere.Outcome) {
        // Taken first: hiding the panel resigns its key status, which comes
        // back here.
        let done = self.done
        self.done = nil
        watchKeys(false)
        panel?.orderOut(nil)
        guard let done else { return }
        done(outcome)
        // After whatever closed it (a click on a row) has finished with the view.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.done == nil else { return }
            self.panel?.contentView = nil
        }
    }

    private func makePanel() -> CommandBarPanel.Panel {
        let p = CommandBarPanel.Panel(contentRect: NSRect(x: 0, y: 0, width: 380, height: 380),
                                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        p.level = .floating
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.hidesOnDeactivate = false
        p.isReleasedWhenClosed = false
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        // The keyboard stays with the panel until it is answered. Another app
        // can still take it without the person doing anything: when a second
        // link comes while the panel is up, the first opens and its browser
        // comes to the front, and Esc went to the browser. Take it back, on
        // the next turn of the run loop, once AppKit has finished handing it over.
        p.onResign = { [weak self] in
            DispatchQueue.main.async {
                guard let self, let panel = self.panel,
                      Self.takesKeyboardBack(stillAsking: self.done != nil, visible: panel.isVisible,
                                             mouseDown: NSEvent.pressedMouseButtons != 0) else { return }
                panel.makeKey()
            }
        }
        return p
    }

    /// Whether the panel takes the keyboard back after another app took it:
    /// only while it still asks and shows, and not while a mouse button is
    /// down. A click outside is the person backing out, and the click monitor
    /// closes the panel for it.
    nonisolated static func takesKeyboardBack(stillAsking: Bool, visible: Bool, mouseDown: Bool) -> Bool {
        stillAsking && visible && !mouseDown
    }

    /// The arrows, Return and Escape, before the text field's editor takes
    /// them; and a click anywhere outside the panel, which backs out as Esc
    /// does. A click, not the panel losing focus: opening a link brings its
    /// browser to the front, which takes focus from a panel just shown for
    /// the next link, and nobody chose to cancel that one.
    private func watchKeys(_ on: Bool) {
        if let keys { NSEvent.removeMonitor(keys); self.keys = nil }
        if let clicks { NSEvent.removeMonitor(clicks); self.clicks = nil }
        guard on else { return }
        // Global: only clicks in other apps, never on the panel itself.
        clicks = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated { self?.finish(.cancelled) }
        }
        keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            guard let self, let panel = self.panel, e.window === panel else { return e }
            switch e.keyCode {
            case 125: self.state.move(1); return nil // ↓
            case 126: self.state.move(-1); return nil // ↑
            case 53: self.finish(.cancelled); return nil // ⎋
            case 36, 76: // ↩, enter
                if let c = self.state.current { self.finish(.chose(c)) }
                return nil
            default: return e
            }
        }
    }
}

/// What is typed and which choice is highlighted.
@MainActor
final class AskWhereState: ObservableObject {
    var all: [AskWhere.Choice] = []
    @Published var query = "" { didSet { if query != oldValue { selected = 0 } } }
    @Published var selected = 0

    var shown: [AskWhere.Choice] { AskWhere.filter(all, query) }
    var current: AskWhere.Choice? { let s = shown; return s.indices.contains(selected) ? s[selected] : nil }

    func move(_ by: Int) {
        let n = shown.count
        guard n > 0 else { return }
        selected = min(max(selected + by, 0), n - 1)
    }
}

private struct AskWhereView: View {
    @ObservedObject var state: AskWhereState
    let link: String
    let profileName: (ProfileRef) -> String
    let pick: (AskWhere.Choice) -> Void
    @FocusState private var typing: Bool

    var body: some View {
        let shown = state.shown
        VStack(alignment: .leading, spacing: DS.Space.space2) {
            VStack(alignment: .leading, spacing: 2) {
                Text(URLComponents(string: link)?.host ?? link).font(DS.TextStyle.bodyStrong).foregroundStyle(DS.Palette.text)
                Text(link).font(DS.TextStyle.caption).foregroundStyle(DS.Palette.textTertiary)
                    .lineLimit(1).truncationMode(.middle)
            }
            TextField("Open, or save to a folder", text: $state.query)
                .textFieldStyle(.roundedBorder)
                .scrollsWhileEditing()
                .focused($typing)
                .accessibilityLabel("Where to open the link")
            ScrollViewReader { scroll in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(shown.enumerated()), id: \.element.id) { i, c in
                            Button { pick(c) } label: { row(c, on: i == state.selected) }
                                .buttonStyle(.plain)
                                .id(c.id)
                        }
                    }
                }
                .onChange(of: state.selected) { _, n in if shown.indices.contains(n) { scroll.scrollTo(shown[n].id) } }
            }
            Text("Return picks · Esc cancels")
                .font(DS.TextStyle.caption).foregroundStyle(DS.Palette.textTertiary)
        }
        .padding(DS.Space.space3)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: DS.Radius.radiusLg, style: .continuous).fill(DS.Palette.panel))
        .overlay(RoundedRectangle(cornerRadius: DS.Radius.radiusLg, style: .continuous).stroke(DS.Palette.borderSubtle))
        .onAppear { typing = true }
    }

    private func row(_ c: AskWhere.Choice, on: Bool) -> some View {
        HStack(spacing: DS.Space.space2) {
            Image(systemName: icon(c)).frame(width: 16).foregroundStyle(DS.Palette.textSecondary)
            VStack(alignment: .leading, spacing: 1) {
                Text(label(c)).font(DS.TextStyle.body).foregroundStyle(DS.Palette.text).lineLimit(1)
                Text(detail(c)).font(DS.TextStyle.caption).foregroundStyle(DS.Palette.textTertiary).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, DS.Space.space2)
        .padding(.vertical, 5)
        .background(RoundedRectangle(cornerRadius: DS.Radius.radiusSm, style: .continuous)
            .fill(on ? DS.Palette.accent.opacity(0.18) : .clear))
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func icon(_ c: AskWhere.Choice) -> String {
        switch c.kind {
        case .open: "arrow.up.forward.app"
        case .sidebarProfile: "person.crop.circle"
        case .folder: "folder"
        }
    }

    private func label(_ c: AskWhere.Choice) -> String {
        switch c.kind {
        case .open: "Open in \(profileName(c.opensIn))"
        case .sidebarProfile: "Open in \(c.title)"
        case .folder: "Save to \(c.title)"
        }
    }

    private func detail(_ c: AskWhere.Choice) -> String {
        switch c.kind {
        case .open: "Where it was going"
        case .sidebarProfile: profileName(c.opensIn)
        case .folder: [c.detail, "opens in \(profileName(c.opensIn))"].compactMap { $0 }.joined(separator: " · ")
        }
    }
}
