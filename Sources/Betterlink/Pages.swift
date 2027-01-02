import AppKit
import BetterlinkCore
import SwiftUI

/// A page: a scrolling column of cards on the canvas, as the design system lays out.
struct PageForm<Content: View>: View {
    /// Sections made only as they scroll into view: for a page of many (the
    /// Changelog's 100 and more releases took about 300 ms to show, all made
    /// at once).
    var lazy = false
    /// A section to scroll to the top of the page (one marked `.id(_:)`),
    /// asked for once: `revealed` is called when it has been.
    var reveal: AnyHashable? = nil
    var revealed: () -> Void = {}
    @ViewBuilder let content: Content
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        ScrollViewReader { proxy in
            scroll
                .onAppear { show(proxy) }
                .onChange(of: reveal) { _, _ in show(proxy) }
        }
    }

    private func show(_ proxy: ScrollViewProxy) {
        guard let reveal else { return }
        // After the page is laid out, or there is nowhere to scroll to yet.
        DispatchQueue.main.async {
            withAnimation(Motion.quick(reduceMotion)) { proxy.scrollTo(reveal, anchor: .top) }
            revealed()
        }
    }

    private var scroll: some View {
        ScrollView {
            stack
                .padding(.horizontal, DS.Space.space8)
                // The page title lines up with the sidebar's header, below the traffic lights.
                .padding(.top, 44)
                .padding(.bottom, DS.Space.space8)
                .frame(maxWidth: DS.scaled(760), alignment: .leading)
                .frame(maxWidth: .infinity)
        }
        .background(DS.Palette.canvas)
        .labeledContentStyle(SpreadLabeledContentStyle())
    }

    @ViewBuilder private var stack: some View {
        if lazy {
            LazyVStack(alignment: .leading, spacing: DS.Space.space6) { content }
        } else {
            VStack(alignment: .leading, spacing: DS.Space.space6) { content }
        }
    }
}

/// Label on the left, value on the right, like a settings row.
struct SpreadLabeledContentStyle: LabeledContentStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: DS.Space.space4) {
            configuration.label.foregroundStyle(DS.Palette.text)
            Spacer(minLength: DS.Space.space2)
            configuration.content.foregroundStyle(DS.Palette.textSecondary)
        }
    }
}

/// A titled card of rows separated by hairlines: panel, border-subtle,
/// radius-lg and shadow-card from the design system.
struct DSSection<Content: View, Header: View, Footer: View>: View {
    let content: Content
    let header: Header
    let footer: Footer

    init(@ViewBuilder content: () -> Content, @ViewBuilder header: () -> Header, @ViewBuilder footer: () -> Footer) {
        self.content = content(); self.header = header(); self.footer = footer()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.space2) {
            header
                .font(DS.TextStyle.headline)
                .foregroundStyle(DS.Palette.text)
                .padding(.leading, DS.Space.space1)
            Group(subviews: content) { rows in
                if !rows.isEmpty {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(rows.enumerated()), id: \.offset) { i, row in
                            row
                                .padding(.horizontal, DS.Space.space4)
                                .padding(.vertical, DS.Space.space3)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            if i < rows.count - 1 {
                                Rectangle().fill(DS.Palette.borderSubtle).frame(height: 1)
                                    .padding(.leading, DS.Space.space4)
                            }
                        }
                    }
                    .background(RoundedRectangle(cornerRadius: DS.Radius.radiusLg, style: .continuous).fill(DS.Palette.panel))
                    .overlay(RoundedRectangle(cornerRadius: DS.Radius.radiusLg, style: .continuous)
                        .strokeBorder(DS.Palette.borderSubtle, lineWidth: 1))
                    .cardShadow()
                }
            }
            footer
                .padding(.horizontal, DS.Space.space1)
        }
    }
}

extension DSSection where Header == EmptyView, Footer == EmptyView {
    init(@ViewBuilder content: () -> Content) { self.init(content: content, header: { EmptyView() }, footer: { EmptyView() }) }
}
extension DSSection where Header == Text, Footer == EmptyView {
    init(_ title: String, @ViewBuilder content: () -> Content) { self.init(content: content, header: { Text(title) }, footer: { EmptyView() }) }
}
extension DSSection where Header == EmptyView {
    init(@ViewBuilder content: () -> Content, @ViewBuilder footer: () -> Footer) {
        self.init(content: content, header: { EmptyView() }, footer: footer)
    }
}
extension DSSection where Footer == EmptyView {
    init(@ViewBuilder content: () -> Content, @ViewBuilder header: () -> Header) {
        self.init(content: content, header: header, footer: { EmptyView() })
    }
}

extension View {
    /// shadow-card from the design system, per appearance.
    func cardShadow() -> some View { modifier(CardShadow()) }
}

private struct CardShadow: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    func body(content: Content) -> some View {
        let layers = scheme == .dark ? DS.Shadow.shadowCard.dark : DS.Shadow.shadowCard.light
        return layers.reduce(AnyView(content)) { view, l in
            AnyView(view.shadow(color: Color(.sRGB, red: l.red, green: l.green, blue: l.blue, opacity: l.alpha),
                                radius: l.blur / 2, x: l.x, y: l.y))
        }
    }
}

// MARK: Link Rules

