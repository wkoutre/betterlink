import AppKit
import BetterlinkCore
import SwiftUI
import TabSyncCore

/// What the Sidebar page shows, top to bottom. The Sidebar section and its
/// switch come first. While the sidebar is off the switch is all there is:
/// nothing else on the page does anything until it is on.
struct SidebarPagePlan: Equatable {
    enum Section: Hashable { case sidebar, browsers, options, theme, imports }
    /// A row of the Sidebar section.
    enum Row: Hashable { case show, windowsWarning, cornersNote, accessibility, side, shortcut, findShortcut, favoriteShortcuts, pickedShortcuts }

    let sections: [Section]
    let rows: [Row]

    init(enabled: Bool, canTellWindowsApart: Bool = true, readsWindowCorners: Bool = true, trusted: Bool = true) {
        guard enabled else {
            sections = [.sidebar]
            rows = [.show]
            return
        }
        sections = [.sidebar, .browsers, .options, .theme, .imports]
        var rows: [Row] = [.show]
        if !canTellWindowsApart { rows.append(.windowsWarning) }
        if !readsWindowCorners { rows.append(.cornersNote) }
        if !trusted { rows.append(.accessibility) }
        self.rows = rows + [.side, .shortcut, .findShortcut, .favoriteShortcuts, .pickedShortcuts]
    }
}

