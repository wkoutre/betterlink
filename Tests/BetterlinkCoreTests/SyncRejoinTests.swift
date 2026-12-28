import Foundation
import Testing
@testable import BetterlinkCore

/// Losing nothing when what a Mac syncs changes: a switch off and on again, a
/// profile only some of whose parts sync, a Mac without a rule's profile, and
/// two Macs with one device id (docs/sync.md).
struct SyncRejoinTests {
    let shared = UUID(uuidString: "00000000-0000-0000-0000-0000000000DD")!
    let brave = "com.brave.Browser"

    func tempDir() -> URL {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("bl-sync-rejoin-\(UUID().uuidString)")
        try! FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }

    /// `lacks`: this Mac has none of the browser profiles synced rules name.
    func session(_ device: String, _ settings: SettingsFolder, _ sync: URL, selection: SyncSelection? = nil, lacks: Bool = false) -> SyncSession {
        SyncSession(settings: settings, folder: SyncFolder(sync), device: device, name: "Mac \(device)",
                    selection: selection ?? SyncSelection(global: true, profiles: [shared: .init()]),
                    identity: { ProfileIdentity(name: $0.directory.isEmpty ? nil : $0.directory, account: nil) },
                    resolve: { _, d, _ in lacks || d.isEmpty ? nil : d })
    }

    func mac(_ name: String, sync: URL, selection: SyncSelection? = nil, lacks: Bool = false) throws -> SyncSession {
        let s = SettingsFolder(directory: tempDir())
        _ = try SidebarStore(folder: s).update { $0 = SidebarLibrary(profiles: [SidebarProfile(id: shared, name: "Shared")]) }
        _ = try RuleStore(folder: s).update { _ in }
        return session(name, s, sync, selection: selection, lacks: lacks)
    }

    func t(_ s: Double) -> Date { Date(timeIntervalSince1970: 1_800_000_000 + s) }
    func rule(_ p: String, _ profile: String = "Work", backups: [ProfileRef] = []) -> Rule {
        Rule(kind: .domain, pattern: p, browser: brave, profile: profile, backups: backups)
    }
    func rules(_ s: SyncSession, _ change: (inout RuleStore.Contents) -> Void) throws { _ = try RuleStore(folder: s.settings).update { change(&$0) } }
    func rules(_ s: SyncSession) throws -> [Rule] { try RuleStore(folder: s.settings).load().rules }
    func edit(_ s: SyncSession, _ change: (inout SidebarProfile) -> Void) throws {
        _ = try SidebarStore(folder: s.settings).update { $0.update(shared) { change(&$0) } }
    }
    func profile(_ s: SyncSession) throws -> SidebarProfile? { try SidebarStore(folder: s.settings).load().profiles.first { $0.id == shared } }
    func link(_ n: String) -> SavedLink { SavedLink(title: n, url: "https://\(n).example") }
    func folder(_ n: String, _ items: [SidebarItem] = []) -> SidebarItem { .folder(SidebarFolder(name: n, items: items)) }

    // MARK: Off and on again

    @Test func aProfileSwitchedOffAndOnTakesWhatTheOtherMacsDidMeanwhile() throws {
        let sync = tempDir()
        let a = try mac("A", sync: sync), b = try mac("B", sync: sync)
        try edit(a) { $0.favorites = [link("one"), link("two")] }
        try a.pull(now: t(1)); try b.pull(now: t(2))
        b.selection.profiles[shared] = nil
        try b.pull(now: t(3))
        try edit(a) { $0.favorites[0].title = "Renamed"; $0.favorites.append(link("three")); $0.name = "New name" }
        try a.pull(now: t(4)); try b.pull(now: t(5))
        #expect(try profile(b)?.favorites.map(\.title) == ["one", "two"])   // off: untouched here
        try edit(b) { $0.favorites.append(link("mine")) }                   // and what B adds meanwhile is kept
        b.selection.profiles[shared] = .init()
        try b.pull(now: t(6)); try a.pull(now: t(7)); try b.pull(now: t(8))
        #expect(try Set(profile(a)!.favorites.map(\.title)) == ["Renamed", "two", "three", "mine"])
        #expect(try profile(b)?.favorites == profile(a)?.favorites)
        #expect(try profile(a)?.name == "New name" && profile(b)?.name == "New name")
    }

