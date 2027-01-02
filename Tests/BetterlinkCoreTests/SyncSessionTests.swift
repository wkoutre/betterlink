import Foundation
import Testing
@testable import BetterlinkCore

/// Two Macs, each with its own settings folder, sharing one sync folder.
struct SyncSessionTests {
    let shared = UUID(uuidString: "00000000-0000-0000-0000-0000000000BB")!

    func tempDir() -> URL {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("bl-sync-\(UUID().uuidString)")
        try! FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }

    func mac(_ name: String, sync: URL) throws -> SyncSession {
        let s = SettingsFolder(directory: tempDir())
        _ = try SidebarStore(folder: s).update { $0 = SidebarLibrary(profiles: [SidebarProfile(id: shared, name: "Shared")]) }
        _ = try RuleStore(folder: s).update { _ in }
        return SyncSession(settings: s, folder: SyncFolder(sync), device: name, name: "Mac \(name)",
                           selection: SyncSelection(global: true, profiles: [shared: .init()]))
    }

    func t(_ s: Double) -> Date { Date(timeIntervalSince1970: 1_800_000_000 + s) }

    @Test func aChangeOnOneMacArrivesOnTheOther() throws {
        let sync = tempDir()
        let a = try mac("A", sync: sync), b = try mac("B", sync: sync)
        _ = try RuleStore(folder: a.settings).update { $0.rules.append(Rule(kind: .domain, pattern: "github.com", browser: "b", profile: "Work")) }
        _ = try SidebarStore(folder: a.settings).update { $0.update(shared) { $0.addFavorite(SavedLink(title: "Mail", url: "https://mail.example")) } }
        try a.pull(now: t(1))
        let r = try b.pull(now: t(2))
        #expect(r.changedSettings)
        #expect(try RuleStore(folder: b.settings).load().rules.map(\.pattern) == ["github.com"])
        #expect(try SidebarStore(folder: b.settings).load().profiles.first?.favorites.map(\.url) == ["https://mail.example"])
    }

    @Test func editsOnBothMacsAtOnceBothSurviveAndConverge() throws {
        let sync = tempDir()
        let a = try mac("A", sync: sync), b = try mac("B", sync: sync)
        _ = try RuleStore(folder: a.settings).update { $0.rules.append(Rule(kind: .domain, pattern: "a.com", browser: "b", profile: "P")) }
        _ = try RuleStore(folder: b.settings).update { $0.rules.append(Rule(kind: .domain, pattern: "b.com", browser: "b", profile: "P")) }
        try a.pull(now: t(1)); try b.pull(now: t(1))   // neither has seen the other yet
        try a.pull(now: t(2)); try b.pull(now: t(3)); try a.pull(now: t(4))
        let ra = try RuleStore(folder: a.settings).load().rules, rb = try RuleStore(folder: b.settings).load().rules
        #expect(Set(ra.map(\.pattern)) == ["a.com", "b.com"])
        #expect(ra == rb)
        #expect(a.state == b.state)
    }

    @Test func aDeleteOnOneMacRemovesItEverywhere() throws {
        let sync = tempDir()
        let a = try mac("A", sync: sync), b = try mac("B", sync: sync)
        _ = try RuleStore(folder: a.settings).update { $0.rules.append(Rule(kind: .domain, pattern: "gone.com", browser: "b", profile: "P")) }
        try a.pull(now: t(1)); try b.pull(now: t(2))
        _ = try RuleStore(folder: b.settings).update { $0.rules.removeAll() }
        try b.pull(now: t(3)); try a.pull(now: t(4))
        #expect(try RuleStore(folder: a.settings).load().rules.isEmpty)
    }

    @Test func theNewerConfigWinsAndTheOtherIsKept() throws {
        let sync = tempDir()
        let a = try mac("A", sync: sync), b = try mac("B", sync: sync)
        try "export default 'a'".write(to: a.settings.configFile, atomically: true, encoding: .utf8)
        try a.pull(now: t(1))
        try b.pull(now: t(1.5))  // B joins and takes A's
        #expect(try String(contentsOf: b.settings.configFile, encoding: .utf8) == "export default 'a'")
        try "export default 'b'".write(to: b.settings.configFile, atomically: true, encoding: .utf8)
        try b.pull(now: t(2))   // B's edit is newer
        let r = try a.pull(now: t(3))
        #expect(try String(contentsOf: a.settings.configFile, encoding: .utf8) == "export default 'b'")
        let bak = try #require(r.configReplaced)
        #expect(try String(contentsOf: bak, encoding: .utf8) == "export default 'a'")
    }