/// The sidebar's settings: the sidebar itself, the browsers it attaches to,
/// and imports. Sidebar Profiles are managed from the cog in the sidebar.
struct SidebarPage: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject private var tabs = TabsModel.shared
    @ObservedObject private var sidebar = SidebarController.shared
    @ObservedObject private var lib = SidebarLibraryModel.shared
    @ObservedObject private var pro = ProModel.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var plan: SidebarPagePlan {
        SidebarPagePlan(enabled: sidebar.enabled, canTellWindowsApart: sidebar.canTellWindowsApart,
                        readsWindowCorners: sidebar.readsWindowCorners, trusted: sidebar.trusted)
    }

    var body: some View {
        let plan = self.plan
        PageForm {
            PageHeader(title: "Sidebar",
                       subtitle: "A sidebar for your browser: Favorites, folders and this window's tabs.")
            if let problem = lib.problem { Banner(text: problem, style: .error) }
            ForEach(plan.sections, id: \.self) { section in
                self.section(section, rows: plan.rows)
                    .transition(Motion.reveal(reduceMotion))
            }
        }
        // Turning the sidebar on or off brings the rest of the page in or out.
        .animation(Motion.quick(reduceMotion), value: plan)
        .onAppear { tabs.start() }
        .sheet(item: $tabs.setupGuide) { TabsSetupSheet(browser: $0) }
    }

    @ViewBuilder
    private func section(_ section: SidebarPagePlan.Section, rows: [SidebarPagePlan.Row]) -> some View {
        switch section {
        case .sidebar: settings(rows)
        case .browsers: browsers
        case .options: options
        case .theme: theme
        case .imports: SidebarImportSection()
        }
    }

    private var browsers: some View {
        DSSection {
            ExtensionRow()
            ForEach(model.browsers.filter(\.hostsSidebar)) { b in
                if b.tabRoute == .safariExtension {
                    SafariBrowserRow(browser: b)
                } else {
                    SidebarBrowserRow(browser: b, version: tabs.registrationVersion)
                }
            }
        } header: {
            Text("Browsers")
        } footer: {
            VStack(alignment: .leading, spacing: DS.Space.space1) {
                if let err = tabs.registrationError ?? tabs.extensionError {
                    Text(err).foregroundStyle(DS.Palette.danger)
                }
                Text("Set Up writes one file into the browser's NativeMessagingHosts folder (for Brave and Dia, which read Chrome's, into Chrome's too) so it can start betterlink's tab helper, then walks you through adding the Tabs extension, once per Browser Profile: it opens chrome://extensions with the extension's folder beside it, you turn on Developer mode and drag the folder onto the page. Leave Developer mode on, or the browser turns the extension off. For Incognito windows, also turn on Allow in Incognito for it.")
                    .foregroundStyle(DS.Palette.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
                Text("Safari's Tabs extension comes with betterlink. In Safari Settings, Extensions, turn on betterlink Tabs and set it to Always Allow on Every Website, so it can read your tabs' addresses and titles.")
                    .foregroundStyle(DS.Palette.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .font(DS.TextStyle.caption)
        }
    }

    private func settings(_ rows: [SidebarPagePlan.Row]) -> some View {
        DSSection {
            ForEach(rows, id: \.self) { row in
                switch row {
                case .show:
                    Toggle(isOn: $sidebar.enabled) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Show the sidebar")
                            Text("Sits against the edge of every browser window and moves with it. Drag the edge between them to resize that window's.")
                                .font(DS.TextStyle.caption).foregroundStyle(DS.Palette.textTertiary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                case .windowsWarning:
                    Text("This version of macOS no longer tells betterlink one browser window from another, so no window gets a sidebar. Look for a newer betterlink.")
                        .foregroundStyle(DS.Palette.danger)
                        .fixedSize(horizontal: false, vertical: true)
                case .cornersNote:
                    Text("betterlink can't read each browser window's corner radius on this Mac, so every sidebar is cut for a 20 pt corner (Chrome's). Beside another browser its corners may not match the window's.")
                        .font(DS.TextStyle.caption).foregroundStyle(DS.Palette.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                case .accessibility:
                    HStack {
                        Text("betterlink needs Accessibility access to follow your browser windows.")
                            .foregroundStyle(DS.Palette.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer()
                        Button("Allow…") { sidebar.requestTrust() }
                    }
                case .side:
                    LabeledContent("Side") {
                        Picker("Side", selection: $sidebar.side) {
                            Text("Left").tag(SidebarSide.left)
                            Text("Right").tag(SidebarSide.right)
                        }
                        .labelsHidden()
                        .pickerStyle(.segmented)
                        .fixedSize()
                    }
                case .shortcut:
                    LabeledContent("Show or hide") {
                        HStack {
                            ShortcutRecorder(shortcut: $sidebar.shortcut)
                            if sidebar.shortcut != .sidebarDefault {
                                Button("Reset") { sidebar.shortcut = .sidebarDefault }
                            }
                        }
                        if let problem = sidebar.hotKeyProblem {
                            Text(problem).font(DS.TextStyle.caption).foregroundStyle(DS.Palette.danger)
                        }
                    }
                case .findShortcut:
                    LabeledContent("Find a tab") {
                        HStack {
                            ShortcutRecorder(shortcut: $sidebar.findShortcut)
                            if sidebar.findShortcut != .findTabDefault {
                                Button("Reset") { sidebar.findShortcut = .findTabDefault }
                            }
                        }
                        if let problem = sidebar.findHotKeyProblem {
                            Text(problem).font(DS.TextStyle.caption).foregroundStyle(DS.Palette.danger)
                        }
                    }
                case .favoriteShortcuts:
                    FavoriteShortcutsRow(sidebar: sidebar)
                case .pickedShortcuts:
                    PickedShortcutRow(sidebar: sidebar, which: .saveTab, label: "Add Tab to Favorites",
                                      note: "Adds the tab you are on to the Favorites.")
                    PickedShortcutRow(sidebar: sidebar, which: .recentBack, label: "Previous Tab",
                                      note: "Goes back to the tab you had in front before, in the same browser profile.")
                    PickedShortcutRow(sidebar: sidebar, which: .recentForward, label: "Next Tab",
                                      note: "Goes forward again after Previous Tab.")
                    PickedShortcutRow(sidebar: sidebar, which: .tabAbove, label: "Tab Above",
                                      note: "Goes to the open tab above the one you are on, in the sidebar's order rather than the browser's. From the top it goes to the bottom.")
                    PickedShortcutRow(sidebar: sidebar, which: .tabBelow, label: "Tab Below",
                                      note: "Goes to the open tab below, in the sidebar's order. From the bottom it goes to the top.")
                    PickedShortcutRow(sidebar: sidebar, which: .undo, label: "Undo",
                                      note: "Takes back the last thing done in the sidebar, such as a move, a removal or tabs closed. ⌘Z does it too while the sidebar has the keyboard.")
                    PickedShortcutRow(sidebar: sidebar, which: .redo, label: "Redo",
                                      note: "Does again what Undo took back. ⇧⌘Z does it too while the sidebar has the keyboard.")
                }
            }
        } header: {
            Text("Sidebar")
        }
    }

    private var theme: some View {
        DSSection {
            SidebarThemeEditor()
        } header: {
            Text("Theme")
        } footer: {
            Text("Each Sidebar Profile has its own. By default the sidebar takes its browser profile's color.")
                .font(DS.TextStyle.caption).foregroundStyle(DS.Palette.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var options: some View {
        DSSection("Options") {
            Toggle(isOn: $sidebar.takeOverTabs) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Take over the browser's tabs")
                    Text("Collapses the browser's own tab strip.")
                        .font(DS.TextStyle.caption).foregroundStyle(DS.Palette.textTertiary)
                }
            }
            Toggle(isOn: $sidebar.peekOnEdge) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Show a hidden sidebar at the screen's edge")
                    Text("Rest the pointer against the edge on the sidebar's side, also in full screen.")
                        .font(DS.TextStyle.caption).foregroundStyle(DS.Palette.textTertiary)
                }
            }
            Toggle(isOn: $sidebar.newTabsFirst) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Open new tabs at the top")
                    Text("A new tab goes under the pinned tabs, in the browser's tab order too. Links keep opening beside their page.")
                        .font(DS.TextStyle.caption).foregroundStyle(DS.Palette.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Toggle(isOn: $sidebar.switchToOpenTab) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Switch to a tab that has the link")
                    Text("A link from another app whose page is already open in the profile it goes to brings that tab forward instead of opening it again. Needs the Tabs extension in that profile."
                         + (pro.isPro ? "" : " Part of betterlink Pro."))
                        .font(DS.TextStyle.caption).foregroundStyle(DS.Palette.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .disabled(!pro.isPro)
        }
    }
}

/// The Tabs extension on this Mac: its version, and its folder in Finder for
/// dragging onto a browser's Extensions page.
private struct ExtensionRow: View {
    @ObservedObject private var tabs = TabsModel.shared

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("Tabs extension")
                Group {
                    if let version = tabs.extensionVersion {
                        Text("Version \(version). Updates with betterlink.")
                    } else {
                        Text("Not in this build. Load browser-extension from the source folder.")
                    }
                }
                .font(DS.TextStyle.caption).foregroundStyle(DS.Palette.textTertiary)
            }
            Spacer()
            Button("Show in Finder") { tabs.showExtensionFolder() }
                .disabled(tabs.extensionVersion == nil)
        }
    }
}

/// One browser: whether its tab helper is set up, and whether the sidebar
/// attaches to it.
private struct SidebarBrowserRow: View {
    @ObservedObject private var tabs = TabsModel.shared
    @ObservedObject private var sidebar = SidebarController.shared
    let browser: Browser
    /// Re-reads the state after a change.
    let version: Int

    var body: some View {
        let state = tabs.state(browser)
        let connections = tabs.connections(browser)
        let line = connections.line(browser: browser.name, helperSetUp: state == .installed, addOn: browser.family == .firefox)
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: DS.Space.space3) {
                Text(browser.name)
                switch state {
                case .installed: StatusBadge(text: "Set up", kind: .success, symbol: "checkmark")
                case .notInstalled: StatusBadge(text: "Not set up", kind: .neutral)
                case .stale: StatusBadge(text: "Points elsewhere", kind: .warning)
                }
                Spacer(minLength: 0)
                // Set Up writes the helper file, then walks through the rest
                // (TabsSetupSheet); a browser left half set up gets the walk.
                switch state {
                case .installed:
                    if connections.state == .none { Button("Finish Setup…") { tabs.setupGuide = browser } }
                    Button("Uninstall") { tabs.setRegistered(false, browser) }.buttonStyle(.dsGhost)
                case .notInstalled: Button("Set Up…") { tabs.setRegistered(true, browser); tabs.setupGuide = browser }
                case .stale: Button("Set Up Again…") { tabs.setRegistered(true, browser); tabs.setupGuide = browser }
                }
                Toggle("Attach to \(browser.name)", isOn: Binding(
                    get: { sidebar.attachTo.contains(browser.bundleId) },
                    set: { on in if on { sidebar.attachTo.insert(browser.bundleId) } else { sidebar.attachTo.remove(browser.bundleId) } }))
                    .labelsHidden()
                    .help("The sidebar attaches to \(browser.name)")
                    .accessibilityLabel("Attach to \(browser.name)")
            }
            // Which profiles have the extension connected: Set up only says
            // the browser can start the helper (ExtensionConnections).
            if let line {
                Text(line)
                    .font(DS.TextStyle.caption)
                    .foregroundStyle(connections.state == .outdated ? DS.Palette.warning : DS.Palette.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// Safari's row: its extension comes with the app, so there is no helper to
/// set up, only the extension to turn on in Safari Settings (a person's step:
/// macOS lets no app do it).
private struct SafariBrowserRow: View {
    @ObservedObject private var tabs = TabsModel.shared
    @ObservedObject private var sidebar = SidebarController.shared
    @ObservedObject private var safari = SafariBridge.shared
    let browser: Browser

    var body: some View {
        let connections = tabs.connections(browser)
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: DS.Space.space3) {
                Text(browser.name)
                switch safari.state {
                case .on: StatusBadge(text: "On", kind: .success, symbol: "checkmark")
                case .off, .unknown: StatusBadge(text: "Off", kind: .neutral)
                case .notFound: StatusBadge(text: "Not found", kind: .warning)
                case .unsigned: StatusBadge(text: "Needs a signed betterlink", kind: .warning)
                }
                Spacer(minLength: 0)
                Button("Open Safari Settings…") { safari.openSettings() }
                    .disabled(safari.state == .unsigned)
                Toggle("Attach to \(browser.name)", isOn: Binding(
                    get: { sidebar.attachTo.contains(browser.bundleId) },
                    set: { on in if on { sidebar.attachTo.insert(browser.bundleId) } else { sidebar.attachTo.remove(browser.bundleId) } }))
                    .labelsHidden()
                    .help("The sidebar attaches to \(browser.name)")
                    .accessibilityLabel("Attach to \(browser.name)")
            }
            Text(safari.problem ?? safari.line(connected: connections.profiles.count, version: connections.profiles.first?.version))
                .font(DS.TextStyle.caption)
                .foregroundStyle(safari.problem != nil ? DS.Palette.warning : DS.Palette.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .onAppear { safari.refreshState() }
    }
}

/// The shortcuts that visit the first nine Favorites: ⌘1 to ⌘9, the digits
/// with other keys, off, or one picked for each Favorite.
/// A shortcut a person picks (`PickedShortcut`), none or its standard one
/// until then: Command or Control with a key, working while a browser window
/// with a sidebar is in front.
private struct PickedShortcutRow: View {
    @ObservedObject var sidebar: SidebarController
    let which: PickedShortcut
    let label: String
    let note: String

    var body: some View {
        LabeledContent(label) {
            VStack(alignment: .trailing, spacing: DS.Space.space1) {
                HStack {
                    KeyRecorder(current: sidebar.picked[which], prompt: "Use Command or Control with a key. Esc cancels.",
                                check: check) { sidebar.picked[which] = $0 }
                    if sidebar.picked[which] != nil {
                        Button("Clear") { sidebar.picked[which] = nil }
                            .accessibilityLabel("Clear the \(label) shortcut")
                    }
                    if let standard = which.standard, sidebar.picked[which] != standard {
                        Button("Reset") { sidebar.picked[which] = standard }
                            .accessibilityLabel("Reset the \(label) shortcut to \(standard.display)")
                    }
                }
                Text(which.standard == nil ? note + " None until you pick one." : note)
                    .font(DS.TextStyle.caption).foregroundStyle(DS.Palette.textTertiary)
                    .multilineTextAlignment(.trailing)
                    .fixedSize(horizontal: false, vertical: true)
                if let problem = sidebar.pickedProblems[which] {
                    Text(problem).font(DS.TextStyle.caption).foregroundStyle(DS.Palette.danger)
                }
            }
        }
    }

    /// Why `s` can't be the shortcut, or nil.
    private func check(_ s: Shortcut) -> String? {
        if !s.canVisitFavorite {
            return s.modifiers & (Shortcut.command | Shortcut.control) == 0
                ? "Add Command or Control: without one, the shortcut would type a character."
                : "Every app needs that one. Pick another."
        }
        return which.problem(s, toggle: sidebar.shortcut, find: sidebar.findShortcut, favorites: sidebar.favoriteShortcuts,
                             picked: sidebar.picked)
    }
}

private struct FavoriteShortcutsRow: View {
    @ObservedObject var sidebar: SidebarController
    @ObservedObject private var pro = ProModel.shared
    @State private var each = false
    /// The picker's tag for "one picked for each Favorite".
    private static let custom = UInt32.max

    var body: some View {
        LabeledContent("Visit Favorites") {
            VStack(alignment: .trailing, spacing: DS.Space.space1) {
                Picker("Visit Favorites", selection: Binding(get: { sidebar.favoriteShortcuts.presetTag },
                                                              set: { if $0 != Self.custom { sidebar.favoriteShortcuts = FavoriteShortcuts(modifiers: $0) } })) {
                    ForEach(FavoriteShortcuts.presets, id: \.self) { m in
                        Text(Self.range(m)).tag(m)
                    }
                    if sidebar.favoriteShortcuts.presetTag == Self.custom { Text("Your own").tag(Self.custom) }
                    Text("Off").tag(UInt32(0))
                }
                .labelsHidden()
                .fixedSize()
                .disabled(!pro.isPro)
                if !pro.isPro {
                    Text("Part of betterlink Pro.").font(DS.TextStyle.caption).foregroundStyle(DS.Palette.textTertiary)
                }
                DisclosureGroup("Each Favorite", isExpanded: $each) {
                    ForEach(0..<FavoriteShortcuts.count, id: \.self) { n in
                        slot(n)
                    }
                }
                .font(DS.TextStyle.caption)
                Text("While a browser window with a sidebar is in front, these open its first nine Favorites or switch to their tabs. They take the keys from the browser only for Favorites that exist.")
                    .font(DS.TextStyle.caption).foregroundStyle(DS.Palette.textTertiary)
                    .multilineTextAlignment(.trailing)
                    .fixedSize(horizontal: false, vertical: true)
                if let problem = sidebar.favoriteHotKeyProblem {
                    Text(problem).font(DS.TextStyle.caption).foregroundStyle(DS.Palette.danger)
                }
            }
        }
    }

    /// "⌘1 to ⌘9".
    private static func range(_ m: UInt32) -> String {
        let s = FavoriteShortcuts(modifiers: m)
        return "\(s.displays[0]) to \(s.displays[FavoriteShortcuts.count - 1])"
    }

    private func slot(_ n: Int) -> some View {
        let current = sidebar.favoriteShortcuts[n]
        return HStack {
            Text(Self.ordinal(n)).font(DS.TextStyle.caption)
            Spacer()
            KeyRecorder(current: current, prompt: "Use Command or Control with a key. Esc cancels.", check: { check($0, slot: n) }) {
                var s = sidebar.favoriteShortcuts
                s.set(n, $0)
                sidebar.favoriteShortcuts = s
            }
            if current != nil {
                Button("Clear") {
                    var s = sidebar.favoriteShortcuts
                    s.set(n, nil)
                    sidebar.favoriteShortcuts = s
                }
                .accessibilityLabel("Clear the \(Self.ordinal(n)) Favorite's shortcut")
            }
        }
    }

    private static func ordinal(_ n: Int) -> String {
        ["First", "Second", "Third", "Fourth", "Fifth", "Sixth", "Seventh", "Eighth", "Ninth"][n] + " Favorite"
    }

    /// Why `s` can't be the shortcut of Favorite `slot`, or nil.
    private func check(_ s: Shortcut, slot: Int) -> String? {
        if !s.canVisitFavorite {
            return s.modifiers & (Shortcut.command | Shortcut.control) == 0
                ? "Add Command or Control: without one, the shortcut would type a character."
                : "Every app needs that one. Pick another."
        }
        if s == sidebar.shortcut || s == sidebar.findShortcut { return "Another sidebar shortcut has that one." }
        if let other = (0..<FavoriteShortcuts.count).first(where: { $0 != slot && sidebar.favoriteShortcuts[$0] == s }) {
            return "The \(Self.ordinal(other).lowercased()) has that one."
        }
        return nil
    }
}

extension FavoriteShortcuts {
    /// The Sidebar page's picker: the keys held with the digits, 0 for off,
    /// or `UInt32.max` for one picked for each Favorite.
    var presetTag: UInt32 {
        if isOff { return 0 }
        if let m = digitModifiers, Self.presets.contains(m) { return m }
        return .max
    }
}

/// Click, then press the new shortcut. Escape cancels. It needs Control and
/// must not be one of the browser's own (Shortcut.isValid).
private struct ShortcutRecorder: View {
    @Binding var shortcut: Shortcut

    var body: some View {
        KeyRecorder(current: shortcut, prompt: "Use Control with a key (and Option or Shift if you like). Esc cancels.", check: { s in
            if s.isValid { return nil }
            return s.isBrowserShortcut ? "That one is the browser's own. Pick another."
                : "Add Control: without it, the shortcut would take one of the browser's or type a character."
        }) { shortcut = $0 }
    }
}

/// Click, then press the new shortcut. Escape cancels. `check` says why a
/// shortcut pressed can't be used, or nil to take it (`record`).
private struct KeyRecorder: View {
    var current: Shortcut?
    var prompt: String
    var check: (Shortcut) -> String?
    var record: (Shortcut) -> Void
    @State private var recording = false
    @State private var monitor: Any?
    @State private var hint: String?

    var body: some View {
        VStack(alignment: .trailing, spacing: 2) {
            Button(recording ? "Press a shortcut…" : current?.display ?? "None") { recording ? stop() : start() }
                .monospaced()
                .accessibilityLabel(recording ? "Recording a shortcut" : "Shortcut \(current?.display ?? "none"). Click to change.")
            if let hint { Text(hint).font(DS.TextStyle.caption).foregroundStyle(DS.Palette.textTertiary) }
        }
        .onDisappear(perform: stop)
    }

    private func start() {
        recording = true
        hint = prompt
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
            if e.keyCode == 53 { stop(); return nil } // Escape
            var m: UInt32 = 0
            let f = e.modifierFlags
            if f.contains(.command) { m |= Shortcut.command }
            if f.contains(.shift) { m |= Shortcut.shift }
            if f.contains(.option) { m |= Shortcut.option }
            if f.contains(.control) { m |= Shortcut.control }
            let s = Shortcut(keyCode: UInt32(e.keyCode), modifiers: m,
                             key: Shortcut.label(keyCode: UInt32(e.keyCode), typed: e.charactersIgnoringModifiers ?? ""))
            if let refused = check(s) {
                hint = refused
                return nil
            }
            record(s)
            stop()
            return nil
        }
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        recording = false
        hint = nil
    }
}