    @Test func aPartSwitchedOffAndOnTakesWhatTheOtherMacsDidMeanwhile() throws {
        let sync = tempDir()
        let a = try mac("A", sync: sync), b = try mac("B", sync: sync)
        try edit(a) { $0.favorites = [link("one")]; $0.items = [folder("F", [.link(link("in"))])] }
        try a.pull(now: t(1)); try b.pull(now: t(2))
        b.selection.profiles[shared] = .init(favorites: false, folders: false, appearance: false)
        try b.pull(now: t(3))
        try edit(a) { $0.favorites.append(link("two")); $0.items.append(.link(link("top"))); $0.name = "New name" }
        try a.pull(now: t(4)); try b.pull(now: t(5))
        b.selection.profiles[shared] = .init()
        try b.pull(now: t(6)); try a.pull(now: t(7))
        #expect(try profile(a)?.favorites.map(\.title) == ["one", "two"])
        #expect(try profile(a)?.items.count == 2 && profile(a)?.name == "New name")
        #expect(try profile(b)?.items == profile(a)?.items)
    }

    @Test func globalSettingsSwitchedOffAndOnTakeWhatTheOtherMacsDidMeanwhile() throws {
        let sync = tempDir()
        let a = try mac("A", sync: sync), b = try mac("B", sync: sync)
        try rules(a) { $0.rules = [rule("one.com"), rule("gone.com")] }
        try a.pull(now: t(1)); try b.pull(now: t(2))
        b.selection.global = false
        try b.pull(now: t(3))
        try rules(a) { $0.rules[0].pattern = "edited.com"; $0.rules[1] = rule("two.com"); $0.fallback = ProfileRef(browser: brave, directory: "Home") }
        try "export default 'a'".write(to: a.settings.configFile, atomically: true, encoding: .utf8)
        try a.pull(now: t(4)); try b.pull(now: t(5))
        try rules(b) { $0.rules.append(rule("mine.com")) }
        // The app was quit while it was off, and switched on by the CLI: the same.
        let again = session("B", b.settings, sync)
        let r = try again.pull(now: t(6)); try a.pull(now: t(7)); try again.pull(now: t(8))
        #expect(try Set(rules(a).map(\.pattern)) == ["edited.com", "two.com", "mine.com"])
        #expect(try rules(again) == rules(a))
        #expect(try RuleStore(folder: again.settings).load().fallback?.directory == "Home")
        #expect(try String(contentsOf: a.settings.configFile, encoding: .utf8) == "export default 'a'")
        // What this Mac had and lost to the shared ones is listed, to put back.
        #expect(Set(r.recorded.map(\.what)) == ["global settings", "Link Rule \u{201C}one.com\u{201D}", "Link Rule \u{201C}gone.com\u{201D}"])
        let gone = try #require(r.recorded.first { $0.kind == .deleted })
        try again.localNotes.update { $0.restore = [gone.id] }
        try again.pull(now: t(9)); try a.pull(now: t(10))
        #expect(try rules(a).contains { $0.pattern == "gone.com" })
    }

    @Test func anEditAfterSwitchingBackOnSyncsAsUsual() throws {
        let sync = tempDir()
        let a = try mac("A", sync: sync), b = try mac("B", sync: sync)
        try rules(a) { $0.rules = [rule("one.com"), rule("two.com"), rule("three.com")] }
        try a.pull(now: t(1)); try b.pull(now: t(2))
        b.selection.global = false; try b.pull(now: t(3))
        b.selection.global = true; try b.pull(now: t(4))
        try rules(b) { $0.rules.removeLast(); $0.rules[0].pattern = "edited.com" }
        try b.pull(now: t(5)); try a.pull(now: t(6))
        #expect(try rules(a).map(\.pattern) == ["edited.com", "two.com"])
    }

