import Foundation
import Testing
@testable import BetterlinkCore

/// Launch Services, pretend: what each target opens in, the apps on this
/// Mac, and how the person answers macOS's Use or Keep dialog.
private final class FakeLaunchServices: DefaultAppSystem, @unchecked Sendable {
    enum Answer { case use, keep, fail }
    private let lock = NSLock()
    var apps: [InstalledApp]
    var handlers: [String: String]
    var canOpen: [String: [String]]
    var answer: Answer = .use
    private(set) var asked: [(String, String)] = []
    var remembered: [String: String] = [:]

    init(apps: [InstalledApp], handlers: [String: String] = [:], canOpen: [String: [String]] = [:]) {
        self.apps = apps; self.handlers = handlers; self.canOpen = canOpen
    }

    func describe(_ t: DefaultAppTarget) -> DefaultAppTypeInfo {
        t.value == "md" ? DefaultAppTypeInfo(name: "Markdown document", identifier: "net.daringfireball.markdown", extensions: ["md", "markdown"])
                        : DefaultAppTypeInfo()
    }
    func current(_ t: DefaultAppTarget) -> InstalledApp? { lock.withLock { handlers[t.key] }.flatMap(installed) }
    func candidates(_ t: DefaultAppTarget) -> [InstalledApp] { (canOpen[t.key] ?? []).compactMap(installed) }
    func installed(_ id: String) -> InstalledApp? { apps.first { $0.bundleId == id } }
    func find(_ q: String) -> InstalledApp? { apps.first { $0.bundleId == q || $0.path == q || $0.name == q } }
    func set(_ id: String, for t: DefaultAppTarget) -> DefaultAppChange {
        lock.withLock {
            asked.append((id, t.key))
            switch answer {
            case .use: handlers[t.key] = id; return .changed
            case .keep: return .kept
            case .fail: return .failed("permErr")
            }
        }
    }
    func previous(_ t: DefaultAppTarget) -> String? { remembered[t.key] }
    func setPrevious(_ id: String?, for t: DefaultAppTarget) { remembered[t.key] = id }
}

private let zed = InstalledApp(bundleId: "dev.zed.Zed", name: "Zed", path: "/Applications/Zed.app")
private let textEdit = InstalledApp(bundleId: "com.apple.TextEdit", name: "TextEdit", path: "/System/Applications/TextEdit.app")
private let mail = InstalledApp(bundleId: "com.apple.mail", name: "Mail", path: "/System/Applications/Mail.app")
private let spark = InstalledApp(bundleId: "com.readdle.SparkDesktop", name: "Spark", path: "/Applications/Spark.app")
private let betterlinkApp = InstalledApp(bundleId: DefaultApps.selfBundleId, name: "betterlink", path: "/Applications/betterlink.app")

