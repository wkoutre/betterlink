import Foundation
import Testing
@testable import BetterlinkCore

struct UsageStatsTests {
    private func fresh() -> UserDefaults {
        let name = "betterlink.tests.usage.\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name)!
        d.removePersistentDomain(forName: name)
        return d
    }

    private let appID = "11111111-2222-3333-4444-555555555555"
    private var info: [String: Any] { [UsageStats.appIDInfoKey: appID] }

    private func snapshot(rules: Int = 7) -> UsageStats.Snapshot {
        UsageStats.Snapshot(appVersion: "0.3.70", macOSMajor: 26, macOSMinor: 5, appleSilicon: true, isDefaultBrowser: true,
                            browsers: 3, profiles: 4, rules: rules, keyRules: 0, usesConfig: false, sidebar: true, sync: false)
    }

    @Test func onUntilTurnedOff() {
        let d = fresh()
        #expect(UsageStats.isEnabled(in: d))
        UsageStats.setEnabled(false, in: d)
        #expect(!UsageStats.isEnabled(in: d))
        UsageStats.setEnabled(true, in: d)
        #expect(UsageStats.isEnabled(in: d))
    }

    /// Turning it off forgets this Mac's id, so turning it on again counts as a new Mac.
    @Test func turningOffForgetsTheID() {
        let d = fresh()
        let first = UsageStats.installID(in: d)
        #expect(UsageStats.installID(in: d) == first)
        UsageStats.markSent(now: Date(), defaults: d)
        UsageStats.setEnabled(false, in: d)
        #expect(d.object(forKey: UsageStats.installIDKey) == nil)
        #expect(d.object(forKey: UsageStats.lastSentDayKey) == nil)
        UsageStats.setEnabled(true, in: d)
        #expect(UsageStats.installID(in: d) != first)
    }

    /// Nothing goes out without a key, under BETTERLINK_HOME, when off, or
    /// before the person has passed the first run (where the switch is).
    @Test func blockers() {
        let d = fresh()
        #expect(UsageStats.blocker(info: [:], environment: [:], defaults: d) == .noAppID)
        #expect(UsageStats.blocker(info: [UsageStats.appIDInfoKey: ""], environment: [:], defaults: d) == .noAppID)
        #expect(UsageStats.blocker(info: [UsageStats.appIDInfoKey: "not an id"], environment: [:], defaults: d) == .noAppID)
        #expect(UsageStats.blocker(info: info, environment: ["BETTERLINK_HOME": "/tmp/x"], defaults: d) == .testFolder)
        #expect(UsageStats.blocker(info: info, environment: [:], defaults: d) == .tourNotSeen)
        // Finishing the first run without this step (a Mac from before stats) is not enough.
        TourSeen(steps: ["welcome": 1], welcomed: true).save(to: d)
        #expect(UsageStats.blocker(info: info, environment: [:], defaults: d) == .tourNotSeen)
        TourSeen(steps: ["welcome": 1, UsageStats.tourStep: 1], welcomed: true).save(to: d)
        #expect(UsageStats.blocker(info: info, environment: [:], defaults: d) == nil)
        UsageStats.setEnabled(false, in: d)
        #expect(UsageStats.blocker(info: info, environment: [:], defaults: d) == .turnedOff)
    }

    @Test func oncePerUTCDay() {
        let d = fresh()
        let now = Date(timeIntervalSince1970: 1_796_000_000)  // 2026-11-30 00:53 UTC
        #expect(UsageStats.day(now) == "2026-11-30")
        #expect(UsageStats.isDue(now: now, defaults: d))
        UsageStats.markSent(now: now, defaults: d)
        #expect(!UsageStats.isDue(now: now.addingTimeInterval(3600), defaults: d))
        #expect(UsageStats.isDue(now: now.addingTimeInterval(86400), defaults: d))
    }

    @Test func countsAreRanges() {
        #expect(UsageStats.range(-1) == "0")
        #expect(UsageStats.range(0) == "0")
        #expect(UsageStats.range(1) == "1")
        #expect(UsageStats.range(5) == "2-5")
        #expect(UsageStats.range(6) == "6-20")
        #expect(UsageStats.range(100) == "21-100")
        #expect(UsageStats.range(5000) == "100+")
    }

