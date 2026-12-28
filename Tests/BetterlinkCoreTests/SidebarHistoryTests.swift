import Foundation
import Testing
@testable import BetterlinkCore

@Suite struct SidebarHistoryTests {
    struct Setup {
        var lib: SidebarLibrary
        var profile: UUID
        var docs: UUID
        var a: SavedLink, b: SavedLink, c: SavedLink
    }

    func setup() -> Setup {
        var p = SidebarProfile(name: "Work")
        let docs = p.addFolder("Docs")
        let a = SavedLink(title: "A", url: "https://a.example"), b = SavedLink(title: "B", url: "https://b.example")
        let c = SavedLink(title: "C", url: "https://c.example")
        p.addLink(a, in: docs)
        p.addLink(b)
        p.addLink(c)
        return Setup(lib: SidebarLibrary(profiles: [p]), profile: p.id, docs: docs, a: a, b: b, c: c)
    }

    func label(_ s: Setup, _ change: (inout SidebarProfile) -> Void) -> String? {
        var after = s.lib
        after.update(s.profile, change)
        var h = SidebarHistory()
        h.record(from: s.lib, to: after)
        return h.undo.last?.label
    }

    @Test func namesWhatWasDone() {
        let s = setup()
        #expect(label(s) { $0.place(s.c.id, at: .items(parent: nil, index: 0)) } == "Move \u{201C}C\u{201D}")
        #expect(label(s) { $0.place(s.b.id, at: .items(parent: s.docs, index: 0)) } == "Move \u{201C}B\u{201D}")
        #expect(label(s) { $0.place([s.b.id, s.c.id], at: .favorites(0)) } == "Move 2 Items")
        #expect(label(s) { $0.take(s.docs) } == "Remove \u{201C}Docs\u{201D}", "what was in the folder went with it")
        #expect(label(s) { _ = $0.take([s.b.id, s.c.id]) } == "Remove 2 Items")
        #expect(label(s) { $0.addLink(SavedLink(title: "New", url: "https://new.example")) } == "Save \u{201C}New\u{201D}")
        #expect(label(s) { _ = $0.addFolder("Inbox") } == "New Folder \u{201C}Inbox\u{201D}")
        #expect(label(s) { $0.rename(s.docs, to: "Papers") } == "Rename \u{201C}Papers\u{201D}")
        #expect(label(s) { $0.name = "Home" } == "Rename Sidebar Profile \u{201C}Home\u{201D}")
    }

    @Test func openingAFolderIsNotAStep() {
        let s = setup()
        #expect(label(s) { $0.toggleExpanded(s.docs) } == nil)
    }

    @Test func undoAndRedoGoBackAndForth() throws {
        let s = setup()
        var after = s.lib
        after.update(s.profile) { _ = $0.take([s.b.id]) }
        var h = SidebarHistory()
        h.record(from: s.lib, to: after)
        let step = try #require(h.undo.last)
        let undone = try SidebarHistory.apply(step, forward: false, to: after)
        #expect(undone == s.lib)
        #expect(try SidebarHistory.apply(step, forward: true, to: undone) == after)
    }

    /// Undo puts back the rows, not the folders' open or closed state.
    @Test func foldersStayAsTheyAreNow() throws {
        let s = setup()
        var after = s.lib
        after.update(s.profile) { _ = $0.take([s.c.id]) }
        var h = SidebarHistory()
        h.record(from: s.lib, to: after)
        after.update(s.profile) { $0.toggleExpanded(s.docs) }
        let undone = try SidebarHistory.apply(h.undo[0], forward: false, to: after)
        #expect(undone.profiles[0].folder(s.docs)?.expanded == false)
        #expect(undone.profiles[0].savedLink(s.c.id) != nil)
    }

    /// Another Mac changed the same Sidebar Profile since: refused, nothing changes.
    @Test func aChangeMadeSinceIsNotUndone() {
        let s = setup()
        var after = s.lib
        after.update(s.profile) { _ = $0.take([s.c.id]) }
        var h = SidebarHistory()
        h.record(from: s.lib, to: after)
        var synced = after
        synced.update(s.profile) { $0.rename(s.docs, to: "From the laptop") }
        #expect(throws: SidebarHistory.Conflict.self) { try SidebarHistory.apply(h.undo[0], forward: false, to: synced) }
    }

