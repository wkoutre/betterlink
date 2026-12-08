import AppKit
import BetterlinkCore
import SwiftUI
import UniformTypeIdentifiers

/// The Default Apps page's state: the saved choices and how this Mac follows
/// them. Every change goes through BetterlinkCore's DefaultApps, as
/// `betterlink default-apps` does, off the main thread: macOS shows its own
/// Use or Keep dialog first, and the change waits for the answer.
@MainActor
final class DefaultAppsModel: ObservableObject {
    static let shared = DefaultAppsModel()

    @Published private(set) var entries: [DefaultApps.Entry] = []
    @Published private(set) var loadError: String?
    /// What macOS is asking about while its dialog is up.
    @Published private(set) var waiting: String?
    /// The last change's result, shown above the list until dismissed.
    @Published var result: (text: String, failed: Bool)?

    private var service: DefaultApps { DefaultApps(folder: SettingsFolder.resolve(), system: DefaultAppsMac()) }

    private init() {
        // A default changed in Finder's Get Info or another app shows when betterlink comes back.
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
            Task { @MainActor in DefaultAppsModel.shared.reload() }
        }
        reload()
    }

    /// Choices from another Mac (Sync) or the CLI that this Mac doesn't follow yet.
    var notApplied: [DefaultApps.Entry] { entries.filter { $0.status == .notApplied } }

    func reload() {
        do {
            entries = try service.entries()
            loadError = nil
        } catch {
            entries = []
            loadError = "\(error)"
        }
    }

    func set(_ target: DefaultAppTarget, app: InstalledApp) {
        run("Opening \(target.label) in \(app.name)") { svc in
            let r = try svc.set(target, app: app.bundleId)
            return r.alreadySet ? "\(target.label) already opened in \(app.name). Saved for your other Macs."
                                : "\(target.label) now opens in \(app.name)."
        }
    }

    func remove(_ e: DefaultApps.Entry, restore: Bool) {
        let t = e.choice.target
        run(restore ? "Putting back \(e.previous?.name ?? "the earlier app") for \(t.label)" : nil) { svc in
            let r = try svc.remove(t, restore: restore)
            if let p = r.restoreProblem { throw DefaultAppsError(p + " betterlink no longer keeps an app for \(t.label).") }
            return r.restored.map { "\(t.label) opens in \($0.name) again." } ?? "betterlink no longer keeps an app for \(t.label)."
        }
    }

    func apply(_ only: DefaultAppTarget? = nil) {
        run(only.map { "Applying \($0.label)" } ?? "Applying your default apps") { svc in
            let results = try svc.apply(only: only)
            let problems = results.compactMap { r in r.problem.map { "\(r.entry.choice.target.label): \($0)" } }
            let changed = results.filter { $0.outcome == .changed }.count
            if !problems.isEmpty, changed == 0 { throw DefaultAppsError(problems.joined(separator: " ")) }
            let done = changed == 1 ? "1 default app applied." : "\(changed) default apps applied."
            return ([done] + problems).joined(separator: " ")
        }
    }

    /// One change at a time: macOS asks about each.
    private func run(_ asking: String?, _ work: @escaping @Sendable (DefaultApps) throws -> String) {
        guard waiting == nil else { return }
        waiting = asking ?? ""
        result = nil
        let svc = service
        Task.detached {
            let outcome: Result<String, any Error> = Result { try work(svc) }
            await MainActor.run {
                let model = DefaultAppsModel.shared
                model.waiting = nil
                switch outcome {
                case .success(let text): model.result = (text, false)
                case .failure(let e): model.result = ((e as? DefaultAppsError)?.message ?? "\(e)", true)
                }
                model.reload()
            }
        }
    }
}

/// What the editor sheet opens on: a new choice, or one to change.
struct DefaultAppEdit: Identifiable {
    let id = UUID()
    var target: DefaultAppTarget?
}

