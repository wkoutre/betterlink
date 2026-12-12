import BetterlinkCore
import SwiftUI

// Link Rules, one profile at a time. The rules are still one list checked
// top to bottom, so a profile's page keeps each rule's number in that list
// and says where a rule for another profile decides first.

/// "● Brave Work   ⚠ 1 hidden   12 rules  ›", a row that opens the profile's rules.
struct ProfileRulesRow: View {
    let group: RuleGroups.Group
    /// How many of the profile's rules another profile's rule hides.
    let hidden: Int
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(spacing: DS.Space.space2) {
                ProfileLabel(ref: group.target)
                Spacer(minLength: DS.Space.space2)
                if hidden > 0 {
                    Label("\(hidden) hidden", systemImage: "exclamationmark.triangle.fill")
                        .font(DS.TextStyle.caption)
                        .foregroundStyle(DS.Palette.warning)
                        .help("A rule for another profile, checked first, takes the links \(hidden == 1 ? "one of these rules is" : "\(hidden) of these rules are") written for.")
                }
                Text(group.positions.count == 1 ? "1 rule" : "\(group.positions.count) rules")
                    .monospacedDigit()
                    .foregroundStyle(DS.Palette.textSecondary)
                Image(systemName: "chevron.right")
                    .font(.system(size: DS.text(11), weight: .semibold))
                    .foregroundStyle(DS.Palette.textTertiary)
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint("Shows this profile's rules")
    }
}

/// "Rules for Other Macs   3 rules  ›": rules for a browser or profile this
/// Mac doesn't have, kept out of the way in one row (OtherMacs).
struct OtherMacsRow: View {
    let count: Int
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(spacing: DS.Space.space2) {
                Image(systemName: "laptopcomputer.and.arrow.down")
                    .foregroundStyle(DS.Palette.textTertiary)
                    .accessibilityHidden(true)
                Text(OtherMacs.title).foregroundStyle(DS.Palette.textSecondary)
                Spacer(minLength: DS.Space.space2)
                Text(count == 1 ? "1 rule" : "\(count) rules")
                    .monospacedDigit()
                    .foregroundStyle(DS.Palette.textTertiary)
                Image(systemName: "chevron.right")
                    .font(.system(size: DS.text(11), weight: .semibold))
                    .foregroundStyle(DS.Palette.textTertiary)
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Rules synced from your other Macs for a browser or profile this Mac doesn't have. Links pass them over here.")
        .accessibilityElement(children: .combine)
        .accessibilityHint("Shows the rules this Mac passes over")
    }
}

/// "+ Add Rules for…": the profiles that have no rules yet.
struct AddRulesMenu: View {
    @EnvironmentObject var model: AppModel
    let without: Set<ProfileRef>
    let add: (ProfileRef) -> Void

    var body: some View {
        let choices = model.catalog.profiles.filter { !without.contains($0.ref) }
        DSSelect(accessibility: "Add rules for a profile") {
            ForEach(groupedProfiles(choices), id: \.browser) { group in
                Section(model.browserName(group.browser)) {
                    ForEach(group.profiles) { p in
                        Button { add(p.ref) } label: {
                            Label { Text(p.name) } icon: { Image(nsImage: dotImage(p.swiftUIColor)) }
                        }
                    }
                }
            }
        } label: {
            Label("Add Rules for…", systemImage: "plus")
        }
        .fixedSize()
        .disabled(choices.isEmpty)
        .help(choices.isEmpty ? "Every profile has rules. Open one to add more." : "Start rules for a profile that has none yet.")
    }
}

/// A page title with a way back to the profile list. ⌘[ is the window's Back
/// (the Go menu, WindowNavigator), which lands in the same place after a
/// profile was opened from the list.
struct BackHeader<Leading: View>: View {
    let title: String
    let back: () -> Void
    @ViewBuilder var leading: Leading