    /// Sync writes the profile back without the notes that an icon or color
    /// was taken away. That is not a change to what the sidebar shows.
    @Test func takingAnIconOrColorAwayInASyncedProfileUndoes() throws {
        var s = setup()
        let star = FolderIcon.symbol("star")
        s.lib.update(s.profile) { $0.setIcon(s.docs, to: star); $0.setIcon(s.b.id, to: star); $0.setColor(s.docs, to: "blue") }
        var state = SyncState(), clock = HLCClock(device: "A")
        let all = SyncSelection(profiles: [s.profile: .init()])
        func throughSync(_ lib: SidebarLibrary) -> SidebarLibrary {
            let local = SyncModel.project(rules: RuleStore.Contents(), library: lib, selection: all, identity: { _ in ProfileIdentity(name: nil, account: nil) }, state: state)
            state.record(local, scope: { _ in true }, clock: &clock, now: 1)
            return SyncModel.materialize(state, rules: RuleStore.Contents(), library: lib, selection: all, resolve: { _, _, _ in nil }).library
        }
        let before = throughSync(s.lib)
        for change: (inout SidebarProfile) -> Void in [{ $0.setIcon(s.docs, to: nil) }, { $0.setIcon(s.b.id, to: nil) }, { $0.setColor(s.docs, to: nil) }] {
            var after = before
            after.update(s.profile, change)
            var h = SidebarHistory()
            h.record(from: before, to: after)
            let step = try #require(h.undo.last)
            let gone = throughSync(after)
            #expect(!gone.sameApartFromOpenFolders(as: before), "the removal syncs")
            let undone = throughSync(try SidebarHistory.apply(step, forward: false, to: gone))
            #expect(undone == before)
            #expect(throughSync(try SidebarHistory.apply(step, forward: true, to: undone)) == gone, "and Redo takes it away again")
            #expect(throughSync(try SidebarHistory.apply(step, forward: false, to: gone)) == before)
        }
    }