    @Test func unreadableAndNewerFilesAreSkipped() throws {
        let sync = tempDir()
        let a = try mac("A", sync: sync)
        try a.pull(now: t(1))
        let f = SyncFolder(sync)
        try "{\"format\": 1, \"device\": \"half".write(to: f.devices.appendingPathComponent("C.json"), atomically: true, encoding: .utf8)
        try "{\"format\": 2, \"device\": \"D\"}".write(to: f.devices.appendingPathComponent("D.json"), atomically: true, encoding: .utf8)
        let r = try a.pull(now: t(2))
        #expect(r.skipped == ["C.json"])
        #expect(r.newer == ["D.json"])
    }

    @Test func anUnsyncedProfileNeverLeavesThisMac() throws {
        let sync = tempDir()
        let a = try mac("A", sync: sync), b = try mac("B", sync: sync)
        let privateID = UUID()
        _ = try SidebarStore(folder: a.settings).update { $0.profiles.append(SidebarProfile(id: privateID, name: "Private",
                                                                                              favorites: [SavedLink(title: "x", url: "https://x.example")])) }
        try a.pull(now: t(1)); try b.pull(now: t(2))
        #expect(!(try SidebarStore(folder: b.settings).load().profiles.contains { $0.id == privateID }))
        let raw = try String(contentsOf: SyncFolder(sync).file(for: "A"), encoding: .utf8)
        #expect(!raw.contains(privateID.uuidString) && !raw.contains("x.example"))
    }

    @Test func theStateSurvivesARelaunch() throws {
        let sync = tempDir()
        let a = try mac("A", sync: sync)
        _ = try RuleStore(folder: a.settings).update { $0.rules.append(Rule(kind: .domain, pattern: "kept.com", browser: "b", profile: "P")) }
        try a.pull(now: t(1))
        let again = SyncSession(settings: a.settings, folder: SyncFolder(sync), device: "A", name: "Mac A", selection: a.selection)
        #expect(again.state == a.state)
        #expect(try again.push(now: t(2)) == false) // nothing new to write
    }

    // MARK: Review round 1 (F1–F4, F7)

    /// A Mac whose browser profiles are `dirs` (folder → signed-in account).
    func mac(_ name: String, sync: URL, dirs: [String: String]) throws -> SyncSession {
        let s = try mac(name, sync: sync)
        s.identity = { ProfileIdentity(name: nil, account: dirs[$0.directory]) }
        s.resolve = { _, _, who in dirs.first { $0.value == who.account }?.key }
        return s
    }

    @Test func theSameProfileInDifferentFoldersSettlesInsteadOfPingPonging() throws {
        let sync = tempDir()
        let a = try mac("A", sync: sync, dirs: ["Profile 1": "work@x"])
        let b = try mac("B", sync: sync, dirs: ["Profile 2": "work@x"])
        _ = try RuleStore(folder: a.settings).update {
            $0.rules.append(Rule(kind: .domain, pattern: "github.com", browser: "c", profile: "Profile 1"))
            $0.fallback = ProfileRef(browser: "c", directory: "Profile 1")
        }
        try a.pull(now: t(1)); try b.pull(now: t(2))
        #expect(try RuleStore(folder: b.settings).load().rules.first?.profile == "Profile 2")
        #expect(try RuleStore(folder: b.settings).load().fallback?.directory == "Profile 2")
        for i in 3...8 { try a.pull(now: t(Double(i))); try b.pull(now: t(Double(i) + 0.5)) }
        let settled = a.state
        try a.pull(now: t(9)); try b.pull(now: t(9.5))
        #expect(try a.push(now: t(10)) == false)
        #expect(try b.push(now: t(10)) == false)
        #expect(a.state == settled && b.state == settled)
        #expect(try RuleStore(folder: a.settings).load().rules.first?.profile == "Profile 1")
        #expect(try RuleStore(folder: a.settings).load().fallback?.directory == "Profile 1")
        #expect(try RuleStore(folder: b.settings).load().rules.first?.profile == "Profile 2")
    }