    var body: some View {
        HStack(spacing: DS.Space.space2) {
            Button(action: back) {
                Image(systemName: "chevron.left")
                    .font(.system(size: DS.text(13), weight: .semibold))
                    .foregroundStyle(DS.Palette.accentText)
                    .frame(width: DS.scaled(24), height: DS.scaled(24))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Back to Link Rules")
            .accessibilityLabel("Back to Link Rules")
            leading
            Text(title).font(DS.TextStyle.title2).tracking(DS.TextStyle.title2Tracking)
                .foregroundStyle(DS.Palette.text)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
        }
        .padding(.leading, -DS.Space.space1)
    }
}

extension BackHeader where Leading == EmptyView {
    init(title: String, back: @escaping () -> Void) {
        self.init(title: title, back: back) { EmptyView() }
    }
}

/// One profile's rules, each with its number in the full order and a note
/// where a rule for another profile shares its links.
struct ProfileRulesDetail: View {
    @EnvironmentObject var model: AppModel
    let target: ProfileRef
    let back: () -> Void
    let edit: () -> Void
    let showAll: () -> Void

    var body: some View {
        let rules = model.rules
        let crossings = RuleGroups.crossings(rules, key: model.ruleKey, applies: model.ruleApplies)
        let here = model.has(target)
        let mine = rules.indices.filter { model.ruleKey(rules[$0]) == target }
        let profile = model.catalog.profile(target)
        let name = profile?.name ?? target.directory
        // Safari's one profile is named "Safari": say it once.
        let browser = model.browserName(target.browser)
        let place = name == browser ? browser : "\(browser) \(name)"
        VStack(alignment: .leading, spacing: DS.Space.space6) {
            VStack(alignment: .leading, spacing: 4) {
                BackHeader(title: name, back: back) {
                    ProfileDot(color: profile?.swiftUIColor ?? DS.Palette.textPlaceholder)
                }
                Text(here
                     ? "Links that match one of these rules open in \(place). Each number is the rule's place in the full order: a rule for another profile with a lower number is checked first."
                     : OtherMacs.profileNote(place))
                    .foregroundStyle(DS.Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.bottom, DS.Space.space2)
            DSSection {
                ForEach(mine, id: \.self) { i in
                    ProfileRuleRow(index: i, rules: rules, target: target,
                                   crossings: crossings.filter { $0.earlier == i || $0.later == i })
                }
            } footer: {
                HStack {
                    Button("All Rules in Order", action: showAll).buttonStyle(.dsSecondary)
                    Spacer()
                    Button("Edit Rules…", action: edit)
                        .buttonStyle(.dsPrimary)
                        .disabled(model.rulesError != nil)
                        .keyboardShortcut("e", modifiers: .command)
                }
            }
        }
    }
}

/// "3  Open domains matching app.example.com", then a line for each rule
/// of another profile that can take the same links.
private struct ProfileRuleRow: View {
    @EnvironmentObject var model: AppModel
    let index: Int
    let rules: [Rule]
    /// The profile whose page this is.
    let target: ProfileRef
    let crossings: [RuleGroups.Crossing]

    var body: some View {
        let rule = rules[index]
        VStack(alignment: .leading, spacing: DS.Space.space2) {
            HStack(spacing: DS.Space.space2) {
                RuleNumber(number: index + 1, count: rules.count)
                Text("Open \(rule.kind.label)").foregroundStyle(DS.Palette.textSecondary)
                Text(rule.pattern).font(DS.TextStyle.bodyStrong).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .combine)
            OtherProfilesNote(rule: rule, here: target)
            // A synced rule whose profile this Mac lacks (docs/sync.md, Rules on another Mac).
            UnresolvedRuleNote(rule: rule, applies: model.ruleApplies(rule))
            ForEach(crossings, id: \.self) { x in
                note(x, rule: rule)
                    // Under the sentence, past the number column.
                    .padding(.leading, DS.Space.space6)
            }
        }
    }