/// What Link Rules shows: the profiles that have rules, one profile's rules,
/// or every rule in the order they are checked.
enum RulesView: Hashable {
    case profiles
    case profile(ProfileRef)
    case all
    /// Rules for a browser or profile this Mac doesn't have (OtherMacs).
    case otherMacs
}

/// What the rules sheet edits: one profile's rules, or all of them (nil).
struct RulesSheet: Identifiable {
    let id = UUID()
    var profile: ProfileRef?
    /// Opens with one new rule, for a profile that has none yet.
    var addOne = false
}

struct RulesPage: View {
    @EnvironmentObject var model: AppModel
    /// Which view shows lives in the window's history, so Back returns from a
    /// profile's rules to the list (WindowNavigator).
    @ObservedObject private var nav = WindowNavigator.shared
    private var view: RulesView { nav.place.rules }
    private func show(_ v: RulesView) { nav.go(to: WindowPlace(.rules, rules: v)) }
    /// The page's back chevron.
    private func backToList() { nav.goUp(to: WindowPlace(.rules)) }
    @State private var sheet: RulesSheet? = ProcessInfo.processInfo.environment["BETTERLINK_SHEET"] == "rules" ? RulesSheet() : nil
    @State private var editingKeys = ProcessInfo.processInfo.environment["BETTERLINK_SHEET"] == "keys"
    /// Keys the link tester pretends are held.
    @State private var testKeys: ModifierKeys = []
    /// BETTERLINK_TEST_LINK pre-fills the tester (a development aid for screenshots).
    @State private var testLink = ProcessInfo.processInfo.environment["BETTERLINK_TEST_LINK"] ?? ""

    var body: some View {
        PageForm {
            switch view {
            case .profiles:
                overview
            case .profile(let ref):
                ProfileRulesDetail(target: ref, back: backToList,
                                   edit: { sheet = RulesSheet(profile: ref) }, showAll: { show(.all) })
            case .all:
                allRules
            case .otherMacs:
                otherMacs
            }
            DSSection("Test a link") {
                DSTextField(label: "Link to test", text: $testLink, prompt: "Paste a link to see where it would open", monospaced: true)
                if model.modifierRules.contains(where: model.keyApplies) {
                    LabeledContent("Holding") { KeyChips(keys: $testKeys) }
                }
                if !testLink.isEmpty { TestResult(decision: model.preview(testLink, modifiers: testKeys)) }
            }
        }
        // Each view starts at the top.
        .id(view)
        .sheet(item: $sheet) { s in
            RulesEditor(initial: model.rules, profile: s.profile, addOne: s.addOne, key: model.ruleKey) { sheet = nil }
                .environmentObject(model)
        }
        .sheet(isPresented: $editingKeys) {
            KeysEditor(initial: model.modifierRules, applies: model.keyApplies) { editingKeys = false }.environmentObject(model)
        }
        // A profile whose last rule went away (here, from the CLI or another Mac) has no page.
        .onChange(of: model.rules) {
            nav.removeRulesViews { v in
                switch v {
                case .profile(let ref): !model.rules.contains(where: { model.ruleKey($0) == ref })
                case .otherMacs: model.rules.allSatisfy(model.ruleApplies)
                case .profiles, .all: false
                }
            }
        }
        .onAppear(perform: openRequestedView)
    }

    /// BETTERLINK_RULES_VIEW=all, or a profile's name, opens that view (a
    /// development aid for screenshots).
    private func openRequestedView() {
        guard let want = ProcessInfo.processInfo.environment["BETTERLINK_RULES_VIEW"], view == .profiles else { return }
        if want == "all" { show(.all) }
        else if want == "other" { show(.otherMacs) }
        else if let p = model.catalog.profiles.first(where: { $0.name == want }) { show(.profile(p.ref)) }
    }

    /// The profiles that have rules: those this Mac has, then those it
    /// doesn't (their rules are for other Macs).
    private var ruleGroups: (here: [RuleGroups.Group], elsewhere: [RuleGroups.Group]) {
        let groups = RuleGroups.groups(model.rules, order: model.catalog.profiles.map(\.ref), key: model.ruleKey)
        return (groups.filter { model.has($0.target) }, groups.filter { !model.has($0.target) })
    }

    /// Rules another rule, checked first, hides. Rules for other Macs are passed over, so they never count.
    private var hiddenRules: Set<Int> {
        Set(RuleGroups.crossings(model.rules, key: model.ruleKey, applies: model.ruleApplies).filter(\.hidesLater).map(\.later))
    }