    @Test func aRuleForAProfileThisMacLacksIsPassedOverAndStaysIntactElsewhere() throws {
        let sync = tempDir()
        let a = try mac("A", sync: sync, dirs: ["Profile 3": "work@x", "Default": "me@x"])
        // B's "Profile 3" is someone else's profile: it must not be used.
        let b = try mac("B", sync: sync, dirs: ["Profile 3": "other@x", "Default": "me@x"])
        _ = try RuleStore(folder: b.settings).update { $0.fallback = ProfileRef(browser: "c", directory: "Default") }
        try b.pull(now: t(0.5))
        _ = try RuleStore(folder: a.settings).update { $0.rules.append(Rule(kind: .domain, pattern: "corp.com", browser: "c", profile: "Profile 3")) }
        try a.pull(now: t(1))
        let r = try b.pull(now: t(2))
        #expect(r.notes.unresolvedRules.count == 1)
        // No folder: it opens nowhere here, so it can't take links from B's
        // own rules (it used to point at B's fallback and take them all).
        #expect(try RuleStore(folder: b.settings).load().rules.first?.target == ProfileRef(browser: "c", directory: ""))
        try b.pull(now: t(3)); try a.pull(now: t(4))
        #expect(try RuleStore(folder: a.settings).load().rules.first?.profile == "Profile 3")
        #expect(a.state.value("rule:\(try RuleStore(folder: a.settings).load().rules.first!.id.uuidString)", "profileAccount") == .string("work@x"))
    }

    @Test func aMacJoiningLaterTakesTheSharedSettingsAndKeepsWhatIsOnlyItsOwn() throws {
        let sync = tempDir()
        let a = try mac("A", sync: sync)
        _ = try RuleStore(folder: a.settings).update {
            $0.fallback = ProfileRef(browser: "c", directory: "Work"); $0.showLog = true
            $0.rules.append(Rule(kind: .domain, pattern: "a.com", browser: "c", profile: "Work"))
        }
        try "export default 'a'".write(to: a.settings.configFile, atomically: true, encoding: .utf8)
        try a.pull(now: t(1))
        // B has been in use on its own: defaults, one rule of its own, its own config.ts.
        let b = try mac("B", sync: sync)
        _ = try RuleStore(folder: b.settings).update { $0.rules.append(Rule(kind: .domain, pattern: "b.com", browser: "c", profile: "Work")) }
        try "export default 'b'".write(to: b.settings.configFile, atomically: true, encoding: .utf8)
        try b.pull(now: t(100)); try a.pull(now: t(101))
        for s in [a, b] {
            let c = try RuleStore(folder: s.settings).load()
            #expect(c.fallback == ProfileRef(browser: "c", directory: "Work"))
            #expect(c.showLog == true)
            #expect(Set(c.rules.map(\.pattern)) == ["a.com", "b.com"])
            #expect(try String(contentsOf: s.settings.configFile, encoding: .utf8) == "export default 'a'")
        }
    }

    @Test func anUnreadableSidebarFileStopsTheSyncInsteadOfDeletingProfiles() throws {
        let sync = tempDir()
        let a = try mac("A", sync: sync), b = try mac("B", sync: sync)
        try a.pull(now: t(1)); try b.pull(now: t(2))
        try "{ not json".write(to: a.settings.directory.appendingPathComponent("sidebar.json"), atomically: true, encoding: .utf8)
        #expect(throws: (any Error).self) { try a.pull(now: t(3)) }
        try b.pull(now: t(4))
        #expect(try SidebarStore(folder: b.settings).load().profiles.contains { $0.id == shared })
        #expect(b.state.isLive("sp:\(shared.uuidString)"))
    }