    /// Undoing a new icon takes it away on the other Macs too.
    @Test func undoingANewIconOrColorIsARemoval() throws {
        let s = setup()
        let star = FolderIcon.symbol("star")
        var after = s.lib
        after.update(s.profile) { $0.setIcon(s.docs, to: star); $0.setIcon(s.b.id, to: star); $0.setColor(s.docs, to: "blue") }
        var h = SidebarHistory()
        h.record(from: s.lib, to: after)
        let undone = try SidebarHistory.apply(try #require(h.undo.last), forward: false, to: after)
        let p = try #require(undone.profiles.first)
        #expect(p.folder(s.docs)?.icon == nil && p.folder(s.docs)?.iconRemoved == true && p.folder(s.docs)?.colorRemoved == true)
        #expect(p.savedLink(s.b.id)?.mark == nil && p.savedLink(s.b.id)?.markRemoved == true)
        #expect(p.folder(s.docs)?.items == s.lib.profiles[0].folder(s.docs)?.items, "nothing else is marked")
    }

    @Test func addingAndRemovingAProfileUndo() throws {
        let s = setup()
        var after = s.lib
        _ = after.addProfile(named: "Home")
        var h = SidebarHistory()
        h.record(from: s.lib, to: after)
        #expect(h.undo[0].label == "Add Sidebar Profile \u{201C}Home\u{201D}")
        #expect(try SidebarHistory.apply(h.undo[0], forward: false, to: after) == s.lib)
        #expect(try SidebarHistory.apply(h.undo[0], forward: true, to: s.lib) == after)
    }

    @Test func aNewStepClearsRedoAndOldStepsFallOff() {
        var h = SidebarHistory()
        for i in 0..<(SidebarHistory.limit + 5) { h.push(.init(label: "\(i)")) }
        #expect(h.undo.count == SidebarHistory.limit)
        #expect(h.undo.first?.label == "5")
        h.redo = [.init(label: "undone")]
        h.push(.init(label: "new"))
        #expect(h.redo.isEmpty)
    }

    @Test func longestCommonRun() {
        let ids = (0..<5).map { _ in UUID() }
        #expect(SidebarHistory.longestCommon(ids, [ids[4]] + ids.prefix(4)) == Array(ids.prefix(4)))
    }

    // MARK: On disk

    func folder() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("history-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        return dir
    }

    @Test func theStoreRecordsUndoesAndRedoes() throws {
        let dir = try folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = SidebarStore(file: dir.appendingPathComponent("sidebar.json"))
        let s = setup()
        try store.update(recording: nil) { $0 = s.lib }
        try store.update(recording: "Unsave \u{201C}C\u{201D}") { $0.update(s.profile) { _ = $0.take([s.c.id]) } }
        #expect(store.history().undo.last?.label == "Unsave \u{201C}C\u{201D}")

        guard case .library(let step, let lib, _) = try store.turn(forward: false) else { Issue.record("no undo"); return }
        #expect(step.label == "Unsave \u{201C}C\u{201D}")
        #expect(lib.profiles[0].savedLink(s.c.id) != nil)
        #expect(try store.load() == lib)
        #expect(store.history().redo.count == 1)

        guard case .library(_, let again, _) = try store.turn(forward: true) else { Issue.record("no redo"); return }
        #expect(again.profiles[0].savedLink(s.c.id) == nil)
    }

    @Test func closedTabsAreAStepTheCallerReopens() throws {
        let dir = try folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = SidebarStore(file: dir.appendingPathComponent("sidebar.json"))
        let closed = SidebarHistory.ClosedTabs(browser: "ext", windowId: 4, tabs: [.init(url: "https://x.example", title: "X", index: 2)])
        try store.record(closed: closed, label: "Close \u{201C}X\u{201D}")
        guard case .tabs(let step) = try store.turn(forward: false) else { Issue.record("no undo"); return }
        try store.reopened([77], in: step.id)
        guard case .tabs(let redo) = try store.turn(forward: true) else { Issue.record("no redo"); return }
        #expect(redo.tabs?.reopened == [77])
        guard case .none = try store.turn(forward: true) else { Issue.record("nothing left"); return }
    }

    /// The history is decoded once per change to its file: not again to add
    /// a step this process just wrote, nor when the folder watcher reads it
    /// after that write. A write from elsewhere is always read again.
    @Test func theHistoryIsDecodedOnlyWhenItsFileChanged() throws {
        let dir = try folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = SidebarStore(file: dir.appendingPathComponent("sidebar.json"))
        let s = setup()
        try store.update(recording: nil) { $0 = s.lib }
        try store.update(recording: "Unsave \u{201C}C\u{201D}") { $0.update(s.profile) { _ = $0.take([s.c.id]) } }
        let decodes = HistoryCache.shared.decodes(of: store.historyFile)
        try store.update(recording: "Unsave \u{201C}B\u{201D}") { $0.update(s.profile) { _ = $0.take([s.b.id]) } }
        #expect(store.history().undo.map(\.label).suffix(2) == ["Unsave \u{201C}C\u{201D}", "Unsave \u{201C}B\u{201D}"])
        #expect(store.history() == store.history())
        #expect(HistoryCache.shared.decodes(of: store.historyFile) == decodes, "its own writes and the reads after them decode nothing")

        // Another process (the CLI, another copy) writes the file: read again.
        var other = store.history()
        other.undo.removeLast()
        try SettingsFile.write(other, to: store.historyFile, what: "test")
        #expect(store.history().undo.last?.label == "Unsave \u{201C}C\u{201D}")
        #expect(HistoryCache.shared.decodes(of: store.historyFile) == decodes + 1)
    }

    /// Nobody reads it by hand: no indents or sorted keys, which at megabytes cost a good part of a write.
    @Test func theHistoryFileIsWrittenCompact() throws {
        let dir = try folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = SidebarStore(file: dir.appendingPathComponent("sidebar.json"))
        let s = setup()
        try store.update(recording: nil) { $0 = s.lib }
        try store.update(recording: nil) { $0.update(s.profile) { _ = $0.take([s.c.id]) } }
        let text = try String(contentsOf: store.historyFile, encoding: .utf8)
        #expect(!text.contains("\n"))
        let mode = try FileManager.default.attributesOfItem(atPath: store.historyFile.path)[.posixPermissions] as? Int
        #expect(mode == 0o600)
    }
}
