import AppKit
import BetterlinkCore
import SwiftUI
import TabSyncCore

/// What the Sidebar page shows, top to bottom, in the order someone sets the
/// sidebar up: turn it on, connect the browsers, choose how its tabs behave
/// and how it looks, then the keys, then imports. While the sidebar is off
/// the switch is all there is: nothing else on the page does anything until
/// it is on.
struct SidebarPagePlan: Equatable {
    enum Section: Hashable { case sidebar, browsers, tabs, appearance, shortcuts, tabShortcuts, shortcutNotes, imports }
    /// A row of the Sidebar section.
    enum Row: Hashable { case show, windowsWarning, accessibility, side, peekOnEdge }

    let sections: [Section]
    let rows: [Row]
    /// The Sidebar section's footer says every sidebar is cut for Chrome's corner.
    let cornersNote: Bool

    init(enabled: Bool, canTellWindowsApart: Bool = true, readsWindowCorners: Bool = true, trusted: Bool = true) {
        guard enabled else {
            sections = [.sidebar]
            rows = [.show]
            cornersNote = false
            return
        }
        sections = [.sidebar, .browsers, .tabs, .appearance, .shortcuts, .tabShortcuts, .shortcutNotes, .imports]
        var rows: [Row] = [.show]
        if !canTellWindowsApart { rows.append(.windowsWarning) }
        if !trusted { rows.append(.accessibility) }
        self.rows = rows + [.side, .peekOnEdge]
        cornersNote = !readsWindowCorners
    }
}

