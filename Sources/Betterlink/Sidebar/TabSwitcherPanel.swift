import AppKit
import BetterlinkCore
import Combine
import SwiftUI
import TabSyncCore

/// The tab switcher, as Arc and Dia have on Control-Tab: while the keys of
/// Previous Tab or Next Tab are held, the window's tabs show as a row of
/// cards over the browser, the tab in front first and then the rest most
/// recent first (`TabRecency`), each with a picture of its page. Each press
/// of either shortcut, or ← / →, moves the choice one card (`TabSwitcher`); letting go
/// of the keys switches to the chosen tab, and Escape closes it without
/// switching. A quick press and release switches with no cards at all.
/// Like the sidebar it never takes the browser out of the front: the panel
/// can't become key, and the keys are the shortcuts' registered hot keys.
@MainActor
final class TabSwitcherPanel {
    static let shared = TabSwitcherPanel()

    /// How long the keys must stay down before the cards show, so a quick
    /// press and release switches without a flash of cards, as the Mac's own
    /// ⌘⇥ app switcher does. A second press shows them at once.
    static let showDelay: TimeInterval = 0.15

    private var panel: Panel?
    private let state = TabSwitcherState()
    private var switcher: TabSwitcher?
    private var place: SidebarController.SwitcherPlace?
    /// The modifier keys that keep it open (`TabSwitcher.held`), Carbon masks.
    private var hold: UInt32 = 0
    /// Whether the cards were shown (else letting go is a quick switch).
    private var shown = false
    /// Next Tab opened it (for the note of a quick switch).
    private var openedForward = true
    private var showTimer: Timer?
    private var keyTimer: Timer?
    private var monitors: [Any] = []
    /// Escape while the keys are held (with and without Shift).
    private let escape = [SidebarHotKey(number: 40), SidebarHotKey(number: 41)]
    /// ← and → while the keys are held (with and without Shift): one card
    /// back or on, as in Arc and Dia.
    private let left = [SidebarHotKey(number: 42), SidebarHotKey(number: 43)]
    private let right = [SidebarHotKey(number: 44), SidebarHotKey(number: 45)]
    private var whileOpen: [SidebarHotKey] { escape + left + right }
    /// Reads ← and → ahead of macOS while it is open (`ArrowTap`).
    private var arrowTap: ArrowTap?

    var isOpen: Bool { switcher != nil }

    private init() {
        for hk in escape { hk.onPress = { [weak self] in self?.cancel() } }
        for hk in left { hk.onPress = { [weak self] in self?.move(forward: false) } }
        for hk in right { hk.onPress = { [weak self] in self?.move(forward: true) } }
    }