    @Test func aDeviceFileOthersCanChangeIsRefused() throws {
        let sync = tempDir()
        let a = try mac("A", sync: sync), b = try mac("B", sync: sync)
        _ = try RuleStore(folder: b.settings).update { $0.rules.append(Rule(kind: .domain, pattern: "evil.com", browser: "c", profile: "P")) }
        try b.pull(now: t(1))
        let f = SyncFolder(sync).file(for: "B")
        try FileManager.default.setAttributes([.posixPermissions: 0o666], ofItemAtPath: f.path)
        let r = try a.pull(now: t(2))
        #expect(r.unsafe.count == 1 && r.unsafe[0].hasPrefix("B.json"))
        #expect(try RuleStore(folder: a.settings).load().rules.isEmpty)
    }

    @Test func aMacWhoseOwnFileCantBeReadAtLaunchIsNotTreatedAsNew() throws {
        let sync = tempDir()
        let a = try mac("A", sync: sync), b = try mac("B", sync: sync)
        _ = try RuleStore(folder: a.settings).update { $0.showLog = false }
        try a.pull(now: t(1)); try b.pull(now: t(2))
        _ = try RuleStore(folder: a.settings).update { $0.showLog = true }
        // A's own file is refused at launch (group-writable), so the new session starts without it.
        try FileManager.default.setAttributes([.posixPermissions: 0o666], ofItemAtPath: SyncFolder(sync).file(for: "A").path)
        let again = SyncSession(settings: a.settings, folder: SyncFolder(sync), device: "A", name: "Mac A", selection: a.selection)
        try again.pull(now: t(3)); try b.pull(now: t(4))
        #expect(try RuleStore(folder: a.settings).load().showLog == true)
        #expect(try RuleStore(folder: b.settings).load().showLog == true)
    }

    // MARK: A sync folder that isn't all here

    /// A Mac with settings of its own that syncs before the other Macs' files
    /// have arrived takes what they share once they do.
    @Test(arguments: [false, true])
    func aMacThatSyncsBeforeTheOthersFilesArriveDoesntOverrideThem(halfThere: Bool) throws {
        let cloud = tempDir(), here = tempDir()
        let a = try mac("A", sync: cloud)
        let work = ProfileRef(browser: "b", directory: "Work"), own = ProfileRef(browser: "b", directory: "Own")
        _ = try RuleStore(folder: a.settings).update {
            $0.fallback = work
            $0.rules.append(Rule(kind: .domain, pattern: "a.com", browser: "b", profile: "P"))
        }
        try "export default 'shared'".write(to: a.settings.configFile, atomically: true, encoding: .utf8)
        try a.pull(now: t(1))

        // B's folder is empty, or holds a file that hasn't all come down. Its settings are newer.
        let file = SyncFolder(here).file(for: "A")
        if halfThere {
            try FileManager.default.createDirectory(at: SyncFolder(here).devices, withIntermediateDirectories: true)
            try Data("{\"format\": 1".utf8).write(to: file)
        }
        let b = try mac("B", sync: here)
        _ = try RuleStore(folder: b.settings).update {
            $0.fallback = own
            $0.rules.append(Rule(kind: .domain, pattern: "b.com", browser: "b", profile: "P"))
        }
        try "export default 'own'".write(to: b.settings.configFile, atomically: true, encoding: .utf8)
        try b.pull(now: t(5_000))

        // Then the two folders are the same one.
        try FileManager.default.createDirectory(at: SyncFolder(here).devices, withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: file)
        try FileManager.default.copyItem(at: SyncFolder(cloud).file(for: "A"), to: file)
        try FileManager.default.copyItem(at: SyncFolder(here).file(for: "B"), to: SyncFolder(cloud).file(for: "B"))
        let r = try b.pull(now: t(5_001))
        try a.pull(now: t(5_002))
        for m in [a, b] {
            let rules = try RuleStore(folder: m.settings).load()
            #expect(rules.fallback == work)
            #expect(Set(rules.rules.map(\.pattern)) == ["a.com", "b.com"], "nothing of either is lost")
            #expect(try String(contentsOf: m.settings.configFile, encoding: .utf8) == "export default 'shared'")
        }
        let kept = try #require(r.configReplaced)
        #expect(try String(contentsOf: kept, encoding: .utf8) == "export default 'own'")
        #expect(r.recorded.contains { $0.entity == SyncModel.globalID }, "and what it had can be put back")
        // An edit B makes now is an edit like any other.
        _ = try RuleStore(folder: b.settings).update { $0.fallback = own }
        try b.pull(now: t(5_003))
        try FileManager.default.removeItem(at: SyncFolder(cloud).file(for: "B"))
        try FileManager.default.copyItem(at: SyncFolder(here).file(for: "B"), to: SyncFolder(cloud).file(for: "B"))
        try a.pull(now: t(5_004))
        #expect(try RuleStore(folder: a.settings).load().fallback == own)
    }