    @ViewBuilder private func note(_ x: RuleGroups.Crossing, rule: Rule) -> some View {
        let isLater = x.later == index
        let other = isLater ? x.earlier : x.later
        let them = Text("rule \(other + 1) for \(profileText(model.ruleKey(rules[other])))")
        let link = Text(Self.short(x.example)).font(DS.TextStyle.code)
        HStack(alignment: .firstTextBaseline, spacing: DS.Space.space2) {
            switch (isLater, x.hidesLater) {
            case (true, true):
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(DS.Palette.warning)
                Text("Hidden: \(them) is checked first and opens \(link) there.")
                    .foregroundStyle(DS.Palette.text)
                Spacer(minLength: DS.Space.space2)
                Button("Move Above Rule \(other + 1)") { model.moveRule(rule.id, above: rules[other].id) }
                    .buttonStyle(.dsSecondary)
                    .disabled(model.rulesError != nil)
            case (true, false):
                Image(systemName: "arrow.turn.left.up").foregroundStyle(DS.Palette.textTertiary)
                Text("Except what \(them) takes first, such as \(link).")
                    .foregroundStyle(DS.Palette.textSecondary)
            case (false, true):
                Image(systemName: "arrow.turn.right.down").foregroundStyle(DS.Palette.textTertiary)
                Text("Checked before \(them), so it also takes \(link).")
                    .foregroundStyle(DS.Palette.textSecondary)
            case (false, false):
                Image(systemName: "arrow.turn.right.down").foregroundStyle(DS.Palette.textTertiary)
                Text("Keep it above \(them), which matches \(link) too.")
                    .foregroundStyle(DS.Palette.textSecondary)
            }
        }
        .font(DS.TextStyle.caption)
        .fixedSize(horizontal: false, vertical: true)
    }

    /// "● Personal" with the profile's colour.
    private func profileText(_ ref: ProfileRef) -> Text {
        let p = model.catalog.profile(ref)
        return Text("\(Text("●").foregroundStyle(p?.swiftUIColor ?? DS.Palette.textPlaceholder)) \(Text(p?.name ?? ref.directory).fontWeight(.semibold))")
    }

    /// "https://app.example.com/" -> "app.example.com".
    static func short(_ href: String) -> String {
        var s = href
        if s.hasPrefix("https://") { s.removeFirst(8) }
        if s.hasSuffix("/"), s.firstIndex(of: "/") == s.index(before: s.endIndex) { s.removeLast() }
        return s
    }
}

/// Under a rule with more than one profile, on the page of the one it uses
/// here: which profiles come first on a Mac that has them, and which take
/// over on a Mac that doesn't have this one.
private struct OtherProfilesNote: View {
    @EnvironmentObject var model: AppModel
    let rule: Rule
    let here: ProfileRef
    var body: some View {
        let targets = rule.targets
        if targets.count > 1, let at = targets.firstIndex(of: here) {
            let before = targets[..<at], after = targets[(at + 1)...]
            VStack(alignment: .leading, spacing: 2) {
                if !before.isEmpty {
                    line("arrow.uturn.up", "Opens here because this Mac doesn't have", Array(before))
                }
                if !after.isEmpty {
                    line("arrow.turn.right.down", "On a Mac without this profile, opens in", Array(after))
                }
            }
            .padding(.leading, DS.Space.space6)
        }
    }

    private func line(_ symbol: String, _ lead: String, _ refs: [ProfileRef]) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: DS.Space.space2) {
            Image(systemName: symbol).foregroundStyle(DS.Palette.textTertiary)
            Text(lead).foregroundStyle(DS.Palette.textSecondary)
            ForEach(Array(refs.enumerated()), id: \.element) { i, ref in
                if i > 0 { Text("or").foregroundStyle(DS.Palette.textSecondary) }
                ProfileLabel(ref: ref)
            }
        }
        .font(DS.TextStyle.caption)
    }
}

/// Under a rule this Mac passes over: a synced rule whose profile this Mac
/// lacks (docs/sync.md, Rules on another Mac), named as the other Mac knows
/// it, or a rule for a browser this Mac doesn't have (OtherMacs).
struct UnresolvedRuleNote: View {
    let rule: Rule
    /// Whether the rule names a profile this Mac has (AppModel.ruleApplies).
    let applies: Bool
    var leading: CGFloat = DS.Space.space6
    @ObservedObject private var sync = SyncController.shared
    var body: some View {
        if let text = sync.unresolvedRules.contains(rule.id) ? SyncLocal.missingProfileNote(madeFor: sync.missingProfiles[rule.id])
            : applies ? nil : OtherMacs.ruleNote {
            Text(text)
                .font(DS.TextStyle.caption).foregroundStyle(DS.Palette.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.leading, leading)
        }
    }
}