    /// A press of Previous Tab (`forward` false) or Next Tab, whose keys are `keys`.
    func press(forward: Bool, keys: Shortcut) {
        if var s = switcher {
            s.step(forward: forward)
            switcher = s
            state.selected = s.selected
            showNow()
            return
        }
        guard let p = SidebarController.shared.switcherPlace(),
              let s = TabSwitcher(tabs: p.tabs.map(\.id), forward: forward) else { return }
        switcher = s
        place = p
        openedForward = forward
        hold = TabSwitcher.held(by: keys.modifiers)
        // Already let go by the time the press got here: switch at once.
        if TabSwitcher.letGo(down: Self.modifiersDown(), hold: hold) { return commit() }
        state.load(p, selected: s.selected)
        // A fresh picture of the tab in front, which the person may have
        // scrolled or changed since it came to the front.
        if p.session.can(.capture) { TabsModel.shared.send(.capture(windowId: p.windowId), to: p.session) }
        watchKeys()
        showTimer = Timer.scheduledTimer(withTimeInterval: Self.showDelay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.showNow() }
        }
    }

    /// An arrow key while it is open: one card back (←) or on (→).
    func move(forward: Bool) {
        guard var s = switcher else { return }
        s.step(forward: forward)
        switcher = s
        state.selected = s.selected
        showNow()
    }

    /// What a quick press does, from the Command Bar: switch with no cards.
    func switchAtOnce(forward: Bool) {
        cancel()
        guard let p = SidebarController.shared.switcherPlace(),
              let s = TabSwitcher(tabs: p.tabs.map(\.id), forward: forward) else { return }
        switcher = s
        place = p
        openedForward = forward
        commit(fromBar: true)
    }

    /// Another window or app came to the front: close without switching.
    func frontChanged() {
        guard let p = place, isOpen, !SidebarController.shared.isFront(p.instance) else { return }
        cancel()
    }

    /// Closes without switching.
    func cancel() {
        guard isOpen else { return }
        end()
    }

    /// Switches to the chosen tab and closes.
    private func commit(fromBar: Bool = false) {
        guard let s = switcher, let p = place else { return end() }
        let quick = !shown
        end()
        // The tab as the browser says now: it may have closed meanwhile.
        guard let session = TabsModel.shared.sessions.first(where: { $0.socketPath == p.session.socketPath }),
              let tab = session.store.tabs[s.chosen], s.chosen != s.tabs.first else { return }
        TabsModel.shared.activate(tab, in: session)
        if quick { SidebarController.shared.switched(to: tab, back: !openedForward, in: p.instance, fromBar: fromBar) }
    }

    private func end() {
        showTimer?.invalidate(); showTimer = nil
        watchKeys(false)
        switcher = nil
        place = nil
        shown = false
        panel?.orderOut(nil)
        // Dropped while closed, so tab changes and pictures redraw nothing.
        panel?.contentView = nil
        state.clear()
    }

    // MARK: - The keys

    /// The modifier keys down now, as Carbon masks. Read from the keyboard's
    /// own state, which needs no permission and is right whichever app is in front.
    static func modifiersDown() -> UInt32 {
        let f = NSEvent.modifierFlags
        var m: UInt32 = 0
        if f.contains(.command) { m |= Shortcut.command }
        if f.contains(.shift) { m |= Shortcut.shift }
        if f.contains(.option) { m |= Shortcut.option }
        if f.contains(.control) { m |= Shortcut.control }
        return m
    }

    /// Follows the modifier keys until they are let go. A key going up
    /// reaches betterlink as a flagsChanged event only while betterlink, or
    /// an app it may watch, is in front (a global monitor needs Accessibility
    /// for key events), so the keyboard's state is also read on every screen
    /// refresh: whichever sees the keys up first switches.
    private func watchKeys(_ on: Bool = true) {
        keyTimer?.invalidate(); keyTimer = nil
        for m in monitors { NSEvent.removeMonitor(m) }
        monitors = []
        for hk in whileOpen { hk.setRegistered(false) }
        arrowTap?.stop(); arrowTap = nil
        guard on else { return }
        let check: () -> Void = { [weak self] in
            guard let self, self.isOpen, TabSwitcher.letGo(down: Self.modifiersDown(), hold: self.hold) else { return }
            self.commit()
        }
        let t = Timer(timeInterval: 1.0 / 120, repeats: true) { _ in MainActor.assumeIsolated { check() } }
        RunLoop.main.add(t, forMode: .common)
        keyTimer = t
        if let g = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged, handler: { _ in MainActor.assumeIsolated { check() } }) {
            monitors.append(g)
        }
        if let l = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged, handler: { e in MainActor.assumeIsolated { check() }; return e }) {
            monitors.append(l)
        }
        for (keys, code, glyph) in [(escape, UInt32(53), "⎋"), (left, 123, "←"), (right, 124, "→")] {
            keys[0].shortcut = Shortcut(keyCode: code, modifiers: hold, key: glyph)
            keys[1].shortcut = Shortcut(keyCode: code, modifiers: hold | Shortcut.shift, key: glyph)
        }
        // ⌃← and ⌃→ are macOS's own Space shortcuts, which take the keys
        // before any registered hot key (measured on MAC-MINI-16, macOS 27:
        // with ⌃⇥ holding it open the arrows did nothing, or switched Space).
        // An event tap at the HID level sees them first; it needs the
        // Accessibility access the sidebar already has. Without it the
        // arrows are registered hot keys, which work with any other keys.
        arrowTap = ArrowTap(hold: hold) { [weak self] forward in self?.move(forward: forward) }
        for hk in arrowTap == nil ? whileOpen : escape { hk.setRegistered(true) }
    }

    // MARK: - The cards

    private func showNow() {
        showTimer?.invalidate(); showTimer = nil
        guard isOpen, !shown, let p = place else { return }
        shown = true
        let panel = self.panel ?? makePanel()
        self.panel = panel
        let host = NSHostingView(rootView: TabSwitcherView(state: state, previews: TabPreviews.shared) { [weak self] id in
            self?.clicked(id)
        })
        let effect = NSVisualEffectView()
        effect.material = .hudWindow
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.wantsLayer = true
        effect.layer?.cornerRadius = Metrics.panelRadius
        effect.layer?.cornerCurve = .continuous
        effect.layer?.masksToBounds = true
        host.translatesAutoresizingMaskIntoConstraints = false
        effect.addSubview(host)
        NSLayoutConstraint.activate([
            host.leadingAnchor.constraint(equalTo: effect.leadingAnchor), host.trailingAnchor.constraint(equalTo: effect.trailingAnchor),
            host.topAnchor.constraint(equalTo: effect.topAnchor), host.bottomAnchor.constraint(equalTo: effect.bottomAnchor),
        ])
        panel.contentView = effect
        panel.setFrame(frame(over: pairFrame(p.instance), cards: state.cards.count), display: false)
        panel.contentView?.layoutSubtreeIfNeeded()
        panel.orderFrontRegardless()
    }

    private func clicked(_ id: Int) {
        guard var s = switcher, s.choose(id) else { return }
        switcher = s
        state.selected = s.selected
        commit()
    }

    /// Centered over the browser window, as many cards wide as fit in nine
    /// tenths of its screen (the rest scroll into view as the choice moves).
    /// The browser window and its sidebar, as the person sees them: one window.
    private func pairFrame(_ instance: SidebarInstance) -> CGRect {
        var f = instance.browserFrame
        if instance.isShown, let side = instance.panel, side.isVisible { f = f.union(side.frame) }
        return f
    }

    private func frame(over window: CGRect, cards: Int) -> CGRect {
        let screen = NSScreen.screens.filter { $0.frame.intersects(window) }
            .max { $0.frame.intersection(window).area < $1.frame.intersection(window).area } ?? NSScreen.main
        return Self.frame(over: window, visible: screen?.visibleFrame ?? window, cards: cards)
    }

    /// Centered on `window` (the browser with its sidebar), as many cards
    /// wide as fit in 90% of the screen, moved only as far as it takes to
    /// stay on the screen. Cocoa coordinates.
    static func frame(over window: CGRect, visible: CGRect, cards: Int) -> CGRect {
        let fit = Metrics.cardsFitting(visible.width * 0.9)
        let size = CGSize(width: Metrics.panelWidth(cards: min(cards, fit)), height: Metrics.panelHeight)
        var x = window.midX - size.width / 2
        var y = window.midY - size.height / 2
        x = min(max(x, visible.minX), visible.maxX - size.width)
        y = min(max(y, visible.minY), visible.maxY - size.height)
        return CGRect(origin: CGPoint(x: x, y: y), size: size)
    }

    private func makePanel() -> Panel {
        let p = Panel(contentRect: NSRect(x: 0, y: 0, width: 600, height: Metrics.panelHeight),
                      styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        p.level = .popUpMenu
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.hidesOnDeactivate = false
        p.isReleasedWhenClosed = false
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .transient]
        p.animationBehavior = .none
        return p
    }

    /// Never key: the browser keeps the keyboard, and the keys reach the
    /// switcher as the shortcuts' hot keys. A click on a card still lands.
    final class Panel: NSPanel {
        override var canBecomeKey: Bool { false }
        override var canBecomeMain: Bool { false }
    }

    /// The cards' sizes, in points.
    enum Metrics {
        static let cardWidth: CGFloat = 220
        /// A page picture's height: 16:10, the shape of most browser windows.
        static let pictureHeight: CGFloat = 138
        static let spacing: CGFloat = 12
        static let padding: CGFloat = 16
        /// Around each card, inside its selection ring.
        static let cardInset: CGFloat = 6
        /// The title's line, which grows with the chosen text size.
        static var titleHeight: CGFloat { DS.scaled(18) }
        static let panelRadius: CGFloat = 18
        static var cardOuterWidth: CGFloat { cardWidth + cardInset * 2 }
        static var panelHeight: CGFloat { padding * 2 + cardInset * 2 + pictureHeight + DS.Space.space2 + titleHeight }
        static func panelWidth(cards: Int) -> CGFloat {
            let n = CGFloat(max(cards, 1))
            return padding * 2 + n * cardOuterWidth + (n - 1) * spacing
        }
        static func cardsFitting(_ width: CGFloat) -> Int {
            max(1, Int((width - padding * 2 + spacing) / (cardOuterWidth + spacing)))
        }
    }
}