    /// The whole note: exactly these fields, every value a version, a range or yes/no.
    @Test func theNoteSaysOnlyThis() throws {
        let id = UUID(uuidString: "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE")!
        let data = try UsageStats.body(appID: appID, installID: id, snapshot: snapshot(), testMode: false)
        let array = try #require(try JSONSerialization.jsonObject(with: data) as? [[String: Any]])
        #expect(array.count == 1)
        let signal = array[0]
        #expect(Set(signal.keys) == ["appID", "clientUser", "type", "isTestMode", "payload"])
        #expect(signal["appID"] as? String == appID)
        #expect(signal["type"] as? String == "betterlink.daily")
        #expect(signal["isTestMode"] as? Bool == false)
        // The id itself never leaves the Mac, only its hash.
        let user = try #require(signal["clientUser"] as? String)
        #expect(user.count == 64 && user.allSatisfy(\.isHexDigit))
        #expect(!String(decoding: data, as: UTF8.self).contains(id.uuidString))
        let payload = try #require(signal["payload"] as? [String: String])
        #expect(payload == [
            "app.version": "0.3.70", "os.macOS": "26.5", "os.appleSilicon": "yes",
            "setup.defaultBrowser": "yes", "setup.browsers": "2-5", "setup.profiles": "2-5",
            "setup.rules": "6-20", "setup.keyRules": "0", "setup.configTs": "no",
            "feature.sidebar": "yes", "feature.sync": "no",
        ])
        #expect(Set(payload.keys) == Set(UsageStats.Snapshot.keys))
        let allowed = Set(["yes", "no", "0", "1", "2-5", "6-20", "21-100", "100+"])
        for (key, value) in payload where !["app.version", "os.macOS"].contains(key) {
            #expect(allowed.contains(value), "\(key)=\(value)")
        }
    }

    /// The step the switch lives on is a real step, in the first run.
    @Test func theTourOffersTheSwitch() throws {
        let topic = try #require(TourRegistry.topics.first { $0.steps.contains { $0.id == UsageStats.tourStep } })
        #expect(topic.tier == .essential)
        #expect(topic.steps.first { $0.id == UsageStats.tourStep }?.control == .usageStats)
    }

    @Test func versionIsDigitsAndDotsOnly() {
        #expect(UsageStats.Snapshot.version("0.3.70") == "0.3.70")
        #expect(UsageStats.Snapshot.version("1.0 (dev)") == "other")
        #expect(UsageStats.Snapshot.version("") == "other")
    }

    @Test func requestIsAPlainPost() throws {
        let r = try UsageStats.request(appID: appID, installID: UUID(), snapshot: snapshot(), testMode: true)
        #expect(r.url?.absoluteString == "https://nom.telemetrydeck.com/v2/")
        #expect(r.httpMethod == "POST")
        #expect(r.httpShouldHandleCookies == false)
        #expect(r.value(forHTTPHeaderField: "Content-Type") == "application/json; charset=utf-8")
        #expect(r.value(forHTTPHeaderField: "User-Agent") == "betterlink")
        #expect(r.value(forHTTPHeaderField: "Accept-Language") == "en")
    }

    @Test func copiesOutsideApplicationsAreTests() {
        #expect(!UsageStats.isTestCopy(bundlePath: "/Applications/betterlink.app"))
        #expect(UsageStats.isTestCopy(bundlePath: "/Users/nick/Projects/betterlink/dist/betterlink.app"))
        #expect(UsageStats.isTestCopy(bundlePath: "/Users/nick/Downloads/betterlink.app"))
    }

    /// docs/analytics.md is what people read; it names every field the note sends.
    @Test func docsListEveryField() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let doc = try String(contentsOf: root.appendingPathComponent("docs/analytics.md"), encoding: .utf8)
        for key in UsageStats.Snapshot.keys { #expect(doc.contains("`\(key)`"), "docs/analytics.md lacks \(key)") }
        #expect(doc.contains(UsageStats.signalType))
    }

    /// Release builds carry the key (empty until a TelemetryDeck app exists, which sends nothing).
    @Test func infoPlistHasTheKey() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let data = try Data(contentsOf: root.appendingPathComponent("Info.plist"))
        let info = try #require(try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        let value = try #require(info[UsageStats.appIDInfoKey] as? String)
        #expect(value.isEmpty || UsageStats.appID(info: info) != nil)
    }
}