private func folder() throws -> SettingsFolder {
    let d = FileManager.default.temporaryDirectory.appendingPathComponent("bl-apps-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    return SettingsFolder(directory: d)
}

private let md = try! DefaultAppTarget.parse(.fileExtension, "md")
private let mailto = try! DefaultAppTarget.parse(.scheme, "mailto")

private func macOS() -> FakeLaunchServices {
    FakeLaunchServices(apps: [zed, textEdit, mail, spark, betterlinkApp],
                       handlers: [md.key: textEdit.bundleId, mailto.key: mail.bundleId],
                       canOpen: [md.key: [textEdit.bundleId, zed.bundleId, betterlinkApp.bundleId], mailto.key: [mail.bundleId, spark.bundleId]])
}

struct DefaultAppTargetTests {
    @Test func whatPeopleTypeIsTidied() throws {
        #expect(try DefaultAppTarget.parse(.fileExtension, ".MD") == md)
        #expect(try DefaultAppTarget.parse(.fileExtension, " csv ").label == ".csv")
        #expect(try DefaultAppTarget.parse(.scheme, "MAILTO:") == mailto)
        #expect(try DefaultAppTarget.parse(.scheme, "slack://").value == "slack")
        #expect(try DefaultAppTarget.parse(.type, "public.plain-text").label == "public.plain-text")
        #expect(mailto.label == "mailto:")
        #expect(DefaultAppTarget(key: "extension:md") == md)
        #expect(DefaultAppTarget(key: "scheme:http") == nil)
        #expect(DefaultAppTarget(key: "nonsense") == nil)
    }

    /// http and https are betterlink's own: it is the default browser and
    /// routes them. Letting another app have them would turn routing off.
    @Test func browserLinksAndOddValuesAreRefused() {
        for (kind, raw) in [(DefaultAppTarget.Kind.scheme, "http"), (.scheme, "HTTPS:"), (.scheme, "file"), (.scheme, "1abc"),
                            (.scheme, ""), (.fileExtension, ""), (.fileExtension, "tar.gz"), (.fileExtension, "a b"),
                            (.type, "plain"), (.type, "public..text"), (.type, "dyn.ah62d4rv4ge80")] {
            #expect(throws: DefaultAppsError.self) { try DefaultAppTarget.parse(kind, raw) }
        }
        #expect(throws: DefaultAppsError.self) { try DefaultAppTarget.parse(.scheme, "https") }
    }

    @Test func aCommandNamesExactlyOneTarget() throws {
        #expect(try DefaultAppTarget.from(["extension": "md"]) == md)
        #expect(throws: DefaultAppsError.self) { try DefaultAppTarget.from([:]) }
        #expect(throws: DefaultAppsError.self) { try DefaultAppTarget.from(["extension": "md", "scheme": "mailto"]) }
        #expect(throws: DefaultAppsError.self) { try DefaultAppTarget.from(["extension": 3]) }
    }

    @Test func theListIsKeptInOneOrderWithOneChoicePerTarget() {
        let list = DefaultApp.setting(DefaultApp(md, app: zed.bundleId, appName: "Zed"),
                                      in: [DefaultApp(mailto, app: spark.bundleId, appName: "Spark"),
                                           DefaultApp(md, app: textEdit.bundleId, appName: "TextEdit")])
        #expect(list.map(\.target) == [md, mailto])
        #expect(list.first?.app == zed.bundleId)
    }
}

struct DefaultAppChangeTests {
    /// Keep in macOS's dialog, as macOS 26.5.2 reports it (seen live on
    /// MAC-MINI-24): Cocoa error 256 wrapping userCanceledErr. It must read
    /// as Keep, not as a failure ("The file couldn't be opened.").
    @Test func keepIsReadThroughTheUnderlyingError() {
        let keep = NSError(domain: NSCocoaErrorDomain, code: 256, userInfo: [
            NSLocalizedDescriptionKey: "The file couldn\u{2019}t be opened.",
            NSUnderlyingErrorKey: NSError(domain: NSOSStatusErrorDomain, code: -128),
        ])
        #expect(DefaultAppChange.from(error: keep, nowSet: false) == .kept)
        #expect(DefaultAppChange.from(error: NSError(domain: NSCocoaErrorDomain, code: NSUserCancelledError), nowSet: false) == .kept)
        #expect(DefaultAppChange.from(error: nil, nowSet: false) == .kept)
        // What macOS opens it in afterwards decides first.
        #expect(DefaultAppChange.from(error: keep, nowSet: true) == .changed)
        let denied = NSError(domain: NSCocoaErrorDomain, code: 256, userInfo: [
            NSLocalizedDescriptionKey: "The file couldn\u{2019}t be opened.",
            NSUnderlyingErrorKey: NSError(domain: NSOSStatusErrorDomain, code: -54),
        ])
        #expect(DefaultAppChange.from(error: denied, nowSet: false) == .failed("The file couldn\u{2019}t be opened."))
        #expect(DefaultAppChange.clause("The file couldn\u{2019}t be opened.") == "The file couldn\u{2019}t be opened")
    }
}

@Suite(.serialized) struct DefaultAppsTests {
    @Test func settingChangesTheMacThenSavesTheChoice() throws {
        let f = try folder(), ls = macOS(), apps = DefaultApps(folder: f, system: ls)
        let r = try apps.set(md, app: "Zed")
        #expect(!r.alreadySet)
        #expect(ls.asked.map(\.0) == [zed.bundleId])
        #expect(ls.current(md) == zed)
        #expect(r.entry.status == .applied)
        #expect(r.entry.info.extensions.contains("markdown"))
        #expect(try RuleStore(folder: f).load().defaultApps == [DefaultApp(md, app: zed.bundleId, appName: "Zed")])
        // What it opened in before, for Restore.
        #expect(ls.previous(md) == textEdit.bundleId)
        #expect(try apps.entries().first?.previous == textEdit)

        // Choosing again keeps the first "before": Restore goes back to what
        // the Mac had before betterlink, not to betterlink's earlier choice.
        _ = try apps.set(md, app: "com.apple.TextEdit")
        _ = try apps.set(md, app: "Zed")
        #expect(ls.previous(md) == textEdit.bundleId)
        #expect(try RuleStore(folder: f).load().defaultApps?.count == 1)
    }

    /// Already the app: macOS isn't asked (no dialog), and it is saved so Sync carries it.
    @Test func anAppAlreadyInPlaceIsSavedWithoutAsking() throws {
        let f = try folder(), ls = macOS()
        let r = try DefaultApps(folder: f, system: ls).set(mailto, app: "Mail")
        #expect(r.alreadySet)
        #expect(ls.asked.isEmpty)
        #expect(ls.previous(mailto) == nil)
        #expect(try RuleStore(folder: f).load().defaultApps?.first?.app == mail.bundleId)
    }

    /// Keep in macOS's dialog means no: nothing is saved, and the reason says so.
    @Test func keepInMacOSsDialogSavesNothing() throws {
        let f = try folder(), ls = macOS()
        ls.answer = .keep
        #expect { try DefaultApps(folder: f, system: ls).set(md, app: "Zed") } throws: { ($0 as? DefaultAppsError)?.message.contains("Keep") == true }
        ls.answer = .fail
        #expect { try DefaultApps(folder: f, system: ls).set(md, app: "Zed") } throws: {
            ($0 as? DefaultAppsError)?.message == "macOS didn't make Zed the app for .md: permErr. Nothing was saved."
        }
        #expect(try RuleStore(folder: f).load().defaultApps == nil)
        #expect(ls.current(md) == textEdit)
        #expect(ls.previous(md) == nil)
    }

    @Test func theAppMustBeOnThisMacAndNotBetterlink() throws {
        let f = try folder(), apps = DefaultApps(folder: f, system: macOS())
        #expect { try apps.set(md, app: "Nope") } throws: { ($0 as? DefaultAppsError)?.message.contains("Apps that open .md: TextEdit, Zed") == true }
        #expect(throws: DefaultAppsError.self) { try apps.set(md, app: "betterlink") }
        #expect(throws: DefaultAppsError.self) { try apps.set(md, app: " ") }
        // By name, any case, with or without .app; by bundle id; by path.
        #expect(try apps.app("zed.app", for: md) == zed)
        #expect(try apps.app("dev.zed.Zed", for: md) == zed)
        #expect(try apps.app("/Applications/Spark.app", for: mailto) == spark)
    }

    @Test func removeWithRestorePutsBackWhatTheMacHadBefore() throws {
        let f = try folder(), ls = macOS(), apps = DefaultApps(folder: f, system: ls)
        _ = try apps.set(md, app: "Zed")
        let r = try apps.remove(md, restore: true)
        #expect(r.restored == textEdit)
        #expect(r.restoreProblem == nil)
        #expect(ls.current(md) == textEdit)
        #expect(ls.previous(md) == nil)
        #expect(try RuleStore(folder: f).load().defaultApps == nil)
        #expect(throws: DefaultAppsError.self) { try apps.remove(md, restore: false) }
    }

    /// Without restore, macOS keeps the app: removing only stops betterlink
    /// keeping it (and Sync stops carrying it).
    @Test func removeWithoutRestoreLeavesTheMacAlone() throws {
        let f = try folder(), ls = macOS(), apps = DefaultApps(folder: f, system: ls)
        _ = try apps.set(md, app: "Zed")
        _ = try apps.set(mailto, app: "Spark")
        let r = try apps.remove(md, restore: false)
        #expect(r.restored == nil)
        #expect(ls.current(md) == zed)
        #expect(try RuleStore(folder: f).load().defaultApps?.map(\.target) == [mailto])
        // A restore macOS refuses still removes it, and says why.
        ls.answer = .keep
        let k = try apps.remove(mailto, restore: true)
        #expect(k.restored == nil)
        #expect(k.restoreProblem?.contains("Keep") == true)
        #expect(try RuleStore(folder: f).load().defaultApps == nil)
        // Nothing opened it before betterlink: nothing to put back.
        ls.answer = .use
        let tel = try DefaultAppTarget.parse(.scheme, "tel")
        _ = try apps.set(tel, app: "Mail")
        #expect(try apps.remove(tel, restore: true).restoreProblem?.contains("nothing to put back") == true)
    }

    /// Choices synced from another Mac wait until someone applies them here:
    /// apps this Mac lacks are skipped, and each change is asked about once.
    @Test func applyFollowsTheSavedChoicesOnThisMac() throws {
        let f = try folder(), ls = macOS(), apps = DefaultApps(folder: f, system: ls)
        let csv = try DefaultAppTarget.parse(.fileExtension, "csv")
        try RuleStore(folder: f).update {
            $0.defaultApps = [DefaultApp(md, app: zed.bundleId, appName: "Zed"),
                              DefaultApp(csv, app: "com.apple.iWork.Numbers", appName: "Numbers"),
                              DefaultApp(mailto, app: mail.bundleId, appName: "Mail")]
        }
        let before = try apps.entries()
        #expect(Dictionary(uniqueKeysWithValues: before.map { ($0.id, $0.status) })
                == ["extension:md": .notApplied, "extension:csv": .appMissing, "scheme:mailto": .applied])
        #expect(before.first { $0.id == "extension:csv" }?.appName == "Numbers")

        let results = try apps.apply()
        #expect(Dictionary(uniqueKeysWithValues: results.map { ($0.entry.id, $0.outcome) })
                == ["extension:md": .changed, "extension:csv": .appMissing, "scheme:mailto": .alreadySet])
        #expect(ls.asked.count == 1)
        #expect(ls.previous(md) == textEdit.bundleId)
        #expect(try apps.entries().first { $0.id == "extension:md" }?.status == .applied)

        // One at a time, and a Keep is reported, not hidden.
        ls.handlers[md.key] = textEdit.bundleId
        ls.answer = .keep
        let one = try apps.apply(only: md)
        #expect(one.map(\.outcome) == [.kept])
        #expect(throws: DefaultAppsError.self) { try apps.apply(only: try DefaultAppTarget.parse(.scheme, "tel")) }
    }
}