struct DefaultAppsPage: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject private var apps = DefaultAppsModel.shared
    @State private var editing: DefaultAppEdit? = ProcessInfo.processInfo.environment["BETTERLINK_SHEET"] == "default-apps" ? DefaultAppEdit() : nil

    var body: some View {
        PageForm {
            PageHeader(title: "Default Apps",
                       subtitle: "Pick the app that opens each kind of file, such as .md in Zed, and links such as mailto:. Your choices sync to your other Macs. macOS asks you to confirm each change.")
            if let err = apps.loadError ?? model.rulesError { Banner(text: err, style: .error) }
            if let asking = apps.waiting {
                HStack(spacing: DS.Space.space2) {
                    ProgressView().controlSize(.small)
                    Text(asking.isEmpty ? "Saving…" : "\(asking). If macOS asks, choose Use to change it or Keep to leave it.")
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .padding(DS.Space.space3)
                .background(RoundedRectangle(cornerRadius: DS.Radius.radiusMd, style: .continuous).fill(DS.Palette.accentTint))
            } else if let r = apps.result {
                Banner(text: r.text, style: r.failed ? .warning : .info) { apps.result = nil }
            }
            if !apps.notApplied.isEmpty && apps.waiting == nil {
                DSSection {
                    HStack(spacing: DS.Space.space3) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(apps.notApplied.count == 1 ? "1 choice isn't in use on this Mac" : "\(apps.notApplied.count) choices aren't in use on this Mac")
                                .font(DS.TextStyle.bodyStrong)
                            Text("They came from another Mac, or macOS kept the old app. Apply asks macOS for each one.")
                                .font(DS.TextStyle.caption).foregroundStyle(DS.Palette.textSecondary)
                        }
                        Spacer(minLength: 0)
                        Button("Apply on This Mac") { apps.apply() }.buttonStyle(.dsPrimary)
                    }
                }
            }
            DSSection {
                if apps.entries.isEmpty {
                    VStack(alignment: .leading, spacing: DS.Space.space1) {
                        Text("No default apps yet").font(DS.TextStyle.bodyStrong)
                        Text("Add one to open a kind of file in the app you want, such as .md in Zed or .csv in Numbers, on every Mac you sync.")
                            .foregroundStyle(DS.Palette.textSecondary)
                    }
                    .padding(.vertical, DS.Space.space1)
                }
                ForEach(apps.entries) { e in
                    DefaultAppRow(entry: e, busy: apps.waiting != nil,
                                  change: { editing = DefaultAppEdit(target: e.choice.target) },
                                  apply: { apps.apply(e.choice.target) },
                                  remove: { apps.remove(e, restore: $0) })
                }
            } footer: {
                HStack {
                    Spacer()
                    Button("Add a Default App…") { editing = DefaultAppEdit() }
                        .buttonStyle(.dsSecondary)
                        .disabled(model.rulesError != nil || apps.waiting != nil)
                }
            }
        }
        .sheet(item: $editing) { edit in
            DefaultAppEditor(initial: edit.target) { editing = nil }
        }
        .onAppear { apps.reload() }
    }
}

/// ".md  Markdown document     [Zed icon] Zed   In use   ⋯"
private struct DefaultAppRow: View {
    let entry: DefaultApps.Entry
    let busy: Bool
    let change: () -> Void
    let apply: () -> Void
    let remove: (_ restore: Bool) -> Void