    @ViewBuilder private var overview: some View {
        let (groups, elsewhere) = ruleGroups
        let hidden = hiddenRules
        let keys = model.modifierRules.filter(model.keyApplies)
        let otherKeys = model.modifierRules.count - keys.count
        PageHeader(title: "Link Rules",
                   subtitle: "Each link opens in the first rule that matches, checked top to bottom across every profile. Pick a profile to see and edit its rules. Everything else opens in the profile below.")
        if let err = model.rulesError {
            Banner(text: err, style: .error)
        }
        DSSection {
            if groups.isEmpty {
                VStack(alignment: .leading, spacing: DS.Space.space1) {
                    Text("No rules yet").font(DS.TextStyle.bodyStrong)
                    Text("Add one to send a site to a profile, such as domains matching example.com in Work.")
                        .foregroundStyle(DS.Palette.textSecondary)
                }
                .padding(.vertical, DS.Space.space1)
            }
            ForEach(groups, id: \.target) { g in
                ProfileRulesRow(group: g, hidden: g.positions.filter(hidden.contains).count) { show(.profile(g.target)) }
            }
            if !elsewhere.isEmpty {
                OtherMacsRow(count: elsewhere.reduce(0) { $0 + $1.positions.count }) { show(.otherMacs) }
            }
            LabeledContent("Everything else opens in") {
                ProfileMenu(selection: $model.fallback)
            }
        } footer: {
            HStack {
                AddRulesMenu(without: Set((groups + elsewhere).map(\.target))) { sheet = RulesSheet(profile: $0, addOne: true) }
                    .disabled(model.rulesError != nil)
                Spacer()
                Button("All Rules in Order") { show(.all) }
                    .buttonStyle(.dsSecondary)
                    .disabled(model.rules.isEmpty)
            }
        }
        DSSection {
            if keys.isEmpty {
                VStack(alignment: .leading, spacing: DS.Space.space1) {
                    Text("No modifier keys").font(DS.TextStyle.bodyStrong)
                    Text("Hold keys such as ⌥⌘ while you click a link to open it in a chosen profile, whatever the rules above say.")
                        .foregroundStyle(DS.Palette.textSecondary)
                }
                .padding(.vertical, DS.Space.space1)
            }
            ForEach(keys) { rule in
                KeysSentence(rule: rule)
            }
            if otherKeys > 0 {
                Text(OtherMacs.keysNote(otherKeys))
                    .font(DS.TextStyle.caption).foregroundStyle(DS.Palette.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            // The other way to choose for one click, so it sits with the
            // keys it can't share (AskWhere.problem).
            VStack(alignment: .leading, spacing: DS.Space.space1) {
                LabeledContent("Ask where a link goes") {
                    DSPicker(accessibility: "Keys that ask where a link goes", selection: $model.askWhereKeys,
                             options: [ModifierKeys()] + AskWhere.presets) { $0.isEmpty ? "Off" : "Hold \($0.symbols)" }
                        .frame(width: DS.scaled(200))
                }
                if let problem = AskWhere.problem(model.askWhereKeys, modifierRules: model.modifierRules) {
                    Text(problem).font(DS.TextStyle.caption).foregroundStyle(DS.Palette.danger)
                }
                Text("Hold these keys while you click a link in another app, such as Slack or Mail, and a small panel asks where it goes: where it was going, another Sidebar Profile's browser, or a sidebar folder to save it in. Esc cancels and the link isn't opened. Links clicked inside a browser stay in that browser. This Mac only.")
                    .font(DS.TextStyle.caption).foregroundStyle(DS.Palette.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } header: {
            Text("Modifier keys")
        } footer: {
            HStack {
                Text("Checked first, before config.ts and Link Rules. Ask where is checked before the keys above.").font(DS.TextStyle.caption)
                    .foregroundStyle(DS.Palette.textTertiary)
                Spacer()
                Button("Edit Keys…") { editingKeys = true }
                    .buttonStyle(.dsSecondary)
                    .disabled(model.rulesError != nil)
            }
        }
    }

    @ViewBuilder private var otherMacs: some View {
        let elsewhere = ruleGroups.elsewhere
        BackHeader(title: OtherMacs.title, back: backToList)
        Text(OtherMacs.explanation)
            .foregroundStyle(DS.Palette.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, -DS.Space.space4)
        DSSection {
            ForEach(elsewhere, id: \.target) { g in
                ProfileRulesRow(group: g, hidden: 0) { show(.profile(g.target)) }
            }
        }
    }

    @ViewBuilder private var allRules: some View {
        let hidden = hiddenRules
        let applies = model.ruleApplies
        BackHeader(title: "All Link Rules", back: backToList)
        Text("Every rule in the order they are checked. The first rule that matches a link decides where it opens.")
            .foregroundStyle(DS.Palette.textSecondary)
            .padding(.top, -DS.Space.space4)
        DSSection {
            ForEach(Array(model.rules.enumerated()), id: \.element.id) { i, rule in
                VStack(alignment: .leading, spacing: DS.Space.space2) {
                    RuleSentence(index: i, count: model.rules.count, rule: rule, hidden: hidden.contains(i), elsewhere: !applies(rule))
                    if !rule.backups.isEmpty {
                        // On its own line, so long profile names never squeeze the sentence above.
                        HStack(spacing: DS.Space.space2) {
                            Image(systemName: "arrow.turn.right.down").foregroundStyle(DS.Palette.textTertiary)
                            Text("On a Mac without it, in").foregroundStyle(DS.Palette.textSecondary)
                            ForEach(Array(rule.backups.enumerated()), id: \.element) { n, ref in
                                if n > 0 { Text("or").foregroundStyle(DS.Palette.textSecondary) }
                                ProfileLabel(ref: ref)
                            }
                            Spacer(minLength: 0)
                        }
                        .font(DS.TextStyle.caption)
                        .padding(.leading, DS.Space.space6)
                    }
                    UnresolvedRuleNote(rule: rule, applies: applies(rule))
                }
            }
        } footer: {
            HStack {
                Spacer()
                Button("Edit Rules…") { sheet = RulesSheet() }
                    .buttonStyle(.dsPrimary)
                    .disabled(model.rulesError != nil)
                    .keyboardShortcut("e", modifiers: .command)
            }
        }
    }
}

/// "Open domains matching example.com in ● Work", as one line.
private struct RuleSentence: View {
    let index: Int
    let count: Int
    let rule: Rule
    var hidden = false
    /// For a browser or profile this Mac doesn't have: passed over here.
    var elsewhere = false
    var body: some View {
        HStack(spacing: DS.Space.space2) {
            RuleNumber(number: index + 1, count: count)
            Group {
                Text("Open \(rule.kind.label)").foregroundStyle(DS.Palette.textSecondary)
                Text(rule.pattern).font(DS.TextStyle.bodyStrong).lineLimit(1).truncationMode(.middle)
                Text("in").foregroundStyle(DS.Palette.textSecondary)
                ProfileLabel(ref: rule.target)
            }
            .opacity(elsewhere ? 0.55 : 1)
            Spacer(minLength: 0)
            if elsewhere {
                StatusBadge(text: "Other Macs", kind: .neutral)
                    .help(OtherMacs.ruleNote)
            }
            if hidden {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(DS.Palette.warning)
                    .help("A rule above, for another profile, takes the links this rule is written for.")
                    .accessibilityLabel("Hidden by a rule above")
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// A rule's number, right-aligned in a column as wide as the list's widest
/// number, so 10 and 100 stay on one line and every row's text starts at the
/// same place.
struct RuleNumber: View {
    let number: Int
    let count: Int
    var body: some View {
        // Digits are monospaced, so zeros as wide as the count are exactly as
        // wide as the widest number in the list.
        Text(String(repeating: "0", count: String(max(count, number, 1)).count))
            .hidden()
            .overlay(alignment: .trailing) { Text("\(number)") }
            .font(DS.TextStyle.caption).monospacedDigit().lineLimit(1).fixedSize()
            .foregroundStyle(DS.Palette.textTertiary)
            .accessibilityLabel("\(number)")
    }
}

/// "Hold ⌃⌘ to open in ● Work", as one line.
private struct KeysSentence: View {
    let rule: ModifierRule
    var body: some View {
        HStack(spacing: DS.Space.space2) {
            Text("Hold").foregroundStyle(DS.Palette.textSecondary)
            Text(rule.keys.symbols).font(DS.TextStyle.bodyStrong).accessibilityLabel(rule.keys.spoken)
            Text("to open in").foregroundStyle(DS.Palette.textSecondary)
            ProfileLabel(ref: rule.target)
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }
}

private struct TestResult: View {
    let decision: Decision
    var body: some View {
        switch decision.action {
        case .refuse:
            Label(decision.reason, systemImage: "nosign").foregroundStyle(DS.Palette.textSecondary)
        case .open(let p, let arg):
            VStack(alignment: .leading, spacing: DS.Space.space1) {
                HStack(spacing: DS.Space.space2) {
                    Image(systemName: "arrow.turn.down.right").foregroundStyle(DS.Palette.textTertiary)
                    ProfileLabel(ref: p.ref)
                    Text(decision.reason).foregroundStyle(DS.Palette.textSecondary).lineLimit(2)
                }
                Text(arg).font(DS.TextStyle.code).foregroundStyle(DS.Palette.textTertiary)
                    .textSelection(.enabled).lineLimit(2).truncationMode(.middle)
            }
        }
    }
}

// MARK: Profiles

struct ProfilesPage: View {
    @EnvironmentObject var model: AppModel
    @State private var editing = ProcessInfo.processInfo.environment["BETTERLINK_SHEET"] == "profiles"

    var body: some View {
        PageForm {
            PageHeader(title: "Profiles",
                           subtitle: "The browsers and profiles your rules can open links in.")
            if !model.catalog.hasProfilesToChoose {
                Banner(text: "No profiles yet. Allow browser data access under Permissions and betterlink finds them, or add them by hand.",
                       style: .info)
            }
            ForEach(groupedProfiles(model.catalog.profiles), id: \.browser) { group in
                DSSection(model.browserName(group.browser)) {
                    ForEach(group.profiles) { p in
                        HStack(spacing: DS.Space.space2) {
                            ProfileLabel(ref: p.ref, showBrowser: false)
                            Spacer()
                            if !p.directory.isEmpty && p.directory != p.name {
                                Text(p.directory).font(DS.TextStyle.caption).foregroundStyle(DS.Palette.textTertiary)
                            }
                            if p.directory.isEmpty {
                                Text("No profiles").font(DS.TextStyle.caption).foregroundStyle(DS.Palette.textTertiary)
                            }
                        }
                    }
                }
            }
            DSSection {
                EmptyView()
            } footer: {
                HStack {
                    Text(model.browserAccess.values.contains(.readable)
                         ? "betterlink keeps this list in step with your browsers."
                         : "Without browser data access, add profiles by hand.")
                        .font(DS.TextStyle.caption).foregroundStyle(DS.Palette.textTertiary)
                    Spacer()
                    Button("Edit Profiles…") { editing = true }.disabled(model.rulesError != nil)
                }
            }
        }
        .sheet(isPresented: $editing) {
            ProfilesEditor(initial: model.catalog.profiles.filter { !$0.directory.isEmpty }) { editing = false }
                .environmentObject(model)
        }
    }
}

// MARK: Permissions

struct PermissionsPage: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject private var sidebar = SidebarController.shared

    var body: some View {
        PageForm {
            PageHeader(title: "Permissions",
                           subtitle: "What betterlink needs from macOS, and why. Only the default browser is required.")
            DSSection {
                PermissionRow(title: "Default browser",
                              why: "Links you click in other apps come to betterlink first, so it can send them to the right profile. Required.",
                              badge: model.isDefaultBrowser ? StatusBadge(text: "Allowed", kind: .success, symbol: "checkmark")
                                                            : StatusBadge(text: "Not set", kind: .warning)) {
                    if !model.isDefaultBrowser { Button("Make Default Browser") { model.makeDefaultBrowser() }.buttonStyle(.dsPrimary) }
                }
            }
            DSSection {
                PermissionRow(title: "Browser data",
                              why: "Lets betterlink read each browser's list of profiles, so new profiles show up by themselves. "
                                 + "macOS calls this Full Disk Access. Optional: without it, add profiles by hand.",
                              badge: browserDataBadge) {
                    Button("Open Privacy Settings") { model.openFullDiskAccessSettings() }
                }
                ForEach(model.browsers.filter { $0.family != .plain }) { b in
                    let access = model.browserAccess[b.bundleId] ?? .missing
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text(b.name).foregroundStyle(DS.Palette.textSecondary)
                            Spacer()
                            switch access {
                            case .readable: StatusBadge(text: access.badge(fullDiskAccess: model.fullDiskAccess), kind: .success, symbol: "checkmark")
                            case .missing: StatusBadge(text: access.badge(fullDiskAccess: model.fullDiskAccess), kind: .neutral)
                            default: StatusBadge(text: access.badge(fullDiskAccess: model.fullDiskAccess), kind: .warning)
                            }
                        }
                        if let why = access.explanation(browser: b.name, fullDiskAccess: model.fullDiskAccess) {
                            Text(why).font(DS.TextStyle.caption).foregroundStyle(DS.Palette.textTertiary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(.leading, DS.Space.space4)
                }
            } footer: {
                Text(fullDiskAccessNote)
                    .font(DS.TextStyle.caption).foregroundStyle(DS.Palette.textTertiary)
            }
            // The sidebar's one permission, here too so this page lists all of
            // them; the Sidebar page asks for it where it is needed.
            DSSection {
                PermissionRow(title: "Accessibility",
                              why: "Lets the sidebar follow and resize your browser windows and collapse the browser's own tab strip. "
                                 + "Optional: only the sidebar needs it. macOS asks you to allow betterlink in System Settings.",
                              badge: accessibilityBadge) {
                    if !sidebar.trusted { Button("Allow…") { sidebar.requestTrust() } }
                }
            }
        }
        .onAppear { model.refreshPermissions() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.refreshPermissions()
        }
    }

    private var accessibilityBadge: StatusBadge {
        if sidebar.trusted { return StatusBadge(text: "Allowed", kind: .success, symbol: "checkmark") }
        return sidebar.enabled ? StatusBadge(text: "Not allowed", kind: .warning) : StatusBadge(text: "Optional", kind: .neutral)
    }

    private var browserDataBadge: StatusBadge {
        let states = model.browsers.filter { $0.family != .plain }.compactMap { model.browserAccess[$0.bundleId] }
        if let bad = states.first(where: { $0 != .readable && $0 != .missing }) {
            return StatusBadge(text: bad.badge(fullDiskAccess: model.fullDiskAccess), kind: .warning)
        }
        if states.contains(.readable) { return StatusBadge(text: "Allowed", kind: .success, symbol: "checkmark") }
        return StatusBadge(text: "Optional", kind: .neutral)
    }

    private var fullDiskAccessNote: String {
        let fda = switch model.fullDiskAccess {
        case true?: "Full Disk Access: on. "
        case false?: "Full Disk Access: off. "
        case nil: ""   // no probe could tell; saying "unknown" only worries people
        }
        return fda + "After changing it in System Settings, come back here; betterlink checks again when the window is active."
    }
}

/// One permission: what it is, why, its status, and the control that fixes it.
private struct PermissionRow<Action: View>: View {
    let title: String
    let why: String
    let badge: StatusBadge
    @ViewBuilder let action: Action
    var body: some View {
        HStack(alignment: .center, spacing: DS.Space.space4) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: DS.Space.space2) {
                    Text(title).font(DS.TextStyle.bodyStrong)
                    badge
                }
                Text(why).foregroundStyle(DS.Palette.textSecondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: DS.Space.space2)
            action
        }
        .padding(.vertical, DS.Space.space1)
    }
}

// MARK: config.ts

struct ConfigPage: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        PageForm {
            PageHeader(title: "config.ts",
                           subtitle: "Optional rules written in TypeScript, for anything Link Rules can't express. config.ts runs first; return undefined to let Link Rules decide.")
            DSSection("Status") {
                switch model.configStatus {
                case .absent:
                    LabeledContent("config.ts") { StatusBadge(text: "Not created", kind: .neutral) }
                case .loading:
                    LabeledContent("config.ts") { ProgressView().controlSize(.small) }
                case .loaded(let date):
                    LabeledContent("config.ts") {
                        HStack {
                            Text("Checked \(date.formatted(date: .omitted, time: .shortened))")
                                .font(DS.TextStyle.caption).foregroundStyle(DS.Palette.textTertiary)
                            StatusBadge(text: "Running", kind: .success, symbol: "checkmark")
                        }
                    }
                case .failed(let msg, let previous):
                    LabeledContent("config.ts") { StatusBadge(text: "Not loaded", kind: .warning) }
                    Banner(text: previous ? "The last version that worked is still running." : "Links skip config.ts until it's fixed.",
                           style: .warning)
                    Text(msg).font(DS.TextStyle.code).foregroundStyle(DS.Palette.text).textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            DSSection {
                LabeledContent("File") {
                    Text(model.paths.configFile.path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
                        .font(DS.TextStyle.code).foregroundStyle(DS.Palette.textTertiary).textSelection(.enabled)
                        .lineLimit(1).truncationMode(.middle)
                }
            } footer: {
                HStack {
                    Spacer()
                    Button("Reload") { model.reloadConfig(force: true) }
                    Button("Show in Finder") { model.revealConfig() }.disabled(model.configStatus == .absent)
                    Button(model.configStatus == .absent ? "Create config.ts" : "Open in Editor") { model.editConfig() }
                        .buttonStyle(.dsPrimary)
                }
            }
            DSSection("Example") {
                Text("""
                // Links from Slack to example.com open in Chrome's Work profile.
                export default function route(link: Link): Target | undefined {
                  const fromSlack = link.opener === "com.tinyspeck.slackmacgap";
                  if (fromSlack && link.host.endsWith("example.com")) {
                    return { browser: "Google Chrome", profile: "Work" };
                  }
                  return undefined;
                }
                """)
                .font(DS.TextStyle.code).foregroundStyle(DS.Palette.textSecondary).textSelection(.enabled)
            }
        }
    }
}

// MARK: General

struct GeneralPage: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject private var updater = Updater.shared
    var body: some View {
        PageForm {
            PageHeader(title: "General", subtitle: "How betterlink runs on this Mac, how it looks, what it shows you, what it shares, and how it updates.")
            DSSection("Always running") {
                Toggle(isOn: Binding(get: { model.opensAtLogin }, set: { model.setOpensAtLogin($0) })) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Open at login")
                        Text("The first link after a restart opens without a pause, and held keys are seen in time. macOS lists betterlink under Login Items.")
                            .font(DS.TextStyle.caption).foregroundStyle(DS.Palette.textTertiary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Toggle("Show betterlink in the menu bar", isOn: $model.showsMenuBarIcon)
                Text(model.showsMenuBarIcon
                     ? "The icon opens this window and lists recent links. Closing the window (⌘W or the red button) keeps betterlink running."
                     : "betterlink keeps running and routing links. To get back here, open betterlink again from Spotlight, Launchpad or Finder.")
                    .font(DS.TextStyle.caption).foregroundStyle(DS.Palette.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Spacer()
                    Button("Quit betterlink") { NSApp.terminate(nil) }
                }
            }
            DSSection("Appearance") {
                LabeledContent("Text size") {
                    DSPicker(accessibility: "Text size", selection: $model.textSize,
                             options: TextSize.allCases) { $0.title }
                        .frame(width: DS.scaled(200))
                }
                Text("How large the words are in this window and in the sidebar beside your browser. Rows, buttons and icons are drawn to match, and the change shows at once. This Mac only.")
                    .font(DS.TextStyle.caption).foregroundStyle(DS.Palette.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            DSSection("See where links go") {
                Toggle("Show a toast naming the profile a link opened in", isOn: $model.showsLinkToast)
                LabeledContent("Position") {
                    DSPicker(accessibility: "Toast position", selection: $model.linkToastPosition,
                             options: LinkToast.Position.allCases) { $0.label }
                        .frame(width: DS.scaled(200))
                }
                .disabled(!model.showsLinkToast)
                HStack {
                    Text("A small badge with the profile and what chose it: modifier keys, config.ts or a Link Rule. Links that open in the fallback show none. This Mac only.")
                        .font(DS.TextStyle.caption).foregroundStyle(DS.Palette.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button("Preview") { model.previewLinkToast() }.disabled(!model.showsLinkToast)
                }
                Toggle(isOn: $model.showLog) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Show the Log page")
                        Text("Under Advanced, it lists every link and where it went. Kept in memory only and cleared when betterlink quits.")
                            .font(DS.TextStyle.caption).foregroundStyle(DS.Palette.textTertiary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            DSSection("Privacy") {
                Toggle("Share anonymous usage stats", isOn: $model.sharesUsageStats)
                Text(UsageStats.appID(info: Bundle.main.infoDictionary ?? [:]) == nil
                     ? "This build has no stats key, so it sends nothing. Release builds send one anonymous note a day unless this is off."
                     : "Once a day betterlink sends one anonymous note: its version, the macOS version, which features are on, and counts rounded into ranges. Never a link, a page title, a profile name or anything about you. Turning it off stops it at once and forgets this Mac's random id.")
                    .font(DS.TextStyle.caption).foregroundStyle(DS.Palette.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Spacer()
                    Link("Everything It Sends", destination: URL(string: "https://github.com/wkoutre/betterlink/blob/main/docs/analytics.md")!)
                }
            }
            DSSection("Updates") {
                Toggle("Check for updates automatically", isOn: $updater.automaticallyChecks)
                Toggle("Install updates automatically", isOn: $updater.installsAutomatically)
                    .disabled(!updater.isAvailable || !updater.automaticallyChecks)
                Text(updater.isAvailable
                     ? "Once an hour betterlink asks GitHub whether a newer version is out. It sends nothing about you or your links. Every update is checked against betterlink's signing key before it installs. Installing automatically downloads it in the background and restarts betterlink the next time you leave the Mac alone for two minutes; otherwise it asks first, from the menu bar menu."
                     : "This build has no update key, so it doesn't check for updates. Release builds do.")
                    .font(DS.TextStyle.caption).foregroundStyle(DS.Palette.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Text("Version \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?")")
                        .font(DS.TextStyle.caption).foregroundStyle(DS.Palette.textSecondary)
                    if let ready = updater.readyVersion {
                        Text("· \(ready) is ready")
                            .font(DS.TextStyle.caption).foregroundStyle(DS.Palette.textSecondary)
                    }
                    Spacer()
                    if updater.readyVersion != nil {
                        Button("Restart to Update") { updater.restartToUpdate() }
                    } else {
                        Button("Check Now") { updater.checkNow() }.disabled(!updater.isAvailable)
                    }
                }
            }
            // The license last: it isn't how betterlink runs.
            ProSection()
        }
    }
}

// MARK: Log

struct LogPage: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        PageForm {
            PageHeader(title: "Log", subtitle: "Every link betterlink handled, newest first. Kept in memory only.")
            DSSection {
                if model.log.entries.isEmpty {
                    Text("Nothing yet. Click a link in any app.").foregroundStyle(DS.Palette.textSecondary)
                }
                ForEach(model.log.entries.reversed()) { e in
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: DS.Space.space2) {
                            Text(e.date.formatted(date: .omitted, time: .standard)).monospacedDigit()
                            if let opener = e.opener { Text(opener) }
                            Spacer()
                            if let p = e.profileName { Text(p).fontWeight(.medium).foregroundStyle(DS.Palette.textSecondary) }
                        }
                        .font(DS.TextStyle.caption).foregroundStyle(DS.Palette.textTertiary)
                        if let link = e.link {
                            Text(link).font(DS.TextStyle.code).lineLimit(1).truncationMode(.middle)
                        }
                        Text(e.message).foregroundStyle(DS.Palette.textSecondary)
                    }
                    .textSelection(.enabled)
                    .padding(.vertical, 2)
                }
            } footer: {
                HStack { Spacer(); Button("Clear") { model.clearLog() }.disabled(model.log.entries.isEmpty) }
            }
        }
    }
}

// MARK: About

struct AboutPage: View {
    var body: some View {
        PageForm {
            DSSection {
                HStack(spacing: DS.Space.space4) {
                    Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: DS.scaled(72), height: DS.scaled(72))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("betterlink").font(DS.TextStyle.title1).tracking(DS.TextStyle.title1Tracking)
                        Text("Version \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?")")
                            .foregroundStyle(DS.Palette.textSecondary)
                        Text("Every link, in the right browser and profile.").foregroundStyle(DS.Palette.textTertiary)
                    }
                }
                .padding(.vertical, DS.Space.space2)
            }
            TourAboutSection()
            DSSection("Privacy") {
                Text("betterlink never sends your links, page titles or profile names anywhere, and keeps the links you open in memory only. It goes online only to check GitHub for updates, to check a betterlink Pro key with Polar, and to send the anonymous usage note General › Privacy describes, which you can turn off.")
                    .fixedSize(horizontal: false, vertical: true)
            }
            DSSection("Acknowledgements") {
                LabeledContent("Finch", value: "MIT License. betterlink started as a fork.")
                LabeledContent("TypeScript 6.0.3", value: "Apache License 2.0. Bundled to check config.ts.")
                LabeledContent("Finicky", value: "MIT License. Browser bundle ids and data folders.")
            }
        }
    }
}

// MARK: Agents

struct AgentsPage: View {
    @EnvironmentObject var model: AppModel
    @State private var copied = false
    @State private var skillCopied = false

    /// Installs skills/betterlink/SKILL.md from the public repo for the person's agents
    /// (Claude Code, Codex, Cursor and others), with https://github.com/vercel-labs/skills.
    static let skillCommand = "npx skills add wkoutre/betterlink"

    var body: some View {
        PageForm {
            PageHeader(title: "Agents",
                       subtitle: "Let a coding agent such as Claude Code or Codex set up betterlink for you. It can change everything this window can.")
            DSSection {
                HStack(alignment: .center, spacing: DS.Space.space4) {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: DS.Space.space2) {
                            Text("betterlink command").font(DS.TextStyle.bodyStrong)
                            installBadge
                        }
                        Text(installDetail)
                            .foregroundStyle(DS.Palette.textSecondary).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: DS.Space.space2)
                    switch model.commandInstall {
                    case .installed:
                        Button("Uninstall") { model.uninstallCommand() }.buttonStyle(.dsGhost)
                    case .notInstalled:
                        Button("Install Command") { model.installCommand() }.buttonStyle(.dsPrimary)
                    case .pointsElsewhere:
                        Button("Reinstall") { model.installCommand() }.buttonStyle(.dsPrimary)
                    case .blocked:
                        EmptyView()
                    }
                }
                LabeledContent("Path") {
                    Text(model.commandLink.path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
                        .font(DS.TextStyle.code).foregroundStyle(DS.Palette.textSecondary).textSelection(.enabled)
                }
            } header: {
                Text("Command")
            } footer: {
                Text("The command ships inside betterlink. Installing links it into ~/.local/bin; if your shell can't find it, add ~/.local/bin to your PATH, or use the full path, as the prompt below does.")
                    .font(DS.TextStyle.caption).foregroundStyle(DS.Palette.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            DSSection {
                Text(model.agentPrompt)
                    .font(DS.TextStyle.code)
                    .foregroundStyle(DS.Palette.text)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Text("Paste this into your agent's chat to start.")
                        .font(DS.TextStyle.caption).foregroundStyle(DS.Palette.textTertiary)
                    Spacer()
                    Button { copy() } label: {
                        Label(copied ? "Copied" : "Copy Prompt", systemImage: copied ? "checkmark" : "doc.on.doc")
                    }
                    .buttonStyle(.dsPrimary)
                    .keyboardShortcut("c", modifiers: [.command, .shift])
                }
            } header: {
                Text("Prompt")
            }
            DSSection {
                if !model.hasBundledSkill {
                    Text("This build doesn't carry the skill. Use the command below instead.")
                        .foregroundStyle(DS.Palette.textSecondary)
                } else if model.skillRows.isEmpty {
                    Text("No coding agent found on this Mac. Once Claude Code, Codex, Cursor or another agent has run here, it shows up in this list.")
                        .foregroundStyle(DS.Palette.textSecondary).fixedSize(horizontal: false, vertical: true)
                } else {
                    ForEach(model.skillRows) { row in
                        HStack(alignment: .center, spacing: DS.Space.space4) {
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: DS.Space.space2) {
                                    Text(row.agent.name).font(DS.TextStyle.bodyStrong)
                                    skillBadge(row.state)
                                }
                                Text(row.folder).font(DS.TextStyle.code).foregroundStyle(DS.Palette.textSecondary)
                                    .textSelection(.enabled).lineLimit(1).truncationMode(.middle)
                            }
                            Spacer(minLength: DS.Space.space2)
                            switch row.state {
                            case .installed: Button("Remove") { model.removeSkill(row.agent) }.buttonStyle(.dsGhost)
                            case .outdated: Button("Update") { model.installSkill([row.agent]) }
                            case .missing: Button("Install") { model.installSkill([row.agent]) }
                            case .other: EmptyView()
                            }
                        }
                    }
                    HStack {
                        Text("Your agent then knows betterlink in every chat, and installs it on a Mac that doesn't have it.")
                            .font(DS.TextStyle.caption).foregroundStyle(DS.Palette.textTertiary)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer()
                        Button("Install Skill") { model.installSkill(model.skillToInstall) }
                            .buttonStyle(.dsPrimary)
                            .disabled(model.skillToInstall.isEmpty)
                    }
                }
            } header: {
                Text("Skill")
            } footer: {
                HStack(alignment: .firstTextBaseline, spacing: DS.Space.space2) {
                    Text("For another agent or Mac, run \(AgentsPage.skillCommand) in Terminal.")
                        .font(DS.TextStyle.caption).foregroundStyle(DS.Palette.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button { copySkill() } label: {
                        Label(skillCopied ? "Copied" : "Copy Command", systemImage: skillCopied ? "checkmark" : "doc.on.doc")
                    }
                    .buttonStyle(.dsGhost)
                }
            }
            DSSection("What agents can do") {
                ForEach(AgentCapabilities.rows, id: \.commands) { item in
                    HStack(alignment: .firstTextBaseline, spacing: DS.Space.space3) {
                        Text(item.commands).font(DS.TextStyle.code).foregroundStyle(DS.Palette.text)
                            .frame(width: DS.scaled(190), alignment: .leading).fixedSize(horizontal: false, vertical: true)
                        Text(item.what).foregroundStyle(DS.Palette.textSecondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .onAppear { model.refreshCommandInstall(); model.refreshSkill() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.refreshCommandInstall()
            model.refreshSkill()
        }
    }

    private var installBadge: StatusBadge {
        switch model.commandInstall {
        case .installed: StatusBadge(text: "Installed", kind: .success, symbol: "checkmark")
        case .notInstalled: StatusBadge(text: "Not installed", kind: .neutral)
        case .pointsElsewhere: StatusBadge(text: "Points elsewhere", kind: .warning)
        case .blocked: StatusBadge(text: "Name taken", kind: .warning)
        }
    }

    private func skillBadge(_ state: AgentSkill.State) -> StatusBadge {
        switch state {
        case .installed: StatusBadge(text: "Installed", kind: .success, symbol: "checkmark")
        case .outdated: StatusBadge(text: "Older version", kind: .warning)
        case .missing: StatusBadge(text: "Not installed", kind: .neutral)
        case .other: StatusBadge(text: "Another skill named betterlink", kind: .warning)
        }
    }

    private var installDetail: String {
        switch model.commandInstall {
        case .installed: "Agents (and you) can run betterlink in Terminal."
        case .notInstalled: "Link the command into ~/.local/bin so agents can run betterlink."
        case .pointsElsewhere(let p): "The link points at \(p.replacingOccurrences(of: NSHomeDirectory(), with: "~")). Reinstall to point it at this copy."
        case .blocked: "Something that isn't betterlink's link is already at ~/.local/bin/betterlink, so betterlink leaves it alone."
        }
    }

    private func copySkill() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(AgentsPage.skillCommand, forType: .string)
        skillCopied = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { skillCopied = false }
    }

    private func copy() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(model.agentPrompt, forType: .string)
        copied = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { copied = false }
    }
}