    @Test func aProfileDeletedElsewhereWhileOffIsSharedAgainWhenSwitchedOn() throws {
        let sync = tempDir()
        let a = try mac("A", sync: sync), b = try mac("B", sync: sync)
        try edit(a) { $0.favorites = [link("one")] }
        try a.pull(now: t(1)); try b.pull(now: t(2))
        b.selection.profiles[shared] = nil; try b.pull(now: t(3))
        _ = try SidebarStore(folder: a.settings).update { $0.profiles.removeAll() }
        try a.pull(now: t(4)); try b.pull(now: t(5))
        #expect(try profile(b)?.favorites.count == 1)
        b.selection.profiles[shared] = .init()
        try b.pull(now: t(6)); try a.pull(now: t(7))
        #expect(try profile(b)?.favorites.count == 1)
        #expect(try profile(a)?.favorites.map(\.title) == ["one"])
    }

    @Test func aLinkMovedIntoAPartThatDidNotSyncStaysWhenThatPartIsSwitchedOn() throws {
        let sync = tempDir()
        let a = try mac("A", sync: sync), b = try mac("B", sync: sync, selection: SyncSelection(profiles: [shared: .init(folders: false)]))
        try edit(a) { $0.favorites = [link("one"), link("two"), link("three")] }
        try a.pull(now: t(1)); try b.pull(now: t(2))
        try edit(b) { let l = $0.favorites.removeLast(); $0.items.append(.link(l)) }
        try b.pull(now: t(3)); try a.pull(now: t(4))
        #expect(try profile(a)?.favorites.count == 2)
        b.selection.profiles[shared] = .init()
        try b.pull(now: t(5)); try a.pull(now: t(6))
        #expect(try profile(b)?.allLinks.map(\.title) == ["one", "two", "three"])
        #expect(try profile(a)?.allLinks.map(\.title) == ["one", "two", "three"])
    }

    /// Two Macs adding, renaming and moving things while either switches parts
    /// of Sync off and on: nobody deletes anything, so nothing may go, and
    /// with everything on again both hold the same.
    @Test(arguments: 1...10) func switchingSyncAroundNeverLosesAnything(seed: UInt64) throws {
        struct RNG: RandomNumberGenerator {
            var s: UInt64
            mutating func next() -> UInt64 { s ^= s << 13; s ^= s >> 7; s ^= s << 17; return s }
        }
        var rng = RNG(s: seed &* 0x9E37_79B9_7F4A_7C15)
        let sync = tempDir()
        let macs = [try mac("A", sync: sync), try mac("B", sync: sync)]
        var now = 1.0, made: Set<UUID> = [], ruled: Set<UUID> = []
        for s in macs { try s.pull(now: t(now)); now += 1 }
        for step in 0..<40 {
            let m = macs.randomElement(using: &rng)!
            switch Int.random(in: 0..<10, using: &rng) {
            case 0, 1: let l = link("n\(step)"); made.insert(l.id); try edit(m) { $0.favorites.append(l) }
            case 2, 3: let l = link("n\(step)"); made.insert(l.id); try edit(m) { $0.items.insert(.link(l), at: 0) }
            case 4: try edit(m) { if let l = $0.favorites.first { $0.favorites.removeFirst(); $0.items.append(.link(l)) } }
            case 5: try edit(m) { if !$0.favorites.isEmpty { $0.favorites[0].title = "r\(step)" } }
            case 6: let r = rule("r\(step).com"); ruled.insert(r.id); try rules(m) { $0.rules.append(r) }
            case 7: m.selection.global.toggle()
            default:
                let on = Bool.random(using: &rng)
                m.selection.profiles[shared] = on ? .init(favorites: .random(using: &rng), folders: .random(using: &rng), appearance: .random(using: &rng)) : nil
            }
            if Bool.random(using: &rng) { try macs.randomElement(using: &rng)!.pull(now: t(now)) }
            now += 1
        }
        for s in macs { s.selection = SyncSelection(global: true, profiles: [shared: .init()]) }
        for _ in 0..<3 { for s in macs { try s.pull(now: t(now)); now += 1 } }
        for s in macs {
            #expect(try Set(profile(s)!.allLinks.map(\.id)) == made)
            #expect(try Set(rules(s).map(\.id)) == ruled)
        }
        #expect(macs[0].state == macs[1].state)
        #expect(try profile(macs[0])?.items == profile(macs[1])?.items && profile(macs[0])?.favorites == profile(macs[1])?.favorites)
    }

    // MARK: A Mac without a rule's profile