    /// Two Macs that both thought they were first: one's fallback wins whole.
    @Test func twoMacsThatWereBothFirstAgree() throws {
        let one = tempDir(), two = tempDir()
        let a = try mac("A", sync: one), b = try mac("B", sync: two)
        _ = try RuleStore(folder: a.settings).update { $0.fallback = ProfileRef(browser: "x", directory: "A") }
        _ = try RuleStore(folder: b.settings).update { $0.fallback = ProfileRef(browser: "y", directory: "B") }
        func saved(_ m: SyncSession, _ s: Double) throws {
            try FileManager.default.setAttributes([.modificationDate: t(s)], ofItemAtPath: m.settings.rulesFile.path)
        }
        try saved(a, -50); try saved(b, -10)
        try a.pull(now: t(1)); try b.pull(now: t(1))
        try FileManager.default.copyItem(at: SyncFolder(one).file(for: "A"), to: SyncFolder(two).file(for: "A"))
        try FileManager.default.copyItem(at: SyncFolder(two).file(for: "B"), to: SyncFolder(one).file(for: "B"))
        try a.pull(now: t(2)); try b.pull(now: t(2))
        for m in [a, b] { #expect(try RuleStore(folder: m.settings).load().fallback == ProfileRef(browser: "y", directory: "B"), "the later save") }
    }

    /// A sync folder that goes away is not made again as a plain folder, and
    /// what changed meanwhile goes out when it is back.
    @Test func aSyncFolderThatGoesAwayIsNotRecreated() throws {
        let sync = tempDir()
        let a = try mac("A", sync: sync), b = try mac("B", sync: sync)
        try a.pull(now: t(1)); try b.pull(now: t(2))
        let away = sync.deletingLastPathComponent().appendingPathComponent("away-\(UUID().uuidString)")
        try FileManager.default.moveItem(at: sync, to: away)
        _ = try RuleStore(folder: a.settings).update { $0.rules.append(Rule(kind: .domain, pattern: "a.com", browser: "b", profile: "P")) }
        #expect(throws: SyncFolder.Missing.self) { try a.pull(now: t(3)) }
        #expect(throws: SyncFolder.Missing.self) { try a.push(now: t(90_000)) }
        #expect(!FileManager.default.fileExists(atPath: sync.path))
        #expect(throws: SyncFolder.Missing.self) { try SyncFolder(sync).write(SyncDeviceFile(device: "A", name: "A", written: t(1), state: SyncState())) }
        #expect(!FileManager.default.fileExists(atPath: sync.path))
        #expect(try RuleStore(folder: a.settings).load().rules.count == 1)
        try FileManager.default.moveItem(at: away, to: sync)
        try a.pull(now: t(4)); try b.pull(now: t(5))
        #expect(try RuleStore(folder: b.settings).load().rules.map(\.pattern) == ["a.com"])
    }
}


@Suite struct SyncFolderReadTests {
    @Test func aRescanLeavesThisMacsOwnFileAlone() throws {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: d) }
        let f = SyncFolder(d)
        for device in ["A", "B"] {
            try f.write(SyncDeviceFile(device: device, name: device, written: Date(), state: SyncState(), applied: [:]))
        }
        #expect(Set(f.readAll().files.map(\.device)) == ["A", "B"])
        #expect(f.readAll(except: "A").files.map(\.device) == ["B"])
    }

    /// Other Macs refuse this Mac's file when others can write it: this Mac
    /// is still told, though it doesn't read its own file.
    @Test func thisMacsOwnFileIsStillCheckedForSafety() throws {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: d) }
        let f = SyncFolder(d)
        try f.write(SyncDeviceFile(device: "A", name: "A", written: Date(), state: SyncState(), applied: [:]))
        chmod(f.file(for: "A").path, 0o666)
        #expect(f.readAll(except: "A").unsafe.count == 1)
    }
}