/// The sidebar's settings: the sidebar itself, the browsers it attaches to,
/// its tabs, its look, its keys, and imports. Sidebar Profiles are managed
/// from the cog in the sidebar.
struct SidebarPage: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject private var tabs = TabsModel.shared
    @ObservedObject private var sidebar = SidebarController.shared
    @ObservedObject private var lib = SidebarLibraryModel.shared
    @ObservedObject private var pro = ProModel.shared
    @ObservedObject private var themeFocus = SidebarThemeFocus.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var plan: SidebarPagePlan {
        SidebarPagePlan(enabled: sidebar.enabled, canTellWindowsApart: sidebar.canTellWindowsApart,
                        readsWindowCorners: sidebar.readsWindowCorners, trusted: sidebar.trusted)
    }

    var body: some View {
        let plan = self.plan
        PageForm(reveal: themeFocus.reveal ? AnyHashable(SidebarPagePlan.Section.appearance) : nil,
                 revealed: { themeFocus.reveal = false }) {
            PageHeader(title: "Sidebar",
                       subtitle: "A sidebar for your browser: Favorites, folders and this window's tabs.")
            if let problem = lib.problem { Banner(text: problem, style: .error) }
            ForEach(plan.sections, id: \.self) { section in
                self.section(section, plan: plan)
                    .id(section)
                    .transition(Motion.reveal(reduceMotion))
            }
        }
        // Turning the sidebar on or off brings the rest of the page in or out.
        .animation(Motion.quick(reduceMotion), value: plan)
        .onAppear { tabs.start() }
        .sheet(item: $tabs.setupGuide) { TabsSetupSheet(browser: $0) }
    }

    @ViewBuilder
    private func section(_ section: SidebarPagePlan.Section, plan: SidebarPagePlan) -> some View {
        switch section {
        case .sidebar: settings(plan)
        case .browsers: browsers
        case .tabs: tabOptions
        case .appearance: appearance
        case .shortcuts: shortcuts
        case .tabShortcuts: tabShortcuts
        case .shortcutNotes: ShortcutNotesSection(sidebar: sidebar)
        case .imports: SidebarImportSection()
        }
    }

    private var browsers: some View {
        DSSection {
            ForEach(model.browsers.filter(\.hostsSidebar)) { b in
                if b.tabRoute == .safariExtension {
                    SafariBrowserRow(browser: b)
                } else {
                    SidebarBrowserRow(browser: b, version: tabs.registrationVersion)
                }
            }
            // The folder only matters to a copy loaded from it: everyone else
            // has the store's, which the browser updates.
            if model.browsers.contains(where: { b in
                b.family == .chromium && tabs.connections(b).profiles.contains { $0.fromStore == false || $0.needsReload }
            }) {
                ExtensionRow()
            }
        } header: {
            Text("Browsers")
        } footer: {
            VStack(alignment: .leading, spacing: DS.Space.space1) {
                if let err = tabs.registrationError ?? tabs.extensionError {
                    Text(err).foregroundStyle(DS.Palette.danger)
                }
                Text("Attach puts the sidebar beside that browser's windows. Set Up writes one small file into the browser's NativeMessagingHosts folder so it can start betterlink's tab helper, then walks you through adding the Tabs extension in each browser profile.")
                    .foregroundStyle(DS.Palette.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .font(DS.TextStyle.caption)
        }
    }

    private func settings(_ plan: SidebarPagePlan) -> some View {
        DSSection {
            ForEach(plan.rows, id: \.self) { row in
                switch row {
                case .show:
                    Toggle(isOn: $sidebar.enabled) {
                        CaptionedLabel("Show the sidebar",
                                       "Sits against the edge of every browser window and moves with it. Drag the edge between them to resize that window's.")
                    }
                case .windowsWarning:
                    Text("This version of macOS no longer tells betterlink one browser window from another, so no window gets a sidebar. Look for a newer betterlink.")
                        .foregroundStyle(DS.Palette.danger)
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
                case .peekOnEdge:
                    Toggle(isOn: $sidebar.peekOnEdge) {
                        CaptionedLabel("Show a hidden sidebar at the screen's edge",
                                       "Rest the pointer against the edge on the sidebar's side, also in full screen.")
                    }
                }
            }
        } header: {
            Text("Sidebar")
        } footer: {
            if plan.cornersNote {
                Text("betterlink can't read each browser window's corner radius on this Mac, so every sidebar is cut for a 20 pt corner (Chrome's). Beside another browser its corners may not match the window's.")
                    .font(DS.TextStyle.caption).foregroundStyle(DS.Palette.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var appearance: some View {
        DSSection {
            SidebarThemeEditor()
        } header: {
            Text("Appearance")
        } footer: {
            Text("Each Sidebar Profile has its own look. By default the sidebar takes its browser profile's color.")
                .font(DS.TextStyle.caption).foregroundStyle(DS.Palette.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var tabOptions: some View {
        DSSection("Tabs") {
            Toggle(isOn: $sidebar.takeOverTabs) {
                CaptionedLabel("Take over the browser's tabs", "Collapses the browser's own tab strip, so the sidebar's list is the only one.")
            }
            Toggle(isOn: $sidebar.newTabsFirst) {
                CaptionedLabel("Open new tabs at the top",
                               "A new tab goes under the pinned tabs, in the browser's tab order too. Links keep opening beside their page.")
            }
            Toggle(isOn: $sidebar.switchToOpenTab) {
                CaptionedLabel("Switch to a tab that has the link",
                               "A link from another app whose page is already open in the profile it goes to brings that tab forward instead of opening it again. Needs the Tabs extension in that profile."
                               + (pro.isPro ? "" : " Part of betterlink Pro."))
            }
            .disabled(!pro.isPro)
        }
    }

    /// Keys for the sidebar itself.
    private var shortcuts: some View {
        DSSection {
            ShortcutRow(label: "Show or hide the sidebar", note: "The sidebar of the window in front.",
                        problem: sidebar.hotKeyProblem, notice: sidebar.shortcut.takeover(does: "Show or Hide the Sidebar")) {
                ShortcutRecorder(shortcut: $sidebar.shortcut)
                if sidebar.shortcut != .sidebarDefault {
                    Button("Reset") { sidebar.shortcut = .sidebarDefault }
                }
            }
            ShortcutRow(label: "Command Bar", note: "Finds open tabs, saved links, browser pages and settings, and acts on the tab in front.",
                        problem: sidebar.findHotKeyProblem, notice: sidebar.findShortcut.takeover(does: "Command Bar")) {
                ShortcutRecorder(shortcut: $sidebar.findShortcut)
                if sidebar.findShortcut != .findTabDefault {
                    Button("Reset") { sidebar.findShortcut = .findTabDefault }
                }
            }
            PickedShortcutRow(sidebar: sidebar, which: .saveTab, label: "Add tab to Favorites",
                              note: "Saves the tab you are on.")
            PickedShortcutRow(sidebar: sidebar, which: .copyCleanLink, label: "Copy clean link",
                              note: "Copies the tab's address without trackers such as utm_source and fbclid.")
            PickedShortcutRow(sidebar: sidebar, which: .undo, label: "Undo",
                              note: "Takes back the last thing done in the sidebar, such as a move, a removal or tabs closed.")
            PickedShortcutRow(sidebar: sidebar, which: .redo, label: "Redo",
                              note: "Does again what Undo took back.")
        } header: {
            Text("Keyboard shortcuts")
        } footer: {
            Text("While the sidebar has the keyboard, ⌘Z and ⇧⌘Z undo and redo too.")
                .font(DS.TextStyle.caption).foregroundStyle(DS.Palette.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// Keys that go to a tab.
    private var tabShortcuts: some View {
        DSSection {
            FavoriteShortcutsRow(sidebar: sidebar)
            PickedShortcutRow(sidebar: sidebar, which: .recentForward, label: "Next tab",
                              note: sidebar.tabPreviews ? "The tab you were on before. Keep holding the keys and press again to go further back, such as ⌃⇥."
                                                        : "Forward again after Previous tab.")
            PickedShortcutRow(sidebar: sidebar, which: .recentBack, label: "Previous tab",
                              note: sidebar.tabPreviews ? "Moves the other way, such as ⌃⇧⇥. Its first press goes to the tab you used longest ago."
                                                        : "The tab you had in front before, in the same browser profile.")
            Toggle(isOn: $sidebar.tabPreviews) {
                CaptionedLabel("Show tab previews",
                               "While you hold the keys of Next tab or Previous tab, the window's tabs show as cards with a picture of each page, most recent first. Let go to switch to the one chosen, or press Esc.")
            }
            PickedShortcutRow(sidebar: sidebar, which: .tabAbove, label: "Tab above",
                              note: "In the sidebar's order rather than the browser's. From the top it goes to the bottom.")
            PickedShortcutRow(sidebar: sidebar, which: .tabBelow, label: "Tab below",
                              note: "In the sidebar's order. From the bottom it goes to the top.")
        } header: {
            Text("Go to a tab")
        } footer: {
            Text("These work while a browser window with a sidebar is in front. A shortcut that shows None does nothing until you pick one.")
                .font(DS.TextStyle.caption).foregroundStyle(DS.Palette.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// A row's name with a caption under it, both leading, like every switch row.
private struct CaptionedLabel: View {
    let title: String
    let caption: String
    init(_ title: String, _ caption: String) { self.title = title; self.caption = caption }
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
            Text(caption)
                .font(DS.TextStyle.caption).foregroundStyle(DS.Palette.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// A shortcut: its name and what it does on the leading side, like a switch
/// row, and its recorder with Clear or Reset on the trailing side. A problem
/// registering it goes under both.
private struct ShortcutRow<Controls: View>: View {
    let label: String
    let note: String
    var problem: String? = nil
    /// A gentle note that never stops the shortcut, such as keys it takes
    /// from the browser (`Shortcut.takeover`).
    var notice: String? = nil
    @ViewBuilder let controls: Controls

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.space1) {
            HStack(alignment: .center, spacing: DS.Space.space3) {
                CaptionedLabel(label, note)
                Spacer(minLength: DS.Space.space2)
                HStack(alignment: .top) { controls }
            }
            if let problem {
                Text(problem).font(DS.TextStyle.caption).foregroundStyle(DS.Palette.danger)
                    .fixedSize(horizontal: false, vertical: true)
            } else if let notice {
                Text(notice).font(DS.TextStyle.caption).foregroundStyle(DS.Palette.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// The note a sidebar shows when one of its shortcuts worked: on or off for
/// all, where it sits, and on or off for each shortcut (`ShortcutToasts`).
private struct ShortcutNotesSection: View {
    @ObservedObject var sidebar: SidebarController
    @State private var each = false

    var body: some View {
        DSSection {
            Toggle(isOn: $sidebar.toasts.on) {
                CaptionedLabel("Show a note when a shortcut works",
                               "A small note in the sidebar says what the shortcut did, such as Clean link copied, and the keys you pressed.")
            }
            if sidebar.toasts.on {
                LabeledContent("Where") {
                    Picker("Where", selection: $sidebar.toasts.position) {
                        Text("Top").tag(ShortcutToasts.Position.top)
                        Text("Bottom").tag(ShortcutToasts.Position.bottom)
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .fixedSize()
                }
                DisclosureGroup(isExpanded: $each) {
                    ForEach(ShortcutToasts.kinds, id: \.self) { kind in
                        Toggle(kind.label, isOn: sidebar.toastShown(kind))
                            .font(DS.TextStyle.caption)
                            .padding(.vertical, DS.Space.space1 / 2)
                    }
                } label: {
                    DisclosureLabel("Which shortcuts show it", isExpanded: $each)
                }
                .font(DS.TextStyle.caption)
            }
        } header: {
            Text("Shortcut notes")
        } footer: {
            Text("Show or hide the sidebar and the Command Bar need no note. A hidden sidebar shows none.")
                .font(DS.TextStyle.caption).foregroundStyle(DS.Palette.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// A disclosure group's title that opens and closes it when clicked, not
/// only its arrow (a plain title takes no click on macOS).
private struct DisclosureLabel: View {
    let title: String
    @Binding var isExpanded: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    init(_ title: String, isExpanded: Binding<Bool>) { self.title = title; _isExpanded = isExpanded }

    var body: some View {
        Button(title) { withAnimation(Motion.quick(reduceMotion)) { isExpanded.toggle() } }
            .buttonStyle(.plain)
    }
}

/// The copy of the Tabs extension betterlink keeps in a folder, for browser
/// profiles that loaded it from there before the Chrome Web Store had it.
private struct ExtensionRow: View {
    @ObservedObject private var tabs = TabsModel.shared

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("Extension folder")
                Group {
                    if let version = tabs.extensionVersion {
                        Text("Version \(version), for a profile that loaded the extension from this folder. It updates with betterlink.")
                            .fixedSize(horizontal: false, vertical: true)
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
                    else if !connections.loadedFromFolder.isEmpty { Button("Switch to Store…") { tabs.setupGuide = browser } }
                    Button("Uninstall") { tabs.setRegistered(false, browser) }.buttonStyle(.dsGhost)
                case .notInstalled: Button("Set Up…") { tabs.setRegistered(true, browser); tabs.setupGuide = browser }
                case .stale: Button("Set Up Again…") { tabs.setRegistered(true, browser); tabs.setupGuide = browser }
                }
                Text("Attach").font(DS.TextStyle.caption).foregroundStyle(DS.Palette.textSecondary)
                    .accessibilityHidden(true)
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
                Text("Attach").font(DS.TextStyle.caption).foregroundStyle(DS.Palette.textSecondary)
                    .accessibilityHidden(true)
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
/// until then: Command, Control or Option with a key, working while a browser window
/// with a sidebar is in front.
private struct PickedShortcutRow: View {
    @ObservedObject var sidebar: SidebarController
    let which: PickedShortcut
    let label: String
    let note: String

    var body: some View {
        ShortcutRow(label: label, note: note, problem: sidebar.pickedProblems[which],
                    notice: sidebar.picked[which]?.takeover(does: which.does)) {
            KeyRecorder(current: sidebar.picked[which], prompt: "Use Command, Control or Option with a key. Esc cancels.",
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
    }

    /// Why `s` can't be the shortcut, or nil.
    private func check(_ s: Shortcut) -> String? {
        if let refused = s.refusal { return refused }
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
        VStack(alignment: .leading, spacing: DS.Space.space1) {
            ShortcutRow(label: "Go to a Favorite",
                        note: "Opens one of the first nine Favorites, or switches to its tab. The browser keeps the keys of Favorites that don't exist."
                            + (pro.isPro ? "" : " Part of betterlink Pro."),
                        problem: sidebar.favoriteHotKeyProblem) {
                Picker("Go to a Favorite", selection: Binding(get: { sidebar.favoriteShortcuts.presetTag },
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
            }
            DisclosureGroup(isExpanded: $each) {
                ForEach(0..<FavoriteShortcuts.count, id: \.self) { n in
                    slot(n)
                }
            } label: {
                DisclosureLabel("A shortcut for each Favorite", isExpanded: $each)
            }
            .font(DS.TextStyle.caption)
        }
    }

    /// "⌘1 to ⌘9".
    private static func range(_ m: UInt32) -> String {
        let s = FavoriteShortcuts(modifiers: m)
        return "\(s.displays[0]) to \(s.displays[FavoriteShortcuts.count - 1])"
    }

    private func slot(_ n: Int) -> some View {
        let current = sidebar.favoriteShortcuts[n]
        // The digits are the point of these keys (⌘1 instead of the first
        // tab), so only other well-known keys get the note.
        let notice = current.flatMap { FavoriteShortcuts.digitCodes.contains($0.keyCode) ? nil : $0.takeover(does: "Favorite \(n + 1)") }
        return VStack(alignment: .leading, spacing: 2) {
            HStack { slotControls(n, current) }
            if let notice {
                Text(notice).font(DS.TextStyle.caption).foregroundStyle(DS.Palette.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder private func slotControls(_ n: Int, _ current: Shortcut?) -> some View {
        Text(Self.ordinal(n)).font(DS.TextStyle.caption)
        Spacer()
        KeyRecorder(current: current, prompt: "Use Command, Control or Option with a key. Esc cancels.", check: { check($0, slot: n) }) {
            var s = sidebar.favoriteShortcuts
            s.set(n, $0)
            sidebar.favoriteShortcuts = s
        }
        .disabled(!pro.isPro)
        if current != nil {
            Button("Clear") {
                var s = sidebar.favoriteShortcuts
                s.set(n, nil)
                sidebar.favoriteShortcuts = s
            }
            .accessibilityLabel("Clear the \(Self.ordinal(n)) Favorite's shortcut")
        }
    }

    private static func ordinal(_ n: Int) -> String {
        ["First", "Second", "Third", "Fourth", "Fifth", "Sixth", "Seventh", "Eighth", "Ninth"][n] + " Favorite"
    }

    /// Why `s` can't be the shortcut of Favorite `slot`, or nil.
    private func check(_ s: Shortcut, slot: Int) -> String? {
        if let refused = s.refusal { return refused }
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

/// Click, then press the new shortcut. Escape cancels. It needs Command,
/// Control or Option (Shortcut.isValid).
private struct ShortcutRecorder: View {
    @Binding var shortcut: Shortcut

    var body: some View {
        KeyRecorder(current: shortcut, prompt: "Use Command, Control or Option with a key. Esc cancels.",
                    check: { $0.refusal }) { shortcut = $0 }
    }
}

extension Shortcut {
    /// Why the recorder can't take these keys, or nil (`isValid`).
    var refusal: String? {
        if isValid { return nil }
        return key.isEmpty ? "That key can't be a shortcut. Pick another."
            : "Add Command, Control or Option: a key alone or with only Shift would take that letter from everything you type in the browser."
    }
}

/// Click, then press the new shortcut. Escape cancels, and so do a click
/// anywhere else, the window losing the keyboard and another recorder
/// starting: left recording, it would take the next key meant for something
/// else. `check` says why a shortcut pressed can't be used, or nil to take it
/// (`record`).
private struct KeyRecorder: View {
    var current: Shortcut?
    var prompt: String
    var check: (Shortcut) -> String?
    var record: (Shortcut) -> Void
    @State private var recording = false
    @State private var monitor: Any?
    @State private var hint: String?
    /// The pointer is over the button, whose own click stops the recording.
    @State private var over = false
    /// Stops the recorder that is recording.
    @MainActor private static var stopCurrent: (() -> Void)?

    var body: some View {
        VStack(alignment: .trailing, spacing: 2) {
            Button(recording ? "Press a shortcut…" : current?.display ?? "None") { recording ? stop() : start() }
                .monospaced()
                .onHover { over = $0 }
                .accessibilityLabel(recording ? "Recording a shortcut" : "Shortcut \(current?.display ?? "none"). Click to change.")
            if let hint { Text(hint).font(DS.TextStyle.caption).foregroundStyle(DS.Palette.textTertiary) }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in stop() }
        .onDisappear(perform: stop)
    }

    private func start() {
        Self.stopCurrent?()
        Self.stopCurrent = { stop() }
        recording = true
        hint = prompt
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown]) { e in
            guard e.type == .keyDown else {
                if !over { stop() }
                return e
            }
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
        guard recording else { return }
        Self.stopCurrent = nil
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        recording = false
        hint = nil
    }
}
