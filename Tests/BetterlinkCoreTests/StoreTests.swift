import Foundation
import Testing
@testable import BetterlinkCore

@Suite struct RuleStoreTests {
    func tempStore() -> RuleStore {
        RuleStore(file: FileManager.default.temporaryDirectory
            .appendingPathComponent("bl-\(UUID().uuidString)/rules.json"))
    }

    @Test func roundTripsAndIsPrivate() throws {
        let s = tempStore()
        #expect(try s.load() == RuleStore.Contents())
        let c = RuleStore.Contents(rules: [Rule(kind: .domain, pattern: "acme.com", profile: "Profile 1"),
                                           Rule(kind: .contains, pattern: "x", profile: "Default")],
                                   profiles: [primary, work])
        try s.save(c)
        #expect(try s.load() == c)
        let mode = try FileManager.default.attributesOfItem(atPath: s.file.path)[.posixPermissions] as? Int
        #expect(mode == 0o600)
    }

    /// Review F8: saving through a symlinked rules.json updates the file it
    /// points to and leaves the link in place.
    @Test func savingKeepsASymlinkedRulesFile() throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent("bl-link-\(UUID().uuidString)", isDirectory: true)
        let real = base.appendingPathComponent("dotfiles", isDirectory: true)
        let folder = base.appendingPathComponent("settings", isDirectory: true)
        for d in [real, folder] { try fm.createDirectory(at: d, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]) }
        let target = real.appendingPathComponent("rules.json")
        try RuleStore(file: target).save(RuleStore.Contents())
        let link = folder.appendingPathComponent("rules.json")
        try fm.createSymbolicLink(at: link, withDestinationURL: target)
        let s = RuleStore(file: link)
        let c = RuleStore.Contents(rules: [Rule(kind: .domain, pattern: "acme.com", profile: "Default")])
        try s.save(c)
        #expect(try fm.destinationOfSymbolicLink(atPath: link.path) == target.path)
        #expect(try RuleStore(file: target).load() == c)
    }

    /// Security audit, Nov 2026 (M8): a save through a link to a missing file
    /// would create that file wherever the link points, with betterlink's
    /// permissions. Any program can plant such a link, so it is refused.
    @Test func savingThroughALinkToAMissingFileIsRefused() throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent("bl-dangling-\(UUID().uuidString)", isDirectory: true)
        let folder = base.appendingPathComponent("settings", isDirectory: true)
        let elsewhere = base.appendingPathComponent("elsewhere", isDirectory: true)
        for d in [folder, elsewhere] { try fm.createDirectory(at: d, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]) }
        let target = elsewhere.appendingPathComponent("planted.json")
        let link = folder.appendingPathComponent("rules.json")
        try fm.createSymbolicLink(at: link, withDestinationURL: target)
        let s = RuleStore(file: link)
        #expect(throws: (any Error).self) { try s.save(RuleStore.Contents()) }
        #expect(throws: (any Error).self) { try s.update { $0.rules = [Rule(kind: .domain, pattern: "acme.com", profile: "Default")] } }
        #expect(!fm.fileExists(atPath: target.path))
        #expect(try fm.contentsOfDirectory(atPath: elsewhere.path).isEmpty)
        #expect(try fm.destinationOfSymbolicLink(atPath: link.path) == target.path)
    }

    @Test func damagedFileIsAnErrorNotAnEmptyList() throws {
        let s = tempStore()
        try s.save(RuleStore.Contents())
        try "{nope".write(to: s.file, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: s.file.path)
        #expect(throws: (any Error).self) { try s.load() }
    }

    @Test func unsafeFileIsRefused() throws {
        let s = tempStore()
        try s.save(RuleStore.Contents())
        try FileManager.default.setAttributes([.posixPermissions: 0o666], ofItemAtPath: s.file.path)
        #expect(throws: (any Error).self) { try s.load() }
    }
}

@Suite struct LogBufferTests {
    @Test func keepsOnlyTheNewestEntries() {
        var log = LogBuffer(capacity: 3)
        for i in 1...5 { log.append(link: "https://\(i).com", opener: nil, profileName: "Primary", message: "m\(i)") }
        #expect(log.entries.map(\.message) == ["m3", "m4", "m5"])
    }