    var body: some View {
        HStack(spacing: DS.Space.space3) {
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.choice.target.label).font(DS.TextStyle.bodyStrong).lineLimit(1).truncationMode(.middle)
                if let about = about {
                    Text(about).font(DS.TextStyle.caption).foregroundStyle(DS.Palette.textTertiary).lineLimit(1)
                }
            }
            .layoutPriority(1)
            Spacer(minLength: DS.Space.space2)
            AppLabel(name: entry.appName, path: entry.chosen?.path)
            status.frame(minWidth: DS.scaled(84), alignment: .trailing)
            Menu {
                Button("Change App…", action: change)
                if entry.status == .notApplied { Button("Apply on This Mac", action: apply) }
                Divider()
                Button("Remove") { remove(false) }
                if let prev = entry.previous { Button("Remove and Restore \(prev.name)") { remove(true) } }
            } label: {
                Image(systemName: "ellipsis.circle").foregroundStyle(DS.Palette.textSecondary)
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
            .disabled(busy)
            .accessibilityLabel("Actions for \(entry.choice.target.label)")
        }
        .accessibilityElement(children: .contain)
    }

    /// "Markdown document, also .markdown", or what a scheme is for.
    private var about: String? {
        let also = entry.info.extensions.filter { $0 != entry.choice.value }.prefix(3).map { "." + $0 }
        let name = entry.choice.kind == .scheme ? "Links" : entry.info.name
        switch (name, also.isEmpty) {
        case (let n?, true): return n
        case (let n?, false): return "\(n), also \(also.joined(separator: ", "))"
        case (nil, false): return "Also \(also.joined(separator: ", "))"
        case (nil, true): return nil
        }
    }

    @ViewBuilder private var status: some View {
        switch entry.status {
        case .applied: StatusBadge(text: "In use", kind: .success, symbol: "checkmark")
        case .appMissing: StatusBadge(text: "Not on this Mac", kind: .neutral)
                .help("\(entry.appName) isn't installed here, so macOS keeps \(entry.current?.name ?? "its own choice").")
        case .notApplied:
            Button("Apply", action: apply).buttonStyle(.dsSecondary).disabled(busy)
                .help("macOS opens it in \(entry.current?.name ?? "another app") here now.")
        }
    }
}

/// An app's icon and name.
private struct AppLabel: View {
    let name: String
    let path: String?
    var body: some View {
        HStack(spacing: DS.Space.space1) {
            if let path {
                Image(nsImage: NSWorkspace.shared.icon(forFile: path)).resizable().frame(width: DS.scaled(18), height: DS.scaled(18))
                    .accessibilityHidden(true)
            } else {
                Image(systemName: "app.dashed").foregroundStyle(DS.Palette.textTertiary).frame(width: DS.scaled(18), height: DS.scaled(18))
                    .accessibilityHidden(true)
            }
            Text(name).lineLimit(1)
        }
    }
}

/// The sheet that picks a file type or scheme and its app. Reads Launch
/// Services as you type; the change itself happens on the page, after the
/// sheet closes, so macOS's dialog has nothing in its way.
struct DefaultAppEditor: View {
    let initial: DefaultAppTarget?
    let dismiss: () -> Void
    @State private var kind: DefaultAppTarget.Kind
    @State private var value: String
    @State private var app: InstalledApp?
    private let system = DefaultAppsMac()

    init(initial: DefaultAppTarget?, dismiss: @escaping () -> Void) {
        self.initial = initial; self.dismiss = dismiss
        _kind = State(initialValue: initial?.kind ?? .fileExtension)
        _value = State(initialValue: initial?.value ?? "")
    }

    private var parsed: Result<DefaultAppTarget, DefaultAppsError> {
        Result { try DefaultAppTarget.parse(kind, value) }.mapError { ($0 as? DefaultAppsError) ?? DefaultAppsError("\($0)") }
    }

    private var target: DefaultAppTarget? { try? parsed.get() }

    /// Why what was typed can't be used; nil while the field is empty.
    private var problem: String? {
        guard !value.isEmpty, case .failure(let e) = parsed else { return nil }
        return e.message
    }

