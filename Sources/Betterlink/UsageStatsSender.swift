import AppKit
import BetterlinkCore

/// Sends the daily anonymous note (UsageStats) when it is due: shortly after
/// launch, when stats are turned on, and every few hours after that through
/// NSBackgroundActivityScheduler, which macOS runs when it suits the battery.
/// A failed send is simply tried at the next look; nothing is queued.
@MainActor
final class UsageStatsSender {
    static let shared = UsageStatsSender()

    private var scheduler: NSBackgroundActivityScheduler?
    private var sending = false
    private weak var model: AppModel?

    /// Starts looking. Does nothing in a build without a stats key or under
    /// BETTERLINK_HOME (the scheduler is never created there).
    func start(model: AppModel) {
        self.model = model
        let info = Bundle.main.infoDictionary ?? [:]
        guard UsageStats.appID(info: info) != nil,
              ProcessInfo.processInfo.environment["BETTERLINK_HOME"]?.isEmpty ?? true else { return }
        let s = NSBackgroundActivityScheduler(identifier: "com.wkoutre.betterlink.usage-stats")
        s.repeats = true
        s.interval = UsageStats.lookEvery
        s.tolerance = UsageStats.lookEvery / 4
        s.qualityOfService = .utility
        s.schedule { done in
            Task { @MainActor in
                UsageStatsSender.shared.sendIfDue()
                done(.finished)
            }
        }
        scheduler = s
        // After launch has settled, not during it.
        DispatchQueue.main.asyncAfter(deadline: .now() + 60) { self.sendIfDue() }
    }

    func sendIfDue() {
        let info = Bundle.main.infoDictionary ?? [:]
        let defaults = UsageStats.defaults()
        guard !sending, let model, UsageStats.blocker(info: info, defaults: defaults) == nil,
              UsageStats.isDue(now: Date(), defaults: defaults),
              let appID = UsageStats.appID(info: info) else { return }
        model.refreshDefaultBrowser()
        let request: URLRequest
        do {
            request = try UsageStats.request(appID: appID, installID: UsageStats.installID(in: defaults),
                                             snapshot: Self.snapshot(model),
                                             testMode: UsageStats.isTestCopy(bundlePath: Bundle.main.bundlePath))
        } catch { return }
        sending = true
        let session = URLSession(configuration: .ephemeral)
        session.dataTask(with: request) { _, response, error in
            let ok = error == nil && ((response as? HTTPURLResponse).map { (200..<300).contains($0.statusCode) } ?? false)
            session.finishTasksAndInvalidate()
            Task { @MainActor in
                UsageStatsSender.shared.sending = false
                // Turned off while it was on its way: don't record a day for an id that is gone.
                if ok, UsageStats.isEnabled(in: defaults) { UsageStats.markSent(now: Date(), defaults: defaults) }
            }
        }.resume()
    }

    private static func snapshot(_ model: AppModel) -> UsageStats.Snapshot {
        let os = ProcessInfo.processInfo.operatingSystemVersion
        var appleSilicon = false
        #if arch(arm64)
        appleSilicon = true
        #endif
        let usesConfig: Bool = switch model.configStatus {
        case .loaded, .failed: true
        case .absent, .loading: false
        }
        return UsageStats.Snapshot(
            appVersion: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "",
            macOSMajor: os.majorVersion, macOSMinor: os.minorVersion, appleSilicon: appleSilicon,
            isDefaultBrowser: model.isDefaultBrowser,
            browsers: model.browsers.count,
            profiles: model.catalog.profiles.count,
            rules: model.rules.count,
            keyRules: model.modifierRules.count,
            usesConfig: usesConfig,
            sidebar: SidebarController.shared.enabled,
            sync: SyncController.shared.folder != nil)
    }
}
