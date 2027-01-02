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

    /// Another Mac changed what the step changed: refused, nothing changes.
    @Test func aChangeMadeSinceIsNotUndone() {
        let s = setup()
        func step(_ change: (inout SidebarProfile) -> Void) -> (SidebarHistory.Step, SidebarLibrary) {
            var after = s.lib
            after.update(s.profile, change)
            var h = SidebarHistory()
            h.record(from: s.lib, to: after)
            return (h.undo[0], after)
        }
        typealias Change = (inout SidebarProfile) -> Void
        let d = SavedLink(title: "D", url: "https://d.example")
        let cases: [(String, Change, Change)] = [
            ("renamed twice", { $0.rename(s.docs, to: "Papers") }, { $0.rename(s.docs, to: "From the laptop") }),
            ("renamed, then deleted", { $0.rename(s.b.id, to: "Bee") }, { $0.remove(s.b.id) }),
            ("moved, then moved elsewhere", { $0.place(s.b.id, at: .items(parent: s.docs, index: 0)) }, { $0.place(s.b.id, at: .favorites(0)) }),
            ("moved out of a folder deleted since", { $0.place(s.a.id, at: .items(parent: nil, index: 0)) }, { $0.remove(s.docs) }),
            ("saved, then renamed", { $0.addLink(d) }, { $0.rename(d.id, to: "Dee") }),
            ("the profile renamed twice", { $0.name = "Job" }, { $0.name = "Office" }),
        ]
        for (name, done, since) in cases {
            var (step, lib) = step(done)
            lib.update(s.profile, since)
            #expect(throws: SidebarHistory.Conflict.self, "\(name)") { try SidebarHistory.apply(step, forward: false, to: lib) }
        }
        // A link saved into a folder since is never deleted with it.
        var after = s.lib, folder = UUID()
        after.update(s.profile) { folder = $0.addFolder("New", holding: [s.b.id]) }
        var h = SidebarHistory()
        h.record(from: s.lib, to: after)
        after.update(s.profile) { $0.addLink(d, in: folder) }
        #expect(throws: SidebarHistory.Conflict.self) { try SidebarHistory.apply(h.undo[0], forward: false, to: after) }
    }

    /// Anything else that changed since stays as it is, icons learned from open tabs included.
    @Test func whatElseChangedSinceIsKept() throws {
        let s = setup()
        let d = SavedLink(title: "D", url: "https://d.example")
        typealias Change = (inout SidebarProfile) -> Void
        let steps: [(String, Change)] = [
            ("remove", { $0.remove(s.c.id) }), ("move", { $0.place(s.c.id, at: .items(parent: nil, index: 0)) }),
            ("into a folder", { $0.place(s.c.id, at: .items(parent: s.docs, index: 0)) }), ("rename", { $0.rename(s.c.id, to: "See") }),
            ("to Favorites", { $0.place(s.c.id, at: .favorites(0)) }), ("new folder", { _ = $0.addFolder("New", holding: [s.c.id]) }),
            ("icon", { $0.setIcon(s.c.id, to: .symbol("star")) }), ("profile", { $0.name = "Job" }), ("address", { $0.repoint(s.c.id, to: "https://c2.example") }),
        ]
        let since: Change = { p in
            p.learnIcons([s.a.id: "data:image/png;base64,AA", s.b.id: "data:image/png;base64,BB", s.c.id: "data:image/png;base64,CC"])
            p.rename(s.docs, to: "From the laptop")
            p.addLink(d, in: s.docs)
            p.remove(s.b.id)
        }
        for (name, done) in steps {
            var after = s.lib
            after.update(s.profile, done)
            var h = SidebarHistory()
            h.record(from: s.lib, to: after)
            after.update(s.profile, since)
            let undone = try SidebarHistory.apply(h.undo[0], forward: false, to: after)
            let p = undone.profiles[0]
            #expect(p.name == "Work" && p.folder(s.docs)?.name == "From the laptop", "\(name)")
            #expect(p.folder(s.docs)?.items.map(\.id) == [s.a.id, d.id], "\(name)")
            #expect(p.items.map(\.id) == [s.docs, s.c.id], "\(name)")
            #expect(p.savedLink(s.a.id)?.icon?.hasSuffix("AA") == true, "\(name)")
            #expect(p.savedLink(s.c.id)?.title == "C" && p.savedLink(s.c.id)?.url == s.c.url && p.savedLink(s.c.id)?.mark == nil, "\(name)")
            if name != "address", name != "remove" { #expect(p.savedLink(s.c.id)?.icon?.hasSuffix("CC") == true, "\(name)") }
            let redone = try SidebarHistory.apply(h.undo[0], forward: true, to: undone).profiles[0]
            #expect(redone.sameRows(as: after.profiles[0]), "\(name)")
        }
        // An icon learned is not something done, and never stands in the way of undoing a whole profile.
        var h = SidebarHistory(), learned = s.lib
        learned.update(s.profile) { $0.learnIcons([s.a.id: "data:image/png;base64,AA"]) }
        h.record(from: s.lib, to: learned)
        #expect(h.undo.isEmpty)
        var two = s.lib
        two.profiles.append(SidebarProfile(name: "Home", items: [.link(d)]))
        h.record(from: s.lib, to: two)
        two.update(two.profiles[1].id) { $0.learnIcons([d.id: "data:image/png;base64,DD"]) }
        #expect(try SidebarHistory.apply(h.undo[0], forward: false, to: two) == s.lib)
    }

    /// What a step took away comes back even when its folder is gone or the Favorites are full.
    @Test func whatWasRemovedAlwaysComesBack() throws {
        let s = setup()
        var after = s.lib
        after.update(s.profile) { $0.remove(s.a.id) }
        var h = SidebarHistory()
        h.record(from: s.lib, to: after)
        after.update(s.profile) { $0.remove(s.docs) }
        #expect(try SidebarHistory.apply(h.undo[0], forward: false, to: after).profiles[0].items.map(\.id) == [s.b.id, s.c.id, s.a.id])

        var full = s.lib
        full.update(s.profile) { p in for i in 0..<SidebarProfile.maxFavorites { p.addFavorite(SavedLink(title: "\(i)", url: "https://f\(i).example")) } }
        var gone = full
        let first = full.profiles[0].favorites[0]
        gone.update(s.profile) { $0.remove(first.id) }
        h.record(from: full, to: gone)
        #expect(try SidebarHistory.apply(h.undo.last!, forward: false, to: gone) == full)
        gone.update(s.profile) { $0.addFavorite(SavedLink(title: "new", url: "https://new.example")) }
        let undone = try SidebarHistory.apply(h.undo.last!, forward: false, to: gone).profiles[0]
        #expect(undone.favorites.count == SidebarProfile.maxFavorites && undone.items.last?.id == first.id)
    }

    /// A browser profile shows one Sidebar Profile, whatever is undone.
    @Test func undoNeverShowsTwoSidebarProfilesForOneBrowserProfile() throws {
        let ref = ProfileRef(browser: "com.google.Chrome", directory: "Default")
        var lib = setup().lib
        let one = lib.profiles[0].id
        lib.link(ref, to: one)
        let made = lib.addProfile(named: "Home")
        let two = try #require(made).id
        var h = SidebarHistory()
        var unlinked = lib
        unlinked.unlink(ref)
        h.record(from: lib, to: unlinked)
        unlinked.link(ref, to: two)
        #expect(throws: SidebarHistory.Conflict.self) { try SidebarHistory.apply(h.undo[0], forward: false, to: unlinked) }
        var removed = lib
        removed.removeProfile(one)
        h.record(from: lib, to: removed)
        removed.link(ref, to: two)
        let undone = try SidebarHistory.apply(h.undo[1], forward: false, to: removed)
        #expect(undone.profiles.map(\.id) == [one, two] && undone.profiles[0].allLinks.count == 3)
        #expect(undone.profiles.filter { $0.browserProfiles.contains(ref) }.map(\.id) == [two])
    }

    /// Random edits: undoing every step gets back to the start exactly, and
    /// redoing every one to the end, also from a history saved by an older betterlink.
    @Test(arguments: [false, true])
    func everyStepUndoesAndRedoesExactly(older: Bool) throws {
        var g = SyncConvergenceTests.RNG(s: older ? 11 : 5)
        for round in 0..<40 {
            var lib = setup().lib
            var states = [lib], h = SidebarHistory()
            for n in 0..<25 {
                let before = lib
                lib.update(lib.profiles[g.int(lib.profiles.count)].id) { p in
                    let ids = p.allIDs
                    func any() -> UUID { ids.isEmpty ? UUID() : ids[g.int(ids.count)] }
                    func spot() -> SidebarProfile.Spot {
                        if g.int(4) == 0 { return .favorites(g.int(5)) }
                        let folders = [nil] + SidebarProfile.allFolders(in: p.items).map { Optional($0.id) }
                        return .items(parent: folders[g.int(folders.count)], index: g.int(6))
                    }
                    switch g.int(10) {
                    case 0: p.insert(SavedLink(title: "n\(n)", url: "https://n\(n).example"), at: spot())
                    case 1: p.addFolder("f\(n)", holding: [any(), any()])
                    case 2: p.remove(any())
                    case 3: p.rename(any(), to: "r\(n)")
                    case 4: p.place([any(), any(), any()], at: spot())
                    case 5: p.setIcon(any(), to: .symbol("star")); p.setColor(any(), to: "blue")
                    case 6: p.repoint(any(), to: "https://r\(n).example", title: "p\(n)")
                    default: p.place(any(), at: spot())
                    }
                }
                if g.int(12) == 0 { lib.addProfile(named: "P\(n)") }
                if g.int(20) == 0 { lib.removeProfile(lib.profiles[0].id) }
                let had = h.undo.count
                if older {
                    let changes = SidebarHistory.changes(from: before, to: lib)
                    if !changes.isEmpty { h.undo.append(.init(label: "x", profiles: changes)) }
                } else { h.record(from: before, to: lib) }
                if h.undo.count > had { states.append(lib) } else { #expect(lib.sameApartFromOpenFolders(as: before)) }
            }
            h = try JSONDecoder().decode(SidebarHistory.self, from: JSONEncoder().encode(h))
            func same(_ a: SidebarLibrary, _ b: SidebarLibrary) -> Bool {
                a.profiles.count == b.profiles.count && zip(a.profiles, b.profiles).allSatisfy { $0.sameRows(as: $1) }
            }
            for i in h.undo.indices.reversed() {
                lib = try SidebarHistory.apply(h.undo[i], forward: false, to: lib)
                #expect(same(lib, states[i]), "round \(round), undo \(i): \(h.undo[i].label)")
            }
            for i in h.undo.indices {
                lib = try SidebarHistory.apply(h.undo[i], forward: true, to: lib)
                #expect(same(lib, states[i + 1]), "round \(round), redo \(i)")
            }
        }
    }

    /// Undo of a theme takes it away on the other Macs too.
    @Test func undoingAThemeGoesBackToTheStandardOneWhenSynced() throws {
        let s = setup()
        var after = s.lib
        after.update(s.profile) { $0.theme = SidebarTheme(color: .custom(0x1565C0)) }
        var h = SidebarHistory()
        h.record(from: s.lib, to: after)
        let undone = try SidebarHistory.apply(h.undo[0], forward: false, to: after)
        #expect(undone.profiles[0].look == .standard && undone.profiles[0].theme != nil)
        #expect(try SidebarHistory.apply(h.undo[0], forward: true, to: undone) == after)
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

    /// Closed tabs stay the next thing to undo until they are open again.
    @Test func closedTabsAreAStepTheCallerReopens() throws {
        let dir = try folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = SidebarStore(file: dir.appendingPathComponent("sidebar.json"))
        let s = setup()
        try store.update(recording: nil) { $0 = s.lib }
        try store.update(recording: "before") { $0.update(s.profile) { _ = $0.take([s.c.id]) } }
        let closed = SidebarHistory.ClosedTabs(browser: "ext", windowId: 4, tabs: [.init(url: "https://x.example", title: "X", index: 2)])
        try store.record(closed: closed, label: "Close \u{201C}X\u{201D}")
        // The browser isn't open: the caller can't, twice.
        for _ in 0..<2 {
            guard case .tabs = try store.turn(forward: false) else { Issue.record("no undo"); return }
            #expect(store.history().undo.last?.label == "Close \u{201C}X\u{201D}" && store.history().redo.isEmpty)
        }
        #expect(try store.load().profiles[0].savedLink(s.c.id) == nil, "nothing before it is undone")
        guard case .tabs(let step) = try store.turn(forward: false) else { Issue.record("no undo"); return }
        try store.turned(step.id, forward: false)
        try store.reopened([77], in: step.id)
        #expect(store.history().undo.last?.label == "before")
        guard case .tabs(let redo) = try store.turn(forward: true) else { Issue.record("no redo"); return }
        #expect(redo.tabs?.reopened == [77])
        try store.turned(step.id, forward: true)
        guard case .none = try store.turn(forward: true) else { Issue.record("nothing left"); return }
        #expect(store.history().undo.last?.id == step.id)
    }

    /// A step that can't be undone is passed over; the ones before it still can be.
    @Test func aConflictKeepsTheRestOfTheHistory() throws {
        let dir = try folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = SidebarStore(file: dir.appendingPathComponent("sidebar.json"))
        let s = setup()
        try store.update(recording: nil) { $0 = s.lib }
        try store.update(recording: "one") { $0.update(s.profile) { _ = $0.take([s.c.id]) } }
        try store.update(recording: "two") { $0.update(s.profile) { $0.rename(s.docs, to: "Papers") } }
        // A sync, or a save whose step was never written.
        try store.update { $0.update(s.profile) { $0.rename(s.docs, to: "From the laptop") } }
        let error = #expect(throws: SidebarHistory.Conflict.self) { try store.turn(forward: false) }
        #expect(error?.errorDescription?.hasPrefix("Can't undo two:") == true)
        #expect(store.history().undo.count == 2, "only the step that can't be undone goes")
        #expect(store.history().undo.last?.label == "one")
        guard case .library(let step, let lib, _) = try store.turn(forward: false) else { Issue.record("no undo"); return }
        #expect(step.label == "one")
        #expect(lib.profiles[0].savedLink(s.c.id) != nil && lib.profiles[0].folder(s.docs)?.name == "From the laptop")
    }

    /// The history holds what each step changed, not every row twice, and is
    /// bounded whatever the steps hold.
    @Test func theHistoryStaysSmall() throws {
        let dir = try folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = SidebarStore(file: dir.appendingPathComponent("sidebar.json"))
        let links = (0..<2000).map { SavedLink(title: "Link \($0)", url: "https://example.com/\($0)", icon: "data:image/png;base64," + String(repeating: "A", count: 500)) }
        let p = SidebarProfile(name: "Big", items: links.map { .link($0) })
        try store.update { $0 = SidebarLibrary(profiles: [p]) }
        for i in 0..<(SidebarHistory.limit + 2) { try store.update(recording: nil) { $0.update(p.id) { $0.place(links[i].id, at: .items(parent: nil, index: 1000)) } } }
        func size() throws -> Int { try Data(contentsOf: store.historyFile).count }
        #expect(store.history().undo.count == SidebarHistory.limit)
        #expect(try size() < 100_000)
        // Steps that hold everything: the oldest go first, the last one stays.
        for _ in 0..<5 {
            try store.update(recording: "out") { $0.update(p.id) { $0.take($0.items.map(\.id)) } }
            try store.update(recording: "in") { $0.update(p.id) { $0.items = links.map { .link($0) } } }
        }
        #expect(try size() < 2 * SidebarHistory.sizeLimit)
        #expect(store.history().undo.last?.label == "in" && store.history().undo.count > 1)
        // A history from an older betterlink, with whole profiles in every step, shrinks with the next one.
        var old = SidebarHistory()
        var lib = try store.load()
        for i in 0..<10 {
            let before = lib
            lib.update(p.id) { $0.rename(links[i].id, to: "renamed") }
            old.undo.append(.init(label: "old \(i)", profiles: SidebarHistory.changes(from: before, to: lib)))
        }
        try SettingsFile.write(lib, to: store.file, what: "test")
        try SettingsFile.write(old, to: store.historyFile, what: "test", compact: true)
        #expect(try size() > 5_000_000)
        try store.update(recording: "new") { $0.update(p.id) { $0.rename(links[20].id, to: "renamed") } }
        #expect(try size() < 100_000 && store.history().undo.count == 11)
        for _ in 0..<11 { guard case .library = try store.turn(forward: false) else { Issue.record("no undo"); return } }
        #expect(try store.load().profiles[0].allLinks.allSatisfy { $0.title != "renamed" })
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