    /// Every way a Mac forgets what sync put in place for each rule.
    @Test func aMacWithoutARulesProfileNeverBlanksIt() throws {
        let backup = ProfileRef(browser: brave, directory: "Home")
        func check(_ a: SyncSession, _ why: Comment) throws {
            let c = try RuleStore(folder: a.settings).load()
            #expect(c.rules.map(\.profile) == ["Work", "Work"], why)
            #expect(c.rules.last?.backups == [backup], why)
            #expect(c.modifierRules?.map(\.profile) == ["Work"], why)
        }
        func pair() throws -> (SyncSession, SyncSession, URL) {
            let sync = tempDir()
            let a = try mac("A", sync: sync), b = try mac("B", sync: sync, lacks: true)
            try rules(a) {
                $0.rules = [rule("one.com"), rule("two.com", backups: [backup])]
                $0.modifierRules = [ModifierRule(keys: [.option], browser: brave, profile: "Work")]
            }
            try a.pull(now: t(1)); try b.pull(now: t(2)); try a.pull(now: t(3))
            #expect(try rules(b).map(\.profile) == ["", ""])
            return (a, b, sync)
        }
        do {
            let (a, b, _) = try pair()
            b.selection.global = false; try b.pull(now: t(4))
            b.selection.global = true; try b.pull(now: t(5)); try a.pull(now: t(6))
            try check(a, "off and on")
        }
        do {
            // The Mac without the profile is first in a new sync folder.
            let (a, b, _) = try pair()
            let new = tempDir()
            let b2 = session("B", b.settings, new, lacks: true), a2 = session("A", a.settings, new)
            try b2.pull(now: t(4)); try a2.pull(now: t(5)); try b2.pull(now: t(6)); try a2.pull(now: t(7))
            try check(a2, "new folder")
            #expect(a2.state == b2.state)
        }
        do {
            // Its own file is there but can't be read at launch.
            let (a, b, sync) = try pair()
            try "{".write(to: SyncFolder(sync).file(for: "B"), atomically: true, encoding: .utf8)
            let b2 = session("B", b.settings, sync, lacks: true)
            try b2.pull(now: Date()); try a.pull(now: Date())
            try check(a, "unreadable own file")
        }
        do {
            let (a, b, sync) = try pair()
            try FileManager.default.removeItem(at: SyncFolder(sync).file(for: "B"))
            let b2 = session("B", b.settings, sync, lacks: true)
            try b2.pull(now: t(4)); try a.pull(now: t(5))
            try check(a, "own file gone")
        }
    }

    // MARK: A profile only partly synced

    @Test func deletingAProfileElsewhereKeepsThePartsThisMacKeptToItself() throws {
        let sync = tempDir()
        let parts = SyncSelection.Parts(favorites: true, folders: false)
        let a = try mac("A", sync: sync), b = try mac("B", sync: sync, selection: SyncSelection(profiles: [shared: parts]))
        try edit(a) { $0.favorites = [link("one")] }
        try edit(b) { $0.items = [folder("Private", [.link(link("secret"))])] }
        try a.pull(now: t(1)); try b.pull(now: t(2)); try a.pull(now: t(3))
        _ = try SidebarStore(folder: a.settings).update { $0.profiles.removeAll() }
        try a.pull(now: t(4))
        let r = try b.pull(now: t(5))
        let kept = try #require(try profile(b))
        #expect(kept.favorites.isEmpty && kept.items.count == 1 && kept.name == "Shared")
        #expect(b.selection.profiles[shared] == nil && r.selectionChanged)   // this Mac's own now
        try b.pull(now: t(6)); try a.pull(now: t(7))
        #expect(try profile(a) == nil)
        #expect(!(try String(contentsOf: SyncFolder(sync).file(for: "B"), encoding: .utf8)).contains("secret"))
        // Restore shares it again as it was shared: the folders stay here.
        let entry = try #require(b.localNotes.load().history.first { $0.entity.hasPrefix("sp:") })
        try b.localNotes.update { $0.restore = [entry.id] }
        try b.pull(now: t(8)); try a.pull(now: t(9))
        #expect(b.selection.profiles[shared] == parts)
        #expect(try profile(a)?.favorites.map(\.title) == ["one"] && profile(a)?.items.isEmpty == true)
        #expect(try profile(b)?.favorites.map(\.title) == ["one"] && profile(b)?.items.count == 1)
    }