@Suite(.serialized) struct DefaultAppsAgentTests {
    private func call(_ command: String, _ input: [String: Any] = [:], _ f: SettingsFolder, _ ls: DefaultAppSystem?) -> [String: Any] {
        let out = Agent.run(command, input: input, env: AgentEnvironment(folder: f, installed: [], defaultApps: ls)).json()
        return (try? JSONSerialization.jsonObject(with: out) as? [String: Any]) ?? [:]
    }

    @Test func theCommandsAreListedAndNeedLaunchServices() throws {
        for c in ["default-apps.list", "default-apps.show", "default-apps.set", "default-apps.remove", "default-apps.apply"] {
            #expect(Agent.commands.contains(c))
        }
        let f = try folder()
        #expect(call("default-apps.list", [:], f, nil)["ok"] as? Bool == false)
    }

    @Test func setListShowRemoveThroughTheAgent() throws {
        let f = try folder(), ls = macOS()
        let set = call("default-apps.set", ["extension": ".md", "app": "Zed"], f, ls)
        #expect(set["ok"] as? Bool == true)
        let d = try #require(set["data"] as? [String: Any])
        #expect(d["label"] as? String == ".md")
        #expect(d["status"] as? String == "applied")
        #expect(d["sameType"] as? [String] == [".markdown"])
        #expect((d["previous"] as? [String: Any])?["name"] as? String == "TextEdit")

        let list = try #require(call("default-apps.list", [:], f, ls)["data"] as? [[String: Any]])
        #expect(list.map { $0["appName"] as? String } == ["Zed"])

        let show = try #require(call("default-apps.show", ["scheme": "mailto:"], f, ls)["data"] as? [String: Any])
        #expect((show["current"] as? [String: Any])?["bundleId"] as? String == mail.bundleId)
        #expect((show["apps"] as? [[String: Any]])?.compactMap { $0["name"] as? String } == ["Mail", "Spark"])
        #expect(show["chosen"] is NSNull)

        let refused = call("default-apps.set", ["scheme": "https", "app": "Zed"], f, ls)
        #expect(refused["ok"] as? Bool == false)
        #expect((refused["error"] as? String)?.contains("default-browser set") == true)
        #expect(call("default-apps.set", ["extension": "md"], f, ls)["ok"] as? Bool == false)

        let removed = try #require(call("default-apps.remove", ["extension": "md", "restore": true], f, ls)["data"] as? [String: Any])
        #expect((removed["restored"] as? [String: Any])?["name"] as? String == "TextEdit")
        #expect(call("default-apps.remove", ["extension": "md", "restore": "yes"], f, ls)["ok"] as? Bool == false)
    }
}

