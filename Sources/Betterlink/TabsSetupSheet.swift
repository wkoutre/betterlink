import AppKit
import SwiftUI
import BetterlinkCore
import TabSyncCore

/// The guided Tabs setup for one Chromium browser: the helper file, the
/// extension (its page in the Chrome Web Store), and the profiles it connects
/// in, each step turning green as the browser reports it. Opened from a
/// browser's row on the Sidebar page and from a sidebar that has no tabs to
/// show.
struct TabsSetupSheet: View {
    let browser: Browser
    @ObservedObject private var tabs = TabsModel.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let helper = tabs.state(browser)
        let connections = tabs.connections(browser)
        let guide = TabsSetupGuide(helperSetUp: helper == .installed, connections: connections)
        VStack(alignment: .leading, spacing: DS.Space.space4) {
            VStack(alignment: .leading, spacing: DS.Space.space2) {
                Text("Set Up Tabs for \(browser.name)")
                    .font(DS.TextStyle.title2).tracking(DS.TextStyle.title2Tracking)
                    .foregroundStyle(DS.Palette.text)
                Text("The sidebar shows a window's tabs once the Tabs \(browser.family == .firefox ? "add-on" : "extension") in \(browser.name) talks to betterlink. Each step turns green as it's done.")
                    .foregroundStyle(DS.Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            step(.helper, guide, title: "Let \(browser.name) start betterlink's tab helper",
                 text: "Set Up writes one small file where \(browser.name) looks for it. Nothing in the browser changes.") {
                switch helper {
                case .installed: EmptyView()
                case .notInstalled: Button("Set Up") { tabs.setRegistered(true, browser) }.buttonStyle(.dsPrimary)
                case .stale: Button("Set Up Again") { tabs.setRegistered(true, browser) }.buttonStyle(.dsPrimary)
                }
            }

            let add = TabsModel.addStep(for: browser)
            let addTitle = add == .store ? "Open Chrome Web Store" : "Install Add-on"
            step(.addExtension, guide, title: add == .store ? "Add the Tabs extension" : "Add the Tabs add-on",
                 text: addText(add, connections)) {
                switch add {
                case .store:
                    Button(addTitle) { tabs.openInstallPage(in: browser) }
                        .buttonStyle(DSButtonStyle(kind: guide.current == .addExtension ? .primary : .secondary))
                case .installAddOn:
                    Button("Install Add-on") { tabs.openInstallPage(in: browser) }
                        .buttonStyle(DSButtonStyle(kind: guide.current == .addExtension ? .primary : .secondary))
                case .loadTemporary(let xpi):
                    Button("Open about:debugging") { tabs.openInstallPage(in: browser) }
                        .buttonStyle(DSButtonStyle(kind: guide.current == .addExtension ? .primary : .secondary))
                    Button("Show File") { NSWorkspace.shared.activateFileViewerSelecting([xpi]) }
                        .buttonStyle(.dsGhost)
                case .noAddOn:
                    EmptyView()
                }
            }

            step(.connect, guide, title: guide.current == nil ? "Connected" : "Connect",
                 text: guide.connectLine(browser: browser.name, addOn: browser.family == .firefox)) {
                if guide.current == .connect, add != .noAddOn {
                    Button(addTitle) { tabs.openInstallPage(in: browser) }.buttonStyle(.dsPrimary)
                }
            }

            if let problem = tabs.registrationError ?? tabs.extensionError {
                Text(problem).font(DS.TextStyle.caption).foregroundStyle(DS.Palette.danger)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 0)
            HStack {
                Text("Same as betterlink tabs setup and tabs extension --open in Terminal.")
                    .font(DS.TextStyle.caption).foregroundStyle(DS.Palette.textTertiary)
                Spacer()
                Button { dismiss() } label: { Text("Done") }
                    .buttonStyle(.dsPrimaryLarge)
                    .keyboardShortcut(.defaultAction)
            }
        }
        // Re-reads the helper file after Set Up.
        .id(tabs.registrationVersion)
        .padding(DS.Space.space8)
        .frame(width: BetterlinkWindow.sheet(580, 560).width, height: BetterlinkWindow.sheet(580, 560).height)
        .background(DS.Palette.canvas)
        .font(DS.TextStyle.body)
        .onAppear { tabs.start() }
    }

    /// What the second step says: a Chromium browser adds it from the Chrome
    /// Web Store, Firefox and Zen from an add-on file.
    private func addText(_ add: TabsModel.AddStep, _ connections: ExtensionConnections) -> String {
        switch add {
        case .store:
            let add = "Open Chrome Web Store opens the extension's page in \(browser.name). \(otherStores)Click Add there, then confirm. Do this once in each profile. For Incognito windows, also turn on Allow in Incognito for it in chrome://extensions."
            return add + (connections.moveToStoreLine.map { "\n\n" + $0 }
                ?? " If the page says Remove instead, that profile has a copy that is turned off: click Remove, then Add.")
        case .installAddOn:
            return "Install Add-on opens betterlink's Tabs add-on in \(browser.name), which asks whether to add it. Click Add, then allow it in private windows if you use them. Do this once in each profile."
        case .loadTemporary:
            return "This betterlink's add-on isn't signed by Mozilla, so \(browser.name) keeps it only until it quits. Open about:debugging, click Load Temporary Add-on, and choose the file Show File points to."
        case .noAddOn:
            return "This build of betterlink has no add-on for \(browser.name)."
        }
    }

    /// What Edge and Opera want before they add anything from Google's store.
    private var otherStores: String {
        switch browser.bundleId {
        case "com.microsoft.edgemac": return "If Edge offers to allow extensions from other stores, allow it. "
        case "com.operasoftware.Opera", "com.operasoftware.OperaGX":
            return "If the page has no Add button, first get Install Chrome Extensions from Opera's add-ons site. "
        default: return ""
        }
    }

    private func step<Buttons: View>(_ s: TabsSetupGuide.Step, _ guide: TabsSetupGuide, title: String, text: String,
                                     @ViewBuilder buttons: () -> Buttons) -> some View {
        let status = guide.status(s)
        return HStack(alignment: .top, spacing: DS.Space.space3) {
            ZStack {
                switch status {
                case .done:
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(DS.Palette.success)
                case .current:
                    Image(systemName: "\(s.rawValue).circle.fill").foregroundStyle(DS.Palette.accent)
                case .later:
                    Image(systemName: "\(s.rawValue).circle").foregroundStyle(DS.Palette.textTertiary)
                }
            }
            .font(.system(size: DS.text(18)))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(status == .done ? "Done" : "Step \(s.rawValue)")
            VStack(alignment: .leading, spacing: DS.Space.space2) {
                Text(title).font(DS.TextStyle.headline)
                    .foregroundStyle(status == .later ? DS.Palette.textTertiary : DS.Palette.text)
                Text(text).font(DS.TextStyle.caption)
                    .foregroundStyle(s == .connect && guide.connections.state == .outdated ? DS.Palette.warning : DS.Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                if status != .done || s == .addExtension {
                    HStack(spacing: DS.Space.space2) { buttons() }
                }
            }
            Spacer(minLength: 0)
        }
        .animation(Motion.quick(reduceMotion), value: status)
    }
}
