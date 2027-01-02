import CryptoKit
import Foundation

/// Anonymous usage stats: once a day, a short note to TelemetryDeck saying
/// which betterlink, which macOS, and which features are in use, with counts
/// rounded into ranges. Never a link, a domain, a page or tab title, a profile
/// or folder name, a rule, a file path or anything typed. On unless turned off
/// (the first run's last essential step, the General page, or
/// `betterlink analytics set --enabled off`). Per Mac, like MenuBarIcon.
///
/// Everything that leaves the Mac is built in `body(...)`, from `Snapshot`,
/// whose fields are all numbers, ranges or yes/no: there is no field a string
/// from the person's settings can reach. docs/analytics.md lists the same.
public enum UsageStats {
    public static let enabledKey = "usageStats.enabled"
    /// A random id made on this Mac, kept only to count Macs rather than
    /// launches. Sent as a SHA-256 hash, which TelemetryDeck salts and hashes
    /// again before storing. Forgotten when stats are turned off, so turning
    /// them on again starts as a new Mac.
    public static let installIDKey = "usageStats.installID"
    /// The UTC day ("2026-12-03") the last note went out.
    public static let lastSentDayKey = "usageStats.lastSentDay"
    /// The TelemetryDeck app ID, in Info.plist. Empty means this build sends nothing.
    public static let appIDInfoKey = "BetterlinkTelemetryDeckAppID"
    public static let endpoint = URL(string: "https://nom.telemetrydeck.com/v2/")!
    public static let signalType = "betterlink.daily"
    /// The tour step that offers the switch (Tour/tour.json).
    public static let tourStep = "usage-stats"
    /// How often the app looks whether today's note is due. The note itself goes once a day.
    public static let lookEvery: TimeInterval = 6 * 3600

    /// The same separate domain as MenuBarIcon while `BETTERLINK_HOME` is set.
    public static func defaults(environment: [String: String] = ProcessInfo.processInfo.environment) -> UserDefaults {
        MenuBarIcon.defaults(environment: environment)
    }

    // MARK: The switch

    /// On unless turned off.
    public static func isEnabled(in defaults: UserDefaults) -> Bool {
        defaults.object(forKey: enabledKey) as? Bool ?? true
    }

    public static func setEnabled(_ on: Bool, in defaults: UserDefaults) {
        defaults.set(on, forKey: enabledKey)
        if !on {
            defaults.removeObject(forKey: installIDKey)
            defaults.removeObject(forKey: lastSentDayKey)
        }
    }

    // MARK: Whether anything is sent

    /// Why nothing is sent right now, or nil when the daily note may go.
    public enum Blocker: String, Sendable, CaseIterable {
        /// A build without a TelemetryDeck app ID (source builds, until one is set).
        case noAppID
        /// `BETTERLINK_HOME` is set: tests and development stay offline.
        case testFolder
        /// Turned off.
        case turnedOff
        /// The tour's step with the switch hasn't been seen yet: a new Mac
        /// before its first run is finished or skipped, or a Mac that had
        /// betterlink before stats existed, until What's New is shown or dismissed.
        case tourNotSeen

        public var explanation: String {
            switch self {
            case .noAppID: "This build has no stats key, so it sends nothing. Release builds do."
            case .testFolder: "BETTERLINK_HOME is set, so nothing is sent."
            case .turnedOff: "Turned off. Nothing is sent."
            case .tourNotSeen: "Nothing is sent until the tour's usage stats step has been seen, in the first run or under What's New."
            }
        }
    }

    public static func appID(info: [String: Any]) -> String? {
        guard let raw = info[appIDInfoKey] as? String, UUID(uuidString: raw) != nil else { return nil }
        return raw
    }

    public static func blocker(info: [String: Any], environment: [String: String] = ProcessInfo.processInfo.environment,
                               defaults: UserDefaults) -> Blocker? {
        if appID(info: info) == nil { return .noAppID }
        if let home = environment["BETTERLINK_HOME"], !home.isEmpty { return .testFolder }
        if !isEnabled(in: defaults) { return .turnedOff }
        if TourSeen(defaults: defaults).steps[tourStep] == nil { return .tourNotSeen }
        return nil
    }

    /// The UTC day of `date`, as "2026-12-03".
    public static func day(_ date: Date) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    /// Whether today's note hasn't gone out yet.
    public static func isDue(now: Date, defaults: UserDefaults) -> Bool {
        defaults.string(forKey: lastSentDayKey) != day(now)
    }

    public static func markSent(now: Date, defaults: UserDefaults) {
        defaults.set(day(now), forKey: lastSentDayKey)
    }