/// Default apps travel with the rules (Sync's "global" part): the list is
/// the same on every Mac, and each Mac applies it itself.
@Suite(.serialized) struct DefaultAppsSyncTests {
    func tempDir() -> URL {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("bl-apps-sync-\(UUID().uuidString)")
        try! FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }
    func mac(_ name: String, sync: URL, global: Bool = true) throws -> SyncSession {
        let s = SettingsFolder(directory: tempDir())
        _ = try RuleStore(folder: s).update { _ in }
        _ = try SidebarStore(folder: s).update { _ in }
        return SyncSession(settings: s, folder: SyncFolder(sync), device: name, name: "Mac \(name)",
                           selection: SyncSelection(global: global, profiles: [:]))
    }
    func t(_ s: Double) -> Date { Date(timeIntervalSince1970: 1_800_000_000 + s) }
    func apps(_ m: SyncSession) throws -> [DefaultApp]? { try RuleStore(folder: m.settings).load().defaultApps }

    @Test func aChoiceReachesTheOtherMacsAndSoDoesItsRemoval() throws {
        let sync = tempDir()
        let a = try mac("A", sync: sync), b = try mac("B", sync: sync), c = try mac("C", sync: sync, global: false)
        try a.pull(now: t(1)); try b.pull(now: t(2)); try c.pull(now: t(3))

        try RuleStore(folder: a.settings).update { $0.defaultApps = [DefaultApp(md, app: zed.bundleId, appName: "Zed")] }
        try a.pull(now: t(10)); try b.pull(now: t(11)); try c.pull(now: t(12))
        #expect(try apps(b) == [DefaultApp(md, app: zed.bundleId, appName: "Zed")])
        // A Mac that doesn't sync the rules doesn't take default apps either.
        #expect(try apps(c) == nil)

        // The later choice for the same type wins everywhere, one entry each.
        try RuleStore(folder: b.settings).update { $0.defaultApps = [DefaultApp(md, app: textEdit.bundleId, appName: "TextEdit")] }
        try b.pull(now: t(20)); try a.pull(now: t(21))
        #expect(try apps(a) == [DefaultApp(md, app: textEdit.bundleId, appName: "TextEdit")])

        try RuleStore(folder: a.settings).update { $0.defaultApps = nil }
        try a.pull(now: t(30)); try b.pull(now: t(31))
        #expect(try apps(b) ?? [] == [])
        #expect(SyncSafety.describe("app:extension:md", [:]) == "default app \u{201C}.md\u{201D}")
    }
}