    @Test func recentLinksSkipConfigMessagesAndAreNewestFirst() {
        var log = LogBuffer()
        log.append(link: "https://a.com", opener: nil, profileName: "Primary", message: "a")
        log.append(link: nil, opener: nil, profileName: nil, message: "config loaded")
        log.append(link: "https://b.com", opener: nil, profileName: "Primary", message: "b")
        #expect(log.recentLinks().map(\.link) == ["https://b.com", "https://a.com"])
        #expect(log.recentLinks(1).count == 1)
    }
}

/// Review round 1, F1 and F2: a save must start from what is on disk now,
/// and a file that fails to load must never be overwritten.
@Suite struct RuleStoreUpdateTests {
    func tempStore() -> RuleStore {
        RuleStore(file: FileManager.default.temporaryDirectory
            .appendingPathComponent("bl-\(UUID().uuidString)/rules.json"))
    }

    @Test func savingRulesKeepsProfilesWrittenByAnotherProcess() throws {
        let s = tempStore()
        try s.save(RuleStore.Contents(rules: [], profiles: nil))
        // --import-profiles runs while the app holds an older copy.
        try s.save(RuleStore.Contents(rules: [], profiles: [primary, work]))
        let rule = Rule(kind: .domain, pattern: "acme.com", profile: "Profile 1")
        let saved = try s.update { $0.rules = [rule] }
        #expect(saved.profiles == [primary, work])
        #expect(try s.load() == RuleStore.Contents(rules: [rule], profiles: [primary, work]))
    }

    @Test func updateRefusesAFileThatDoesNotLoad() throws {
        let s = tempStore()
        let rule = Rule(kind: .domain, pattern: "acme.com", profile: "Profile 1")
        try s.save(RuleStore.Contents(rules: [rule], profiles: [primary]))
        try FileManager.default.setAttributes([.posixPermissions: 0o660], ofItemAtPath: s.file.path)
        #expect(throws: (any Error).self) { try s.update { $0.profiles = [] } }
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: s.file.path)
        #expect(try s.load().rules == [rule])
    }

    /// Another program holding the lock is reported, not waited for without end.
    @Test func aLockHeldTooLongIsAnError() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("bl-lock-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("sidebar.json")
        let fd = open(dir.appendingPathComponent(".sidebar.lock").path, O_RDWR | O_CREAT, 0o600)
        #expect(flock(fd, LOCK_EX) == 0)
        var ran = false
        let start = Date()
        #expect(throws: ConfigError.self) {
            try SettingsFile.withLock(beside: file, name: ".sidebar.lock", what: "sidebar.json", wait: 0.3) { ran = true }
        }
        #expect(!ran && Date().timeIntervalSince(start) < 3)
        // Let go of in time: it goes through.
        let held = fd
        Thread.detachNewThread { Thread.sleep(forTimeInterval: 0.2); close(held) }
        try SettingsFile.withLock(beside: file, name: ".sidebar.lock", what: "sidebar.json", wait: 5) { ran = true }
        #expect(ran)
    }

    /// A save killed halfway leaves its temporary file; the next save clears it away.
    @Test func leftoversOfAKilledSaveAreRemoved() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("bl-left-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: dir) }
        let fm = FileManager.default
        func make(_ name: String, age: TimeInterval) throws {
            let url = dir.appendingPathComponent(name)
            try Data("x".utf8).write(to: url)
            try fm.setAttributes([.modificationDate: Date().addingTimeInterval(-age)], ofItemAtPath: url.path)
        }
        try make("sidebar.json.sb-1a2b3c4d-AbCdEf", age: 7200)
        try make("sidebar.json.sb-9a2b3c4d-AbCdEf", age: 1)
        try make("rules.json.sb-1a2b3c4d-AbCdEf", age: 7200)
        try make("sidebar.json.bak", age: 7200)
        _ = try SidebarStore(file: dir.appendingPathComponent("sidebar.json")).update { _ in }
        let left = Set(try fm.contentsOfDirectory(atPath: dir.path))
        #expect(!left.contains("sidebar.json.sb-1a2b3c4d-AbCdEf"))
        #expect(left.isSuperset(of: ["sidebar.json.sb-9a2b3c4d-AbCdEf", "rules.json.sb-1a2b3c4d-AbCdEf", "sidebar.json.bak", "sidebar.json"]),
                "a save under way, another file's and anything else stay")
    }
}
