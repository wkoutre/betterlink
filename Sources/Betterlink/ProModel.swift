import AppKit
import BetterlinkCore
import Network
import SwiftUI

/// This Mac's betterlink Pro access, for the window and the sidebar. The
/// license itself is `ProLicense` (stored per Mac) and the CLI's
/// `license` commands; this keeps one copy the views can watch, and checks a
/// license with Polar about once a week.
@MainActor
final class ProModel: ObservableObject {
    static let shared = ProModel()

    @Published private(set) var access: ProAccess
    @Published private(set) var state: ProState
    @Published var keyDraft = ""
    @Published private(set) var working = false
    @Published private(set) var problem: String?

    private var timer: Timer?
    private var network: NWPathMonitor?
    private var checking = false

    private init() {
        state = ProLicense.load(ProLicense.defaults())
        access = ProLicense.current()
    }

    var isPro: Bool { access.isPro }
    /// Only the betterlink.dev download asks for a license.
    var needsLicense: Bool { ProEdition.current == .website }

    /// Called once at launch: re-reads, checks a license that is due, and
    /// re-reads every hour so a trial that ends is noticed without a restart.
    func start() {
        reload()
        checkLicenseIfDue()
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { _ in
            Task { @MainActor in
                ProModel.shared.reload()
                ProModel.shared.checkLicenseIfDue()
            }
        }
        timer?.tolerance = 600
        // A Mac that was offline past the grace days gets its license back when
        // the network does, not at the next hour.
        guard needsLicense, network == nil else { return }
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { path in
            guard path.status == .satisfied else { return }
            Task { @MainActor in ProModel.shared.checkLicenseIfDue() }
        }
        monitor.start(queue: .main)
        network = monitor
    }

    /// Re-reads the stored state (the CLI may have changed it).
    func reload() {
        let s = ProLicense.load(ProLicense.defaults())
        let a = ProLicense.current()
        let changed = a != access
        if s != state { state = s }
        if changed {
            access = a
            // Themes and Favorites shortcuts follow Pro: redraw and re-register.
            NotificationCenter.default.post(name: ProModel.changed, object: nil)
        }
    }

    static let changed = Notification.Name("com.wkoutre.betterlink.pro-changed")

    private func checkLicenseIfDue() {
        let s = state
        guard needsLicense, !checking, ProLicense.needsValidation(s, now: Date()) else { return }
        checking = true
        Task.detached {
            let next = PolarLicense.refresh(s)
            await MainActor.run {
                ProModel.shared.checking = false
                // Only what Polar said about this same license is kept.
                var now = ProLicense.load(ProLicense.defaults())
                guard now.license == s.license else { return }
                now.license = next.license
                ProLicense.save(now, in: ProLicense.defaults())
                ProModel.shared.reload()
            }
        }
    }

    func activate() {
        guard let key = PolarLicense.cleanKey(keyDraft) else { problem = "Paste the license key from your purchase email."; return }
        working = true
        problem = nil
        let model = Self.macModel()
        let current = ProLicense.load(ProLicense.defaults()).license
        Task.detached {
            let result = PolarLicense.activation(of: key, current: current, validate: { PolarLicense.validate($0) },
                                                 activate: { PolarLicense.activate(key: $0, model: model) })
            await MainActor.run {
                let m = ProModel.shared
                m.working = false
                switch result {
                case .success(let record):
                    var s = ProLicense.load(ProLicense.defaults())
                    if let old = s.license, old.key != record.key { Task.detached { PolarLicense.deactivate(old) } }
                    s.license = record
                    ProLicense.save(s, in: ProLicense.defaults())
                    m.keyDraft = ""
                    m.reload()
                case .failure(let f):
                    m.problem = f.message
                }
            }
        }
    }

    func deactivate() {
        var s = ProLicense.load(ProLicense.defaults())
        guard let record = s.license else { return }
        s.license = nil
        ProLicense.save(s, in: ProLicense.defaults())
        reload()
        Task.detached { PolarLicense.deactivate(record) }
    }

    /// The kind of Mac ("Mac15,3"), the label of its activation in the
    /// buyer's Polar portal. Never the Mac's name or serial number.
    nonisolated static func macModel() -> String {
        var size = 0
        sysctlbyname("hw.model", nil, &size, nil, 0)
        guard size > 0 else { return "" }
        var chars = [CChar](repeating: 0, count: size)
        sysctlbyname("hw.model", &chars, &size, nil, 0)
        return String(cString: chars)
    }
}

/// The General page's betterlink Pro section.
struct ProSection: View {
    var body: some View {
        DSSection("betterlink Pro") { ProLicenseRows() }
    }
}

/// What this Mac has, and the key field: on the General page and in the tour.
struct ProLicenseRows: View {
    @ObservedObject private var pro = ProModel.shared

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.space2) {
            LabeledContent("This Mac") { Text(pro.access.summary).foregroundStyle(DS.Palette.textSecondary) }
            Text(pro.needsLicense
                 ? "Pro adds more than \(ProLicense.standardSidebarProfiles) Sidebar Profiles, Sidebar Profile themes, Favorites shortcuts and switching to a tab that has the link. Routing, Link Rules, config.ts, Sync and the command line are always free. When Pro ends, nothing is deleted: Sidebar Profiles past the third stay as they are but can't be changed."
                 : "Everything is unlocked and no license is needed. Only the download from betterlink.dev asks for one.")
                .font(DS.TextStyle.caption).foregroundStyle(DS.Palette.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
            if let license = pro.state.license {
                HStack {
                    Text("Key \(license.shownKey)\(license.email.map { " · \($0)" } ?? "")")
                        .font(DS.TextStyle.caption).foregroundStyle(DS.Palette.textSecondary)
                    Spacer()
                    Button("Deactivate on This Mac") { pro.deactivate() }
                }
            } else if pro.needsLicense, pro.access != .founding {
                HStack {
                    TextField("License key", text: $pro.keyDraft)
                        .textFieldStyle(.roundedBorder)
                        .scrollsWhileEditing()
                        .onSubmit { pro.activate() }
                    Button("Activate") { pro.activate() }.disabled(pro.working || pro.keyDraft.isEmpty)
                    Button("Buy Pro") { NSWorkspace.shared.open(ProLicense.buyURL) }
                }
                if let problem = pro.problem {
                    Text(problem).font(DS.TextStyle.caption).foregroundStyle(DS.Palette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text("Activating sends the key and the kind of Mac (such as Mac15,3) to Polar, which sells betterlink Pro. About once a week betterlink checks the key again. Nothing about your links, rules or tabs is sent. The same from the command line: betterlink license activate <key>.")
                    .font(DS.TextStyle.caption).foregroundStyle(DS.Palette.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