    /// This Mac's random id, made the first time it is needed.
    public static func installID(in defaults: UserDefaults) -> UUID {
        if let s = defaults.string(forKey: installIDKey), let id = UUID(uuidString: s) { return id }
        let id = UUID()
        defaults.set(id.uuidString, forKey: installIDKey)
        return id
    }

    /// What is sent in place of the id: its SHA-256, in hex.
    public static func clientUser(_ id: UUID) -> String {
        SHA256.hash(data: Data(id.uuidString.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    /// A copy run from outside /Applications (a dev build in dist/, a
    /// download still in ~/Downloads) is marked as a test, so it never counts
    /// in the real numbers.
    public static func isTestCopy(bundlePath: String) -> Bool {
        !bundlePath.hasPrefix("/Applications/")
    }

    // MARK: What is sent

    /// Everything the daily note says. Only numbers rounded into ranges,
    /// version numbers and yes/no.
    public struct Snapshot: Equatable, Sendable {
        public var appVersion: String
        public var macOSMajor: Int
        public var macOSMinor: Int
        public var appleSilicon: Bool
        public var isDefaultBrowser: Bool
        public var browsers: Int
        public var profiles: Int
        public var rules: Int
        public var keyRules: Int
        public var usesConfig: Bool
        public var sidebar: Bool
        public var sync: Bool

        public init(appVersion: String, macOSMajor: Int, macOSMinor: Int, appleSilicon: Bool, isDefaultBrowser: Bool,
                    browsers: Int, profiles: Int, rules: Int, keyRules: Int, usesConfig: Bool, sidebar: Bool, sync: Bool) {
            self.appVersion = appVersion
            self.macOSMajor = macOSMajor
            self.macOSMinor = macOSMinor
            self.appleSilicon = appleSilicon
            self.isDefaultBrowser = isDefaultBrowser
            self.browsers = browsers
            self.profiles = profiles
            self.rules = rules
            self.keyRules = keyRules
            self.usesConfig = usesConfig
            self.sidebar = sidebar
            self.sync = sync
        }

        /// The note's fields. docs/analytics.md lists these keys; a test holds the two together.
        public var payload: [String: String] {
            [
                "app.version": Self.version(appVersion),
                "os.macOS": "\(macOSMajor).\(macOSMinor)",
                "os.appleSilicon": Self.yesNo(appleSilicon),
                "setup.defaultBrowser": Self.yesNo(isDefaultBrowser),
                "setup.browsers": UsageStats.range(browsers),
                "setup.profiles": UsageStats.range(profiles),
                "setup.rules": UsageStats.range(rules),
                "setup.keyRules": UsageStats.range(keyRules),
                "setup.configTs": Self.yesNo(usesConfig),
                "feature.sidebar": Self.yesNo(sidebar),
                "feature.sync": Self.yesNo(sync),
            ]
        }

        public static let keys = ["app.version", "os.macOS", "os.appleSilicon", "setup.defaultBrowser", "setup.browsers",
                                  "setup.profiles", "setup.rules", "setup.keyRules", "setup.configTs",
                                  "feature.sidebar", "feature.sync"]

        private static func yesNo(_ b: Bool) -> String { b ? "yes" : "no" }

        /// Digits and dots only ("0.3.70"); anything else is sent as "other".
        static func version(_ s: String) -> String {
            let ok = !s.isEmpty && s.count <= 16 && s.allSatisfy { $0.isASCII && ($0.isNumber || $0 == ".") }
            return ok ? s : "other"
        }
    }

    /// A count, rounded into a range so no exact number leaves the Mac.
    public static func range(_ n: Int) -> String {
        switch n {
        case ..<1: "0"
        case 1: "1"
        case 2...5: "2-5"
        case 6...20: "6-20"
        case 21...100: "21-100"
        default: "100+"
        }
    }

    /// The JSON the note sends: one TelemetryDeck signal.
    public static func body(appID: String, installID: UUID, snapshot: Snapshot, testMode: Bool) throws -> Data {
        let signal: [String: Any] = [
            "appID": appID,
            "clientUser": clientUser(installID),
            "type": signalType,
            "isTestMode": testMode,
            "payload": snapshot.payload,
        ]
        return try JSONSerialization.data(withJSONObject: [signal], options: [.sortedKeys])
    }

    public static func request(appID: String, installID: UUID, snapshot: Snapshot, testMode: Bool) throws -> URLRequest {
        var r = URLRequest(url: endpoint, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        r.httpMethod = "POST"
        r.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        // Otherwise macOS adds its own: the app's build and the Mac's system
        // version, and the person's languages.
        r.setValue("betterlink", forHTTPHeaderField: "User-Agent")
        r.setValue("en", forHTTPHeaderField: "Accept-Language")
        r.httpShouldHandleCookies = false
        r.httpBody = try body(appID: appID, installID: installID, snapshot: snapshot, testMode: testMode)
        return r
    }
}