    @Test func deletingAProfileElsewhereRemovesItWhenNothingInItWasKeptHere() throws {
        let sync = tempDir()
        let a = try mac("A", sync: sync), b = try mac("B", sync: sync, selection: SyncSelection(profiles: [shared: .init(folders: false)]))
        try edit(a) { $0.favorites = [link("one")] }
        try a.pull(now: t(1)); try b.pull(now: t(2))
        _ = try SidebarStore(folder: a.settings).update { $0.profiles.removeAll() }
        try a.pull(now: t(3)); try b.pull(now: t(4))
        #expect(try profile(b) == nil)
    }

    // MARK: The history

    @Test func aBigDeletedProfileComesBackWhole() throws {
        let sync = tempDir()
        let a = try mac("A", sync: sync), b = try mac("B", sync: sync)
        try edit(a) { $0.favorites = [link("fav")]; $0.items = [folder("Big", (1...60).map { .link(link("l\($0)")) })] }
        try a.pull(now: t(1)); try b.pull(now: t(2))
        let whole = try profile(b)
        _ = try SidebarStore(folder: a.settings).update { $0.profiles.removeAll() }
        try a.pull(now: t(3)); try b.pull(now: t(4))
        #expect(try profile(b) == nil)
        let history = b.localNotes.load().history
        // The profile first: Sync settings lists only the latest few.
        #expect(history.first?.entity.hasPrefix("sp:") == true)
        // Restoring any one row brings back what it was in, and the profile's row everything.
        try b.localNotes.update { $0.restore = [history[0].id] }
        try b.pull(now: t(5)); try a.pull(now: t(6))
        #expect(try profile(b)?.items == whole?.items && profile(b)?.favorites == whole?.favorites)
        #expect(try profile(a)?.allLinks.count == 61)
    }

    // MARK: Two Macs with one device id

    @Test func aMacSetUpFromAnotherTakesItsOwnDevice() throws {
        let sync = tempDir()
        // The Mac the id was made on, then the same one again.
        var saved = SyncDevice.current(saved: nil, host: "host-A", folder: nil)
        #expect(saved.host == "host-A" && UUID(uuidString: saved.id) != nil)
        #expect(SyncDevice.current(saved: saved, host: "host-A", folder: SyncFolder(sync)) == saved)
        // Its settings copied to another Mac (Migration Assistant).
        let copied = SyncDevice.current(saved: saved, host: "host-B", folder: SyncFolder(sync))
        #expect(copied.id != saved.id && copied.host == "host-B")
        // An id from before betterlink noted the Mac: kept.
        saved = SyncDevice(id: "old", host: nil)
        #expect(SyncDevice.current(saved: saved, host: "host-A", folder: SyncFolder(sync)) == SyncDevice(id: "old", host: "host-A"))
        // Two Macs already share one: the second to launch finds the other's file.
        let a = try mac("old", sync: sync); a.host = "host-A"
        try a.pull(now: t(1))
        #expect(SyncDevice.current(saved: saved, host: "host-A", folder: SyncFolder(sync)).id == "old")
        #expect(SyncDevice.current(saved: saved, host: "host-B", folder: SyncFolder(sync)).id != "old")
        // This Mac can't be told apart: nothing changes.
        #expect(SyncDevice.current(saved: saved, host: nil, folder: SyncFolder(sync)) == saved)
    }

    @Test func whatAMacEditedUnderASharedIdIsNotedWhenItJoinsAnew() throws {
        let sync = tempDir()
        let a = try mac("A", sync: sync)
        try edit(a) { $0.favorites = [link("one")] }
        try a.pull(now: t(1))
        // B's settings came from A, and its later edit never got past the shared id.
        let b = try mac("B", sync: sync)
        try edit(b) { $0 = try! profile(a)!; $0.favorites[0].title = "Mine" }
        b.renamed = true
        try b.pull(now: t(2))
        #expect(try profile(b)?.favorites.map(\.title) == ["one"])
        let noted = b.localNotes.load().history
        #expect(noted.contains { $0.previous["title"] == .string("Mine") })
    }
}