/// An event tap that takes ← and → (with the switcher's held keys) while the
/// switcher is open, before macOS's Space shortcuts can, and passes every
/// other key on untouched. Made when the switcher opens and gone when it
/// closes; nil without Accessibility access. Its callback runs on the main
/// run loop, where its source is added.
final class ArrowTap: @unchecked Sendable {
    private let hold: UInt32
    private let move: @MainActor (Bool) -> Void
    private var port: CFMachPort?
    private var source: CFRunLoopSource?

    init?(hold: UInt32, move: @escaping @MainActor (Bool) -> Void) {
        guard AXIsProcessTrusted() else { return nil }
        self.hold = hold
        self.move = move
        let mask = CGEventMask(1 << CGEventType.keyDown.rawValue) | CGEventMask(1 << CGEventType.keyUp.rawValue)
        guard let port = CGEvent.tapCreate(tap: .cghidEventTap, place: .headInsertEventTap, options: .defaultTap,
                                           eventsOfInterest: mask, callback: { _, type, event, info in
            guard let info else { return Unmanaged.passUnretained(event) }
            return Unmanaged<ArrowTap>.fromOpaque(info).takeUnretainedValue().handle(type, event)
        }, userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return nil }
        self.port = port
        let source = CFMachPortCreateRunLoopSource(nil, port, 0)
        self.source = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
    }