    var body: some View {
        let t = target
        let candidates = t.map(system.candidates) ?? []
        let current = t.flatMap(system.current)
        VStack(alignment: .leading, spacing: DS.Space.space4) {
            VStack(alignment: .leading, spacing: 4) {
                Text(initial == nil ? "Add a Default App" : "Change \(initial!.label)").font(DS.TextStyle.title2).tracking(DS.TextStyle.title2Tracking)
                Text("macOS opens these files or links in the app you pick, here and on your other Macs once you apply it there. macOS asks you to confirm.")
                    .foregroundStyle(DS.Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            DSSection {
                LabeledContent("For") {
                    HStack(spacing: DS.Space.space2) {
                        DSPicker(accessibility: "Kind", selection: $kind, options: DefaultAppTarget.Kind.allCases) { Self.title($0) }
                            .frame(width: DS.scaled(150))
                        DSTextField(label: Self.title(kind), text: $value, prompt: Self.example(kind), monospaced: true,
                                    invalid: !value.isEmpty && t == nil)
                            .frame(width: DS.scaled(220))
                    }
                    .disabled(initial != nil)
                }
                LabeledContent("Opens in now") {
                    Text(t == nil ? "–" : current?.name ?? "No app").foregroundStyle(DS.Palette.textSecondary)
                }
                LabeledContent("Open in") {
                    DSSelect(accessibility: "App") {
                        ForEach(candidates, id: \.bundleId) { a in
                            Button(a.name) { app = a }
                        }
                        if !candidates.isEmpty { Divider() }
                        Button("Other App…") { chooseOther() }
                    } label: {
                        if let app { AppLabel(name: app.name, path: app.path) }
                        else { Text("Choose an app").foregroundStyle(DS.Palette.textPlaceholder) }
                    }
                    .frame(width: DS.scaled(220))
                    .disabled(t == nil)
                }
            } footer: {
                Group {
                    if let problem {
                        Text(problem).foregroundStyle(DS.Palette.danger)
                    } else if let t, let note = note(t) {
                        Text(note).foregroundStyle(DS.Palette.textTertiary)
                    }
                }
                .font(DS.TextStyle.caption)
                .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            HStack {
                Spacer()
                Button { dismiss() } label: { HStack { Text("Cancel"); KeyHint("esc") } }
                    .buttonStyle(.dsSecondaryLarge)
                    .keyboardShortcut(.cancelAction)
                Button {
                    guard let t, let app else { return }
                    dismiss()
                    DefaultAppsModel.shared.set(t, app: app)
                } label: { HStack { Text(app.map { "Use \($0.name)" } ?? "Use"); Image(systemName: "return") } }
                    .buttonStyle(.dsPrimaryLarge)
                    .keyboardShortcut(.defaultAction)
                    .disabled(t == nil || app == nil)
            }
        }
        .padding(DS.Space.space8)
        .frame(width: BetterlinkWindow.sheet(620, 400).width, height: BetterlinkWindow.sheet(620, 400).height)
        .background(DS.Palette.canvas)
        .font(DS.TextStyle.body)
        .labeledContentStyle(SpreadLabeledContentStyle())
        .onAppear {
            if let initial, let saved = try? DefaultApps(folder: SettingsFolder.resolve(), system: system).choices()
                .first(where: { $0.target == initial }) { app = system.installed(saved.app) }
        }
        // A new kind or value: the app picked for the old one may not fit.
        .onChange(of: kind) { app = nil }
    }

    /// What else the choice covers, said before it is made.
    private func note(_ t: DefaultAppTarget) -> String? {
        let info = system.describe(t)
        let also = info.extensions.filter { $0 != t.value }.map { "." + $0 }
        if t.kind == .fileExtension, info.identifier == nil { return "macOS doesn't know .\(t.value) files yet; the choice still applies to them." }
        guard !also.isEmpty else { return info.name }
        return "\(info.name ?? "This type") includes \(also.joined(separator: ", ")), which open in the same app."
    }

    /// An app that doesn't say it opens this type, such as an editor for .csv.
    private func chooseOther() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.applicationBundle]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.prompt = "Choose"
        panel.message = "Choose the app to open \(target?.label ?? "it") in."
        if panel.runModal() == .OK, let url = panel.url, let picked = DefaultAppsMac.app(at: url) { app = picked }
    }

    static func title(_ k: DefaultAppTarget.Kind) -> String {
        switch k {
        case .fileExtension: "File extension"
        case .type: "File type"
        case .scheme: "Link scheme"
        }
    }

    static func example(_ k: DefaultAppTarget.Kind) -> String {
        switch k {
        case .fileExtension: "Such as md or csv"
        case .type: "Such as public.plain-text"
        case .scheme: "Such as mailto or tel"
        }
    }
}
