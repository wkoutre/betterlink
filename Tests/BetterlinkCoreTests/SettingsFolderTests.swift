import Foundation
import Testing
@testable import BetterlinkCore

@Suite struct SettingsFolderTests {
    func temp() throws -> URL {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("bl-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        return d
    }

    @Test func environmentThenChosenFolderThenStandard() throws {
        let defaults = try #require(UserDefaults(suiteName: "bl-test-\(UUID().uuidString)"))
        #expect(SettingsFolder.resolve(environment: [:], defaults: defaults).directory == SettingsFolder.defaultDirectory)
        #expect(SettingsFolder.defaultDirectory.path.hasSuffix("Library/Application Support/betterlink"))
        let chosen = try temp()
        defaults.set(chosen.path, forKey: SettingsFolder.defaultsKey)
        // Only a folder that holds settings is used (see aMissingOrEmptyFolderWaitsOnTheStandardFolder).
        #expect(SettingsFolder.resolve(environment: [:], defaults: defaults).directory == SettingsFolder.defaultDirectory)
        try "{}".write(to: chosen.appendingPathComponent("rules.json"), atomically: true, encoding: .utf8)
        #expect(SettingsFolder.resolve(environment: [:], defaults: defaults).directory.path == chosen.path)
        #expect(SettingsFolder.resolve(environment: ["BETTERLINK_HOME": "/tmp/env"], defaults: defaults).directory.path == "/tmp/env")
    }

    @Test func adoptsTheOldConfigOnceWithoutOverwriting() throws {
        let old = try temp().appendingPathComponent("config.ts")
        try "// old".write(to: old, atomically: true, encoding: .utf8)
        let folder = SettingsFolder(directory: try temp())
        #expect(try folder.adoptLegacyConfig(from: old))
        #expect(try String(contentsOf: folder.configFile, encoding: .utf8) == "// old")
        try "// new".write(to: folder.configFile, atomically: true, encoding: .utf8)
        #expect(try !folder.adoptLegacyConfig(from: old))
        #expect(try String(contentsOf: folder.configFile, encoding: .utf8) == "// new")
    }

    // MARK: SettingsHome: a chosen folder comes back to the standard one

    func defaults(choosing folder: URL?) throws -> UserDefaults {
        let d = try #require(UserDefaults(suiteName: "bl-test-\(UUID().uuidString)"))
        if let folder { d.set(folder.path, forKey: SettingsFolder.defaultsKey) }
        return d
    }

    func write(_ text: String, _ folder: SettingsFolder, _ name: String) throws {
        try text.write(to: folder.directory.appendingPathComponent(name), atomically: true, encoding: .utf8)
    }

    func read(_ folder: SettingsFolder, _ name: String) -> String? {
        try? String(contentsOf: folder.directory.appendingPathComponent(name), encoding: .utf8)
    }

    func notes(device: String?, history: Int) throws -> String {
        var n = SyncLocal()
        n.device = device
        n.history = (0..<history).map { i in
            SyncHistoryEntry(date: Date(), batch: UUID(), entity: "rule:\(i)", kind: .deleted, what: "Rule \(i)", from: "Air", previous: [:])
        }
        return String(decoding: try JSONEncoder().encode(n), as: UTF8.self)
    }

    @Test func nothingChosenChangesNothing() throws {
        let standard = SettingsFolder(directory: try temp())
        try write("{}", standard, "rules.json")
        #expect(SettingsHome.bringBack(defaults: try defaults(choosing: nil), environment: [:], standard: standard, device: "me") == .nothingChosen)
        #expect(read(standard, "rules.json") == "{}")
    }

    @Test func betterlinkHomeIsNeverMoved() throws {
        let chosen = SettingsFolder(directory: try temp()), standard = SettingsFolder(directory: try temp())
        try write("chosen", chosen, "rules.json")
        let d = try defaults(choosing: chosen.directory)
        #expect(SettingsHome.bringBack(defaults: d, environment: ["BETTERLINK_HOME": "/tmp/x"], standard: standard, device: "me") == .nothingChosen)
        #expect(d.string(forKey: SettingsFolder.defaultsKey) != nil)
        #expect(read(standard, "rules.json") == nil)
    }

    @Test func choosingTheStandardFolderOnlyForgetsTheChoice() throws {
        let standard = SettingsFolder(directory: try temp())
        try write("mine", standard, "rules.json")
        let d = try defaults(choosing: standard.directory)
        #expect(SettingsHome.bringBack(defaults: d, environment: [:], standard: standard, device: "me") == .nothingChosen)
        #expect(d.string(forKey: SettingsFolder.defaultsKey) == nil)
        #expect(read(standard, "rules.json") == "mine")
    }

    /// Nick's MacBook Pro, 2026-12-17: settings moved into the Google Drive
    /// folder Sync uses. They come back whole, with this Mac's sync history;
    /// the standard folder's older copies go aside, and the Drive folder is
    /// left as it was.
    @Test func bringsTheChosenFolderBackAndKeepsWhatItReplaces() throws {
        let chosen = SettingsFolder(directory: try temp()), standard = SettingsFolder(directory: try temp())
        for (name, text) in [("rules.json", "new rules"), ("sidebar.json", "new sidebar"), ("config.ts", "// new"),
                             ("sidebar-history.json", "new undo"), ("config.ts.Air.2026-12-01.bak", "// bak"), ("other.bak", "x")] {
            try write(text, chosen, name)
        }
        try write(try notes(device: "me", history: 50), chosen, "sync-local.json")
        try write("old rules", standard, "rules.json")
        try write("new sidebar", standard, "sidebar.json")        // the same: stays, isn't set aside
        try write(try notes(device: "me", history: 4), standard, "sync-local.json")
        let d = try defaults(choosing: chosen.directory)

        let outcome = SettingsHome.bringBack(defaults: d, environment: [:], standard: standard, device: "me",
                                             now: Date(timeIntervalSince1970: 1_797_000_000))
        guard case .moved(let m) = outcome else { Issue.record("not moved: \(outcome)"); return }
        #expect(d.string(forKey: SettingsFolder.defaultsKey) == nil)
        #expect(read(standard, "rules.json") == "new rules")
        #expect(read(standard, "sidebar.json") == "new sidebar")
        #expect(read(standard, "config.ts") == "// new")
        #expect(read(standard, "sidebar-history.json") == "new undo")
        #expect(read(standard, "config.ts.Air.2026-12-01.bak") == "// bak")
        #expect(read(standard, "other.bak") == nil)              // only config.ts's own copies
        #expect(SyncLocalStore(folder: standard).load().history.count == 50)
        #expect(SyncLocalStore(folder: standard).load().device == "me")
        #expect(!m.notesLeftBehind)
        // What it replaced is kept, and only what differed.
        let earlier = try #require(m.earlier)
        #expect(earlier.deletingLastPathComponent().standardizedFileURL == standard.directory.standardizedFileURL)
        #expect(try String(contentsOf: earlier.appendingPathComponent("rules.json"), encoding: .utf8) == "old rules")
        #expect(!FileManager.default.fileExists(atPath: earlier.appendingPathComponent("sidebar.json").path))
        #expect(FileManager.default.fileExists(atPath: earlier.appendingPathComponent("sync-local.json").path))
        // The chosen folder is untouched.
        #expect(read(chosen, "rules.json") == "new rules")
        #expect(read(chosen, "config.ts") == "// new")
        // Run again: nothing is chosen any more.
        #expect(SettingsHome.bringBack(defaults: d, environment: [:], standard: standard, device: "me") == .nothingChosen)
        #expect(SettingsHome.describe(outcome)?.contains(chosen.directory.path) == true)
    }

    /// A file the chosen folder no longer has (config.ts deleted there) must
    /// not come back to life from the standard folder's older copy.
    @Test func aFileTheChosenFolderDroppedGoesAside() throws {
        let chosen = SettingsFolder(directory: try temp()), standard = SettingsFolder(directory: try temp())
        try write("rules", chosen, "rules.json")
        try write("// stale", standard, "config.ts")
        guard case .moved(let m) = SettingsHome.bringBack(defaults: try defaults(choosing: chosen.directory), environment: [:],
                                                           standard: standard, device: "me") else { Issue.record("not moved"); return }
        #expect(read(standard, "config.ts") == nil)
        #expect(try String(contentsOf: try #require(m.earlier).appendingPathComponent("config.ts"), encoding: .utf8) == "// stale")
    }

    /// A folder two Macs shared holds the other Mac's sync notes: they stay
    /// behind, and the notes left here make the next sync treat this Mac as
    /// new (SyncGuard's fresh), so the shared settings win and nothing is deleted.
    @Test func anotherMacsSyncNotesStayBehind() throws {
        let chosen = SettingsFolder(directory: try temp()), standard = SettingsFolder(directory: try temp())
        try write("rules", chosen, "rules.json")
        try write(try notes(device: "other-mac", history: 3), chosen, "sync-local.json")
        guard case .moved(let m) = SettingsHome.bringBack(defaults: try defaults(choosing: chosen.directory), environment: [:],
                                                           standard: standard, device: "me") else { Issue.record("not moved"); return }
        #expect(m.notesLeftBehind)
        let here = SyncLocalStore(folder: standard).load()
        #expect(here.history.isEmpty)
        #expect(here.device != nil && here.device != "me")
    }

    /// Google Drive not running yet at login: the folder isn't there, or is
    /// there empty. Nothing changes, the choice stays, the next launch retries.
    /// Meanwhile everything uses the standard folder and never the chosen one:
    /// live test, PR 257, the app created the missing folder, saved empty
    /// settings there, and the next launch brought those back over the real ones.
    @Test func aMissingOrEmptyFolderWaitsOnTheStandardFolder() throws {
        let standard = SettingsFolder(directory: try temp())
        try write("mine", standard, "rules.json")
        let gone = try temp().appendingPathComponent("not-there", isDirectory: true)
        let empty = try temp()
        for folder in [gone, empty] {
            let d = try defaults(choosing: folder)
            guard case .waiting = SettingsHome.bringBack(defaults: d, environment: [:], standard: standard, device: "me") else {
                Issue.record("didn't wait for \(folder.path)"); continue
            }
            #expect(d.string(forKey: SettingsFolder.defaultsKey) == folder.path)
            #expect(SettingsHome.waiting(defaults: d, environment: [:]))
            #expect(!SettingsHome.waiting(defaults: d, environment: ["BETTERLINK_HOME": "/tmp/x"]))
            // Nothing reads or writes the chosen folder while it waits.
            #expect(SettingsFolder.resolve(environment: [:], defaults: d).directory == SettingsFolder.defaultDirectory)
        }
        #expect(!FileManager.default.fileExists(atPath: gone.path))
        #expect(read(standard, "rules.json") == "mine")
        #expect(try FileManager.default.contentsOfDirectory(atPath: standard.directory.path) == ["rules.json"])
    }

    /// Drive comes back: the folder is ready, so it is used again and the
    /// next launch brings it back.
    @Test func aWaitingFolderComesBackOnceItIsReady() throws {
        let chosen = SettingsFolder(directory: try temp()), standard = SettingsFolder(directory: try temp())
        let d = try defaults(choosing: chosen.directory)
        guard case .waiting = SettingsHome.bringBack(defaults: d, environment: [:], standard: standard, device: "me") else {
            Issue.record("didn't wait"); return
        }
        try write("real rules", chosen, "rules.json")
        #expect(!SettingsHome.waiting(defaults: d, environment: [:]))
        #expect(SettingsFolder.resolve(environment: [:], defaults: d).directory.path == chosen.directory.path)
        guard case .moved = SettingsHome.bringBack(defaults: d, environment: [:], standard: standard, device: "me") else {
            Issue.record("not moved"); return
        }
        #expect(read(standard, "rules.json") == "real rules")
    }

    @Test func refusesAnUnsafeFileAndChangesNothing() throws {
        let chosen = SettingsFolder(directory: try temp()), standard = SettingsFolder(directory: try temp())
        try write("rules", chosen, "rules.json")
        try write("// open to all", chosen, "config.ts")
        try FileManager.default.setAttributes([.posixPermissions: 0o666], ofItemAtPath: chosen.configFile.path)
        try write("mine", standard, "rules.json")
        let d = try defaults(choosing: chosen.directory)
        guard case .notYet = SettingsHome.bringBack(defaults: d, environment: [:], standard: standard, device: "me") else {
            Issue.record("moved an unsafe file"); return
        }
        #expect(read(standard, "rules.json") == "mine")
        #expect(read(standard, "config.ts") == nil)
    }

    /// Security audit, Nov 2026: copying whatever a symlinked rules.json or
    /// config.ts pointed at would let any program that can name the folder
    /// have betterlink (with Full Disk Access) copy a file it may not read
    /// to where it can. The standard folder gets a link to the same file
    /// instead; nothing is read.
    @Test func linksASymlinkedFileInsteadOfCopyingItsTarget() throws {
        let fm = FileManager.default
        let elsewhere = try temp()
        let secret = elsewhere.appendingPathComponent("private.txt")
        try "not betterlink's to copy".write(to: secret, atomically: true, encoding: .utf8)
        let dotfiles = elsewhere.appendingPathComponent("rules.json")
        try RuleStore(file: dotfiles).save(RuleStore.Contents(rules: [Rule(kind: .domain, pattern: "acme.com", profile: "Default")]))

        let chosen = SettingsFolder(directory: try temp()), standard = SettingsFolder(directory: try temp())
        try fm.createSymbolicLink(at: chosen.configFile, withDestinationURL: secret)
        // A relative link, as a dotfiles manager makes: it must still resolve from the standard folder.
        try fm.createSymbolicLink(atPath: chosen.rulesFile.path,
                                  withDestinationPath: "../\(elsewhere.lastPathComponent)/rules.json")
        guard case .moved = SettingsHome.bringBack(defaults: try defaults(choosing: chosen.directory), environment: [:],
                                                   standard: standard, device: "me") else { Issue.record("not moved"); return }

        for (file, target) in [(standard.configFile, secret), (standard.rulesFile, dotfiles)] {
            let type = try fm.attributesOfItem(atPath: file.path)[.type] as? FileAttributeType
            #expect(type == .typeSymbolicLink, "\(file.lastPathComponent) must be a link, not a copy")
            #expect(try fm.destinationOfSymbolicLink(atPath: file.path) == target.resolvingSymlinksInPath().path)
        }
        #expect(try RuleStore(folder: standard).load().rules.count == 1)
    }
}