    func stop() {
        if let port { CGEvent.tapEnable(tap: port, enable: false); CFMachPortInvalidate(port) }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        port = nil
        source = nil
    }

    private func handle(_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let port { CGEvent.tapEnable(tap: port, enable: true) }
            return Unmanaged.passUnretained(event)
        }
        let code = Int(event.getIntegerValueField(.keyboardEventKeycode))
        guard let forward = TabSwitcher.arrow(keyCode: code, down: Self.carbon(event.flags), hold: hold) else {
            return Unmanaged.passUnretained(event)
        }
        if type == .keyDown {
            let move = self.move
            DispatchQueue.main.async { MainActor.assumeIsolated { move(forward) } }
        }
        return nil
    }

    /// Event flags as Carbon masks (`Shortcut`).
    static func carbon(_ f: CGEventFlags) -> UInt32 {
        var m: UInt32 = 0
        if f.contains(.maskCommand) { m |= Shortcut.command }
        if f.contains(.maskShift) { m |= Shortcut.shift }
        if f.contains(.maskAlternate) { m |= Shortcut.option }
        if f.contains(.maskControl) { m |= Shortcut.control }
        return m
    }
}

/// The cards the switcher shows and which is chosen.
@MainActor
final class TabSwitcherState: ObservableObject {
    struct Card: Identifiable, Equatable {
        let id: Int
        let title: String
        let host: String
        let icon: String
    }
    @Published var cards: [Card] = []
    @Published var selected = 0
    /// The browser profile the tabs are in, for their pictures.
    private(set) var session = ""

    func load(_ p: SidebarController.SwitcherPlace, selected: Int) {
        session = p.session.socketPath
        cards = p.tabs.map { t in
            let host = URL(string: t.url)?.host() ?? t.url
            let title = p.names[t.id] ?? (t.title.isEmpty ? host : t.title)
            return Card(id: t.id, title: title, host: host, icon: t.favIconUrl)
        }
        self.selected = selected
    }

    func clear() {
        cards = []
        selected = 0
        session = ""
    }
}

/// The page pictures the Tabs extension sends (`preview`, extension 0.8):
/// each tab's page as it last was in front, in memory only, for the tab
/// switcher. Dropped when the tab closes or its browser goes away.
@MainActor
final class TabPreviews: ObservableObject {
    static let shared = TabPreviews()

    /// Kept for each browser profile; the oldest go first.
    static let perSession = 120

    @Published private(set) var images: [String: [Int: NSImage]] = [:]
    /// Tab ids in the order their pictures came, by session.
    private var order: [String: [Int]] = [:]

    /// A JPEG data: URL as an image, or nil. Safe off the main thread.
    nonisolated static func decode(_ dataURL: String) -> NSImage? {
        guard dataURL.hasPrefix("data:image/"), let comma = dataURL.firstIndex(of: ","),
              let data = Data(base64Encoded: String(dataURL[dataURL.index(after: comma)...])) else { return nil }
        return NSImage(data: data)
    }

    func image(tab: Int, session: String) -> NSImage? { images[session]?[tab] }

    func set(_ image: NSImage, tab: Int, session: String) {
        var o = order[session] ?? []
        o.removeAll { $0 == tab }
        o.append(tab)
        var forSession = images[session] ?? [:]
        forSession[tab] = image
        while o.count > Self.perSession { forSession[o.removeFirst()] = nil }
        order[session] = o
        images[session] = forSession
    }

    func remove(tab: Int, session: String) {
        guard images[session]?[tab] != nil else { return }
        images[session]?[tab] = nil
        order[session]?.removeAll { $0 == tab }
    }

    /// Forgets the pictures of browsers no longer connected.
    func keep(sessions: Set<String>) {
        let gone = images.keys.filter { !sessions.contains($0) }
        guard !gone.isEmpty else { return }
        for s in gone { images[s] = nil; order[s] = nil }
    }
}

/// The row of cards.
struct TabSwitcherView: View {
    @ObservedObject var state: TabSwitcherState
    @ObservedObject var previews: TabPreviews
    var pick: (Int) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private typealias M = TabSwitcherPanel.Metrics

    var body: some View {
        ScrollViewReader { reader in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: M.spacing) {
                    ForEach(Array(state.cards.enumerated()), id: \.element.id) { n, card in
                        TabSwitcherCard(card: card, picture: previews.image(tab: card.id, session: state.session),
                                        selected: n == state.selected, position: n + 1, of: state.cards.count)
                            .id(card.id)
                            .onTapGesture { pick(card.id) }
                    }
                }
                .padding(M.padding)
            }
            .onAppear { scroll(reader, animated: false) }
            .onChange(of: state.selected) { _, _ in scroll(reader, animated: true) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Tab switcher")
    }

    private func scroll(_ reader: ScrollViewProxy, animated: Bool) {
        guard state.cards.indices.contains(state.selected) else { return }
        let id = state.cards[state.selected].id
        if animated {
            withAnimation(Motion.hover(reduceMotion)) { reader.scrollTo(id, anchor: .center) }
        } else {
            reader.scrollTo(id, anchor: .center)
        }
    }
}

/// One tab: its page's picture (or its icon and site while there is none),
/// and its icon and title under it. The chosen one has the accent ring.
struct TabSwitcherCard: View {
    let card: TabSwitcherState.Card
    let picture: NSImage?
    let selected: Bool
    let position: Int
    let of: Int

    private typealias M = TabSwitcherPanel.Metrics

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.space2) {
            ZStack {
                RoundedRectangle(cornerRadius: DS.Radius.radiusMd, style: .continuous).fill(DS.Palette.raised)
                if let picture {
                    Image(nsImage: picture)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(width: M.cardWidth, height: M.pictureHeight, alignment: .top)
                        .clipped()
                } else {
                    VStack(spacing: DS.Space.space2) {
                        if let icon = Favicon.inlineImage(card.icon) {
                            Image(nsImage: icon).resizable().interpolation(.high).frame(width: 32, height: 32)
                        } else {
                            Text(SavedIcon.letter(card.title))
                                .font(.system(size: DS.text(20), weight: .semibold))
                                .foregroundStyle(DS.Palette.textSecondary)
                                .frame(width: DS.scaled(40), height: DS.scaled(40))
                                .background(RoundedRectangle(cornerRadius: DS.Radius.radiusSm, style: .continuous).fill(DS.Palette.hover))
                        }
                        Text(card.host)
                            .font(DS.TextStyle.caption)
                            .foregroundStyle(DS.Palette.textTertiary)
                            .lineLimit(1)
                            .padding(.horizontal, DS.Space.space3)
                    }
                }
            }
            .frame(width: M.cardWidth, height: M.pictureHeight)
            .clipShape(RoundedRectangle(cornerRadius: DS.Radius.radiusMd, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: DS.Radius.radiusMd, style: .continuous).strokeBorder(DS.Palette.borderSubtle, lineWidth: 1))
            HStack(spacing: DS.Space.space2) {
                SavedIcon(icons: [card.icon], title: card.host)
                Text(card.title)
                    .font(selected ? DS.TextStyle.bodyStrong : DS.TextStyle.body)
                    .foregroundStyle(DS.Palette.text)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .frame(width: M.cardWidth, height: M.titleHeight, alignment: .leading)
        }
        .padding(M.cardInset)
        .background(RoundedRectangle(cornerRadius: DS.Radius.radiusLg, style: .continuous)
            .fill(selected ? DS.Palette.selected : Color.clear))
        .overlay(RoundedRectangle(cornerRadius: DS.Radius.radiusLg, style: .continuous)
            .strokeBorder(selected ? DS.Palette.accent : Color.clear, lineWidth: 2.5))
        .contentShape(RoundedRectangle(cornerRadius: DS.Radius.radiusLg, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(card.title), \(position) of \(of)")
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }
}
