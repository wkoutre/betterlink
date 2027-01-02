import Foundation

// The file side of sync (docs/sync.md, Files): one file per Mac in the sync
// folder, written only by that Mac, read by all. A SyncSession does one round
// of push or pull against plain folders, so tests can run two Macs over
// temporary folders. The app adds the folder watch and the timing.

/// One Mac's file: its whole merged state, plus who wrote it.
public struct SyncDeviceFile: Codable, Equatable, Sendable {
    public static let format = 1
    public var format: Int
    public var device: String
    public var name: String
    public var written: Date
    public var state: SyncState
    /// The browser profile this Mac put in place for each synced target
    /// (SyncModel.project). This Mac's own; other Macs ignore it.
    public var applied: [String: ProfileRef]?
    /// What this Mac's betterlink knows that older ones don't
    /// (`mergeFeature`). Missing: a betterlink from before any.
    public var features: [String]?
    /// What this Mac's settings files held of the synced state when it was
    /// written (`SyncSession.joined`). This Mac's own; other Macs ignore it.
    /// Missing: a betterlink from before it.
    public var joined: SyncSelection?
    /// The Mac that writes this file (`SyncDevice.host`), so a second Mac
    /// with the same device id can tell. Missing: unknown.
    public var host: String?
    /// The feature a Merge needs on every Mac.
    public static let mergeFeature = "merge"

    public init(device: String, name: String, written: Date, state: SyncState, applied: [String: ProfileRef]? = nil,
                joined: SyncSelection? = nil, host: String? = nil) {
        self.format = Self.format; self.device = device; self.name = name; self.written = written; self.state = state
        self.applied = applied; self.joined = joined; self.host = host
        self.features = [Self.mergeFeature]
    }
}

/// `<sync folder>/betterlink-sync/v1/devices/<device>.json`.
public struct SyncFolder: Sendable {
    public let root: URL
    public init(_ root: URL) { self.root = root }

    public var devices: URL { root.appendingPathComponent("betterlink-sync/v1/devices", isDirectory: true) }
    public func file(for device: String) -> URL { devices.appendingPathComponent("\(device).json") }

    /// The sync folder isn't there: deleted, renamed, or its cloud app or
    /// disk is gone for now.
    public struct Missing: LocalizedError, Equatable {
        public let root: URL
        public var errorDescription: String? { "The sync folder isn't there (\(root.path))." }
    }

    /// Throws `Missing` when the folder isn't there.
    public func check() throws {
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: root.path, isDirectory: &isFolder), isFolder.boolValue else { throw Missing(root: root) }
    }

    /// Makes `devices` inside the sync folder, never the sync folder itself:
    /// one made here in place of the cloud app's would sync with nobody.
    public func makeDevices() throws {
        let fm = FileManager.default
        var at = root
        for part in ["betterlink-sync", "v1", "devices"] {
            at.appendPathComponent(part, isDirectory: true)
            if fm.fileExists(atPath: at.path) { continue }
            do { try fm.createDirectory(at: at, withIntermediateDirectories: false) }
            catch { try check(); if !fm.fileExists(atPath: at.path) { throw error } }
        }
    }

    /// Writes this Mac's file whole: a temporary file, then a rename, so a
    /// reader never sees half of it.
    public func write(_ f: SyncDeviceFile) throws {
        try makeDevices()
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys]
        e.dateEncodingStrategy = .iso8601
        try e.encode(f).write(to: file(for: f.device), options: .atomic)
        // The rename keeps the old file's mode; a file others can change is
        // refused by every Mac (readAll), so this Mac's own file is reset.
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file(for: f.device).path)
    }

    /// One Mac's file, if it can be read now.
    func read(_ device: String) -> SyncDeviceFile? {
        let url = file(for: device)
        guard FileSafety.problem(with: url, uid: getuid()) == nil, let data = FileManager.default.contents(atPath: url.path) else { return nil }
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return try? d.decode(SyncDeviceFile.self, from: data)
    }

    /// Every Mac's file that can be read now. A half-downloaded or broken file
    /// is skipped until it changes; a file from a newer betterlink is skipped
    /// and named in `newer`. A file that another user owns or can change, or
    /// that sits in such a folder, is refused and named in `unsafe`: device
    /// files carry Link Rules and config.ts, which is code (FileSafety, the
    /// check config.ts itself gets).
    public func readAll(except device: String? = nil, uid: uid_t = getuid()) -> (files: [SyncDeviceFile], skipped: [String], newer: [String], unsafe: [String]) {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        var files: [SyncDeviceFile] = [], skipped: [String] = [], newer: [String] = [], unsafe: [String] = []
        let names = (try? FileManager.default.contentsOfDirectory(atPath: devices.path)) ?? []
        let own = device.map { file(for: $0).lastPathComponent }
        for n in names.sorted() where n.hasSuffix(".json") {
            // This Mac's own file is checked (other Macs refuse it the same way) but not read.
            if let problem = FileSafety.problem(with: devices.appendingPathComponent(n), uid: uid) { unsafe.append("\(n): \(problem)"); continue }
            if n == own { continue }
            guard let data = FileManager.default.contents(atPath: devices.appendingPathComponent(n).path) else { skipped.append(n); continue }
            if let head = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let format = head["format"] as? Int, format > SyncDeviceFile.format {
                newer.append(n); continue
            }
            guard let f = try? d.decode(SyncDeviceFile.self, from: data) else { skipped.append(n); continue }
            files.append(f)
        }
        return (files, skipped, newer, unsafe)
    }
}

extension SyncDeviceFile {
    /// The Macs among `files` a Merge waits for, by name: those on a
    /// betterlink from before merges. One nobody uses any more never
    /// updates, so a Mac quiet for `SyncPeer.retiredDays` isn't waited for.
    /// Should it come back, it drops its own copy of a merged profile; the
    /// merged one keeps everything.
    public static func mergeWaitsFor(_ files: [SyncDeviceFile], now: Date = Date()) -> [String] {
        files.filter { !($0.features ?? []).contains(mergeFeature)
            && SyncPeer(device: $0.device, name: $0.name, synced: $0.written).days(now: now) < SyncPeer.retiredDays }.map(\.name).sorted()
    }
}

/// One Mac's side of sync, against its settings folder and the sync folder.
public final class SyncSession {
    public let settings: SettingsFolder
    public let folder: SyncFolder
    public let device: String
    public let name: String
    /// Which Mac this is (`SyncDevice.host`), noted in its file.
    public var host: String?
    /// This Mac synced under an id another Mac had too, and joins under a new
    /// one (`SyncDevice.current`). What its settings held then never reached
    /// the others, so what the shared ones replace is noted, for a Restore.
    public var renamed = false
    public var selection: SyncSelection
    public var identity: (ProfileRef) -> ProfileIdentity
    public var resolve: (String, String, ProfileIdentity) -> String?
    /// Saves a selection an Add or a Merge changed (the app's settings),
    /// before the sidebar it describes is written.
    public var saveSelection: ((SyncSelection) throws -> Void)?
    /// The other Macs whose betterlink doesn't know merges yet; a Merge
    /// waits for them.
    public private(set) var mergeWaitsFor: [String] = []
    public private(set) var state = SyncState()
    /// The other Macs whose files the last pull read, by name.
    public private(set) var otherDevices: [String] = []
    /// The other Macs the last pull read, with when each last synced.
    public private(set) var peers: [SyncPeer] = []
    private var clock: HLCClock
    /// What this Mac's file holds now, so it is rewritten whenever the state
    /// moves on, merged changes from other Macs included.
    private var written: SyncState?
    private var writtenApplied: [String: ProfileRef]?
    /// When this Mac's file was last written. It is rewritten at least
    /// daily even when nothing changed, so other Macs can tell this one is
    /// still syncing (SyncPeer's warning).
    private var writtenAt: Date?
    /// This Mac's file was written by an older betterlink.
    private var stale = false
    /// How often an unchanged file is rewritten anyway.
    public static let heartbeat: TimeInterval = 86_400
    /// What materialize last put in place for each synced target.
    private var applied: [String: ProfileRef] = [:]
    /// The part of the selection this Mac's settings files hold as the state
    /// has it. The state takes in everything other Macs share, selected or
    /// not, so for what is switched on after being off the files are behind
    /// it: there, what they say differently is old, not an edit, and what
    /// they lack was never deleted here. A push treats that part as joining
    /// (`rejoin`); it counts as joined once a pull has written the files.
    private var joined: SyncSelection
    private var writtenJoined: SyncSelection?
    private var writtenHost: String?
    /// What the last push had here of the parts switched on, before the
    /// shared settings won: what the pull then replaces is noted.
    private var rejoined = SyncState()
    /// A push held back instead of deleting synced items (SyncGuard); nil
    /// while syncing. It is also in sync-local.json, for the CLI.
    public private(set) var held: SyncHold?
    /// The last push stamped this Mac's settings older than everything shared
    /// (joining, or a settings folder new here): what the merge then replaces
    /// is expected, not news for the history.
    private var joinedLastPush = false
    /// This Mac's own notes: the hold, the answer to it, and what sync changed here.
    public var localNotes: SyncLocalStore { SyncLocalStore(folder: settings) }

    /// Thrown by a push or pull that is held.
    public struct Held: LocalizedError {
        public let hold: SyncHold
        public var errorDescription: String? { hold.reason }
    }

    /// What the last pull changed that wasn't this Mac's own choice, for the Log.
    public struct Report: Equatable, Sendable {
        public var changedSettings = false
        public var configReplaced: URL?
        public var notes = SyncModel.Notes()
        public var skipped: [String] = []
        public var newer: [String] = []
        public var unsafe: [String] = []
        /// What sync deleted or replaced here, now in the history.
        public var recorded: [SyncHistoryEntry] = []
        /// History entries put back.
        public var restored: [SyncHistoryEntry] = []
        /// A "keep" answer to a hold was carried out.
        public var keepDone = false
        /// The Adds and Merges this pull carried out (sync-local.json's `adding`, `merging`).
        public var added: [UUID] = []
        public var merged: [[UUID]] = []
        /// The selection changed (an Add, a Merge, or another Mac's merge
        /// this Mac followed): the app saves the new one.
        public var selectionChanged = false
    }

    public init(settings: SettingsFolder, folder: SyncFolder, device: String, name: String, selection: SyncSelection,
                identity: @escaping (ProfileRef) -> ProfileIdentity = { ProfileIdentity(name: $0.directory, account: nil) },
                resolve: @escaping (String, String, ProfileIdentity) -> String? = { _, d, _ in d }) {
        self.settings = settings; self.folder = folder; self.device = device; self.name = name
        self.selection = selection; self.identity = identity; self.resolve = resolve
        clock = HLCClock(device: device)
        joined = selection
        // This Mac's own file carries its state across launches.
        if let mine = folder.readAll().files.first(where: { $0.device == device }) {
            state = mine.state
            written = mine.state
            writtenAt = mine.written
            applied = mine.applied ?? [:]
            writtenApplied = mine.applied
            joined = mine.joined ?? selection
            writtenJoined = mine.joined
            writtenHost = mine.host
            host = mine.host
            // Written by a betterlink that knew less: rewritten, so other Macs see what this one knows.
            stale = !(mine.features ?? []).contains(SyncDeviceFile.mergeFeature)
            if let m = state.maxStamp { clock.observe(m) }
        }
    }

    private var rules: RuleStore { RuleStore(folder: settings) }
    private var sidebar: SidebarStore { SidebarStore(folder: settings) }

    /// This Mac's settings files as one sync sees them, and when each was
    /// saved. Reading throws when one of them is there but unreadable, which
    /// stops the sync: reading it as empty would delete everything in it
    /// on every Mac.
    private struct Snapshot {
        var rules: RuleStore.Contents
        var library: SidebarLibrary
        var config: String?
        var rulesSaved: Date?, librarySaved: Date?, configSaved: Date?
    }

    /// A settings file changed while a sync ran.
    private struct ChangedMeanwhile: LocalizedError {
        var errorDescription: String? { "Settings kept changing during the sync. It runs again after the next change." }
    }

    private func snapshot() throws -> Snapshot {
        func saved(_ url: URL) -> Date? {
            // From the path, not the URL, which caches what it read before.
            (try? FileManager.default.attributesOfItem(atPath: url.resolvingSymlinksInPath().path))?[.modificationDate] as? Date
        }
        func dates() -> [Date?] { [saved(settings.rulesFile), saved(sidebar.file), saved(settings.configFile)] }
        // The dates must belong to the contents: read again when a file was
        // saved in between.
        var before = dates()
        for _ in 0..<5 {
            let snap = Snapshot(rules: try rules.load(), library: try sidebar.load(), config: try ConfigSwap.read(settings.configFile),
                                rulesSaved: before[0], librarySaved: before[1], configSaved: before[2])
            let after = dates()
            if after == before { return snap }
            before = after
        }
        throw ChangedMeanwhile()
    }

    private static func isRules(_ id: String) -> Bool {
        id == SyncModel.globalID || id.hasPrefix("rule:") || id.hasPrefix("mod:") || id.hasPrefix(SyncModel.appPrefix)
    }
    private static func isLibrary(_ id: String) -> Bool { id.hasPrefix("sp:") || id.hasPrefix("node:") }
    private static func isConfig(_ id: String) -> Bool { id == SyncModel.configID }

    /// Records local changes and writes this Mac's file whenever its state
    /// differs from what the file holds: this Mac's own edits, and what it
    /// merged from other Macs, so its file always carries everything it has
    /// seen. Returns whether it wrote.
    @discardableResult
    public func push(now: Date = Date()) throws -> Bool {
        try folder.check()
        return try push(try snapshot(), now: now)
    }

    private func push(_ snap: Snapshot, now: Date) throws -> Bool {
        var local = SyncModel.project(rules: snap.rules, library: snap.library, selection: selection,
                                      identity: identity, state: state, applied: applied)
        if selection.global { local[SyncModel.configID] = ["text": .of(snap.config)] }
        let notes = localNotes.load()
        // A profile an Add or Merge still waits on (its notes are cleared
        // only once a push has carried it out) is never read as deleted
        // while it isn't in sidebar.json: a crash between saving the
        // selection and writing the sidebar must not delete it everywhere.
        let waiting = Set((notes.adding ?? []) + (notes.merging ?? []).flatMap { $0 })
            .subtracting(snap.library.profiles.map(\.id))
        let selected = SyncModel.scope(selection, state: state)
        let was = state
        let scope: (String) -> Bool = { id in
            guard selected(id) else { return false }
            if waiting.isEmpty { return true }
            let owner = id.hasPrefix("sp:") ? SyncModel.uuid(id)
                : id.hasPrefix("node:") ? was.value(id, "profile")?.string.flatMap(UUID.init(uuidString:)) : nil
            return owner.map { !waiting.contains($0) && !waiting.contains(SyncModel.mergeTarget($0, in: was)) } ?? true
        }
        // Kept after a hold: not deleted, and the pull that follows brings them back.
        let keep = Set(notes.decision?.keep ?? [])
        let approved = Set(notes.decision?.delete ?? [])
        // Joining means this Mac has never written a file here. One that is
        // there but couldn't be read (half-downloaded, refused) doesn't count:
        // treating that Mac as new would undo its edits since its last sync.
        let joining = written == nil && !FileManager.default.fileExists(atPath: folder.file(for: device).path)
            && folder.readAll().files.contains(where: { $0.device != device })
        // A settings folder is new to sync here when its notes name another
        // device, or when it has no notes and no settings either (an empty
        // folder, as on 2026-11-25). One with settings but no notes yet is a
        // Mac that synced before the notes existed: it just gets its marker.
        let fm = FileManager.default
        let fresh = notes.device != device && (notes.device != nil
            || !(fm.fileExists(atPath: settings.rulesFile.path) || fm.fileExists(atPath: sidebar.file.path)))

        // Nobody else's file to be seen, and none of its own: the first Mac in
        // this folder, or one whose cloud app hasn't brought the others' yet.
        // They look the same, so what it has isn't stamped as edits made now,
        // which would override the others' once they arrive.
        let first = !joining && !fresh && written == nil && !FileManager.default.fileExists(atPath: folder.file(for: device).path)

        // What this Mac's settings say, stamped as edits: what the guard judges.
        var next = state, nextClock = clock
        // Switched off since: what other Macs change from here on isn't in the files.
        joined = joined.intersection(selection)
        rejoined = SyncState()
        if !joining, !fresh, joined != selection { rejoin(&local, snap, &next) }
        let inStep = SyncModel.scope(joined, state: state)
        SyncModel.placeUnplaced(local, in: &next, device: device)
        if first {
            var early = HLCClock(device: device)
            next.record(local, scope: { _ in false }, clock: &early, now: Self.firstStamp(now))
        } else if !joining {
            // Stamp an edit with when its file was saved, not when it was
            // noticed, so of two saves moments apart on two Macs the later
            // one wins. Each file stamps only its own settings.
            let groups: [(Date?, (String) -> Bool)] = [
                (snap.rulesSaved, Self.isRules), (snap.configSaved, Self.isConfig), (snap.librarySaved, Self.isLibrary),
            ]
            for (saved, mine) in groups {
                next.record(local.filter { mine($0.key) }, scope: { mine($0) && scope($0) && !keep.contains($0) && inStep($0) }, clock: &nextClock,
                            now: Self.ms(saved.map { min($0, now) } ?? now))
            }
        }
        // The guard (SyncGuard): deleting many synced items at once, or any
        // from a settings folder new to sync here, waits for a person to
        // choose. Nothing is written meanwhile, and the pull doesn't run.
        let deleting = next.entities.keys.filter { state.isLive($0) && !next.isLive($0) }.sorted()
        let live = state.entities.keys.filter { scope($0) && state.isLive($0) && $0 != SyncModel.globalID && $0 != SyncModel.configID }.count
        if !Set(deleting).isSubset(of: approved),
           SyncGuard.trips(deleting: SyncSafety.roots(deleting, in: state).count, live: live, fresh: fresh)
            || SyncSafety.wipesAKind(before: state, after: next, scope: scope) {
            var hold = SyncHold(ids: deleting, names: deleting.map { SyncSafety.describe($0, in: state) }.sorted { $0.localizedStandardCompare($1) == .orderedAscending }, fresh: fresh, since: now)
            if let was = notes.held, was.ids == hold.ids, was.fresh == hold.fresh { hold = was }
            else { let h = hold; try localNotes.update { $0.held = h } }
            held = hold
            // Held, it still tells the other Macs it is there: the file it
            // last wrote, unchanged but for when, once a day. Never new state.
            if let w = written, state == w, applied == (writtenApplied ?? [:]),
               let at = writtenAt, now.timeIntervalSince(at) >= Self.heartbeat {
                try folder.write(SyncDeviceFile(device: device, name: name, written: now, state: w, applied: writtenApplied,
                                                joined: writtenJoined, host: writtenHost))
                writtenAt = now
            }
            throw Held(hold: hold)
        }
        if joining || fresh {
            // This Mac joins Macs already syncing, or its settings folder is
            // new here: what it has is stamped older than anything shared, so
            // shared settings win every field (config.ts, the fallback, Show
            // log included) and only what is this Mac's alone is added. (The
            // first Mac in a folder stamps newer than that (`firstStamp`), so
            // the next one to join can't win.) Deletes it was told to make are the one exception.
            var zero = HLCClock(device: device), mine = SyncState()
            SyncModel.placeUnplaced(local, in: &mine, device: device)
            mine.record(local, scope: { _ in false }, clock: &zero, now: 0)
            next = state.merged(with: mine)
            nextClock = clock
            if joining, renamed { rejoined = mine }
            for id in deleting where next.isLive(id) {
                next.entities[id, default: [:]]["deleted"] = Stamped(.bool(true), nextClock.tick(now: Self.ms(now)))
            }
        }
        joinedLastPush = joining || fresh
        state = next; clock = nextClock; held = nil
        // This folder has synced as this Mac now; a hold is over, and a
        // "delete" answer is used up.
        if notes.device != device || notes.held != nil || !(notes.decision?.delete.isEmpty ?? true) {
            try localNotes.update {
                $0.device = device; $0.held = nil
                $0.decision?.delete = []
                if $0.decision?.isEmpty == true { $0.decision = nil }
            }
        }
        guard state != written || applied != (writtenApplied ?? [:]) || stale || joined != writtenJoined || host != writtenHost
                || writtenAt.map({ now.timeIntervalSince($0) >= Self.heartbeat }) ?? false
                || !FileManager.default.fileExists(atPath: folder.file(for: device).path) else { return false }
        try folder.write(SyncDeviceFile(device: device, name: name, written: now, state: state, applied: applied, joined: joined, host: host))
        written = state
        writtenAt = now
        stale = false
        writtenApplied = applied
        writtenJoined = joined; writtenHost = host
        return true
    }

    /// The stamp for what the first Mac in a folder has: newer than what a
    /// Mac that joins brings (0), and older than any edit (milliseconds since
    /// 1970, a thousand times this). Of two Macs that both took themselves
    /// for the first, the one that synced first has the newer one.
    static func firstStamp(_ now: Date) -> Int64 { max(1, 4_000_000_000 - ms(now) / 1000) }

    /// Takes the settings switched on since the last sync out of `local`,
    /// which is recorded as edits: what other Macs share wins there, as on a
    /// Mac's first sync, and what only this Mac has of an item goes in older
    /// than anything shared. What stays in `local`, as this Mac's own:
    /// - an item no Mac has shared yet;
    /// - one this Mac itself deleted from the shared ones (a link moved into
    ///   a part that didn't sync);
    /// - all of a Sidebar Profile deleted meanwhile: this Mac kept its copy,
    ///   and switching it on shares it again.
    private func rejoin(_ local: inout [String: [String: SyncValue]], _ snap: Snapshot, _ next: inout SyncState) {
        let inStep = SyncModel.scope(joined, state: state)
        let had = SyncModel.project(rules: snap.rules, library: snap.library, selection: joined, identity: identity, state: state, applied: applied)
        // The other Macs' files as they are now: this Mac may not have read them since they changed.
        let shared = folder.readAll(except: device).files.filter { $0.device != device }.reduce(state) { $0.merged(with: $1.state) }
        func behind(_ id: String) -> Bool {
            if id == SyncModel.configID { return !joined.global }
            if id.hasPrefix("sp:"), let u = SyncModel.uuid(id) {
                return joined.profiles[u] == nil || (selection.profiles[u]?.appearance == true && joined.profiles[u]?.appearance == false)
            }
            return had[id] == nil && !(inStep(id) && state.isLive(id))
        }
        func gone(_ profile: String) -> Bool {
            shared.entities[profile] != nil && !shared.isLive(profile) && shared.value(profile, SyncModel.mergedIntoField) == nil
        }
        var old: [String: [String: SyncValue]] = [:]
        for (id, fields) in local where behind(id) {
            guard let there = shared.entities[id] else { continue }
            if !shared.isLive(id), there["deleted"]?.stamp.device == device { continue }
            if gone(id.hasPrefix("sp:") ? id : "sp:\(fields["profile"]?.string ?? "")") { continue }
            old[id] = fields
            // A profile that synced without its name is still here, and still synced.
            local[id] = inStep(id) ? [:] : nil
        }
        var zero = HLCClock(device: device)
        SyncModel.placeUnplaced(old, in: &rejoined, device: device)
        rejoined.record(old, scope: { _ in false }, clock: &zero, now: 0)
        next = next.merged(with: rejoined)
    }

    /// Reads every Mac's file, merges, and brings this Mac's settings in line:
    /// rules.json, sidebar.json and config.ts. A config.ts replaced by a newer
    /// one from another Mac is kept beside it as a .bak. Then pushes.
    ///
    /// The CLI, an editor and the app can write those files at any moment. A
    /// file is written only if it is still what this sync read (checked under
    /// its store's lock); if not, the sync starts over with the new contents.
    @discardableResult
    public func pull(now: Date = Date()) throws -> Report {
        try folder.check()
        var report = Report()
        // What this pull takes away here, by entity: a sync that starts over
        // may already have applied some of it, so the first finding counts.
        var found: [String: SyncHistoryEntry] = [:]
        let batch = UUID()
        do {
            for attempt in 1... {
                do { try pullOnce(now: now, batch: batch, &found, &report); break }
                catch is ConfigSwap.Changed { if attempt == 10 { throw ChangedMeanwhile() } }
                catch let e as ChangedMeanwhile { if attempt == 10 { throw e } }
            }
        } catch {
            // What an attempt already applied here stays in the history.
            try? saveNotes(found, report, now: now, done: false)
            throw error
        }
        // Before the last push, which can still be held: what this pull did is noted.
        try saveNotes(found, report, now: now, done: true)
        report.recorded = found.values.sorted { $0.entity < $1.entity }
        try push(now: now)
        // The Adds and Merges carried out are in this Mac's file now; one
        // asked for since this sync read the notes waits for the next.
        if !report.added.isEmpty || !report.merged.isEmpty {
            try localNotes.update { notes in
                notes.adding = notes.adding.map { a in a.filter { !report.added.contains($0) } }.flatMap { $0.isEmpty ? nil : $0 }
                notes.merging = notes.merging.map { m in m.filter { !report.merged.contains($0) } }.flatMap { $0.isEmpty ? nil : $0 }
            }
        }
        return report
    }

    /// Saves what a pull applied in this Mac's notes: the history entries,
    /// and, when it finished (`done`), the restores, the Keep it carried out
    /// and the rules whose profile this Mac lacks (for the Link Rules page
    /// and `rules list`).
    private func saveNotes(_ found: [String: SyncHistoryEntry], _ report: Report, now: Date, done: Bool) throws {
        let recorded = found.values.sorted { $0.entity < $1.entity }
        let restored = done ? Set(report.restored.map(\.id)) : []
        let keepDone = done && report.keepDone
        let unresolved = report.notes.unresolvedRules.sorted { $0.uuidString < $1.uuidString }
        let missing = Dictionary(uniqueKeysWithValues: report.notes.missingProfiles.map { ($0.key.uuidString, $0.value) })
        let names = report.notes.profileNames
        let before = localNotes.load()
        guard !recorded.isEmpty || !restored.isEmpty || keepDone
                || (done && (!before.restore.isEmpty || (before.unresolvedRules ?? []) != unresolved
                             || (before.missingProfiles ?? [:]) != missing || (before.profileNames ?? [:]) != names)) else { return }
        try localNotes.update { notes in
            if done {
                notes.unresolvedRules = unresolved.isEmpty ? nil : unresolved
                notes.missingProfiles = missing.isEmpty ? nil : missing
                notes.profileNames = names.isEmpty ? nil : names
                // Asked for and done, or no longer in the history: either way, settled.
                let known = Set(notes.history.map(\.id))
                notes.restore.removeAll { restored.contains($0) || !known.contains($0) }
            }
            notes.history.removeAll { restored.contains($0.id) }
            notes.record(recorded, now: now)
            if keepDone {
                notes.decision?.keep = []
                if notes.decision?.isEmpty == true { notes.decision = nil }
            }
        }
    }

    private func pullOnce(now: Date, batch: UUID, _ found: inout [String: SyncHistoryEntry], _ report: inout Report) throws {
        // Local edits first, so they are stamped before anything newer lands.
        let snap = try snapshot()
        _ = try push(snap, now: now)
        let notes = localNotes.load()
        // This Mac's own file says nothing it doesn't know, and can be megabytes.
        let read = folder.readAll(except: device)
        report.skipped = read.skipped; report.newer = read.newer; report.unsafe = read.unsafe
        var merged = state
        for f in read.files where f.device != device { merged = merged.merged(with: f.state) }
        otherDevices = read.files.filter { $0.device != device }.map(\.name)
        peers = folder.peers(read.files.filter { $0.device != device })
        if let m = merged.maxStamp { clock.observe(m) }

        // What the merge deletes or replaces here goes in the history, with
        // the value it had, so Sync settings can put it back.
        // Not on a Mac's first sync: its own values losing then is expected.
        // An entry counts once its group of settings is written (adopt below).
        let names = Dictionary(read.files.map { ($0.device, $0.name) } + [(device, name)], uniquingKeysWith: { a, _ in a })
        var pending: [String: SyncHistoryEntry] = [:]
        if !joinedLastPush {
            for e in SyncSafety.changes(from: state, to: merged, scope: SyncModel.scope(selection, state: state), names: names,
                                        now: now, batch: batch) where found[e.entity] == nil {
                pending[e.entity] = e
            }
        }
        // And what this Mac had of the settings just switched on, or while
        // another Mac synced under its id.
        for e in SyncSafety.changes(from: rejoined, to: merged, scope: { _ in true }, names: names, now: now, batch: batch)
        where found[e.entity] == nil {
            pending[e.entity] = e
        }
        // A Restore is a new edit on this Mac: the old values, stamped now,
        // so they win on every Mac.
        var resumed: [UUID: SyncSelection.Parts] = [:]
        report.restored = SyncSafety.restoring(notes.restore, from: notes.history)
        for e in report.restored {
            for (k, v) in e.previous.sorted(by: { $0.key < $1.key }) {
                merged.entities[e.entity, default: [:]][k] = Stamped(v, clock.tick(now: Self.ms(now)))
            }
            if e.kind == .deleted { merged.entities[e.entity, default: [:]]["deleted"] = Stamped(.bool(false), clock.tick(now: Self.ms(now))) }
            pending[e.entity] = nil; found[e.entity] = nil
            // This Mac kept the rest of the profile to itself: it syncs the same parts again.
            if let parts = e.parts, let u = SyncModel.uuid(e.entity), selection.profiles[u] == nil { resumed[u] = parts }
        }
        report.keepDone = !(notes.decision?.keep.isEmpty ?? true)

        // Add and Merge, asked for in Sync settings or by the CLI. The
        // selection they change is this round's own until the sidebar is
        // written: a sync that starts over, or a sidebar.json that can't be
        // written, must not leave this Mac syncing a profile it doesn't have
        // (its next push would delete that profile on every Mac).
        var sel = selection
        sel.profiles.merge(resumed) { a, _ in a }
        var requested: Set<UUID> = []
        report.added = notes.adding ?? []
        report.merged = notes.merging ?? []
        for id in report.added {
            // One merged into another meanwhile: its survivor is what is added.
            let t = SyncModel.mergeTarget(id, in: merged)
            if merged.isLive(SyncModel.profileID(t)), sel.profiles[t] == nil { sel.profiles[t] = .init() }
        }
        // A Mac on a betterlink from before merges would delete a merged
        // profile outright (and offer its survivor with the old Add): merges
        // wait until every Mac still in use says it knows them.
        mergeWaitsFor = SyncDeviceFile.mergeWaitsFor(read.files, now: now)
        if !mergeWaitsFor.isEmpty { report.merged = [] }
        for group in report.merged {
            if SyncModel.requestMerge(group, state: &merged, library: snap.library, selection: &sel, clock: &clock, now: Self.ms(now)) != nil {
                requested.formUnion(group)
            }
        }
        let followed = SyncModel.followMerges(merged, library: snap.library, selection: sel, requested: requested)
        sel = followed.selection
        let kept = SyncModel.keepUnsynced(merged, library: followed.library, selection: sel)
        sel = kept.selection
        for (id, parts) in kept.parts { pending[SyncModel.profileID(id)]?.parts = parts }
        if sel != selection || followed.library != snap.library {
            // What now syncs that sync has never seen (a profile this Mac
            // kept to itself until the merge, and what a fold brought in) is
            // stamped now, or rebuilding the profile from the state below
            // would leave it out.
            // That is what this Mac syncs now and didn't before, as this Mac
            // has it: the state may hold an older copy of it, from before
            // it was kept to this Mac. Nothing is marked deleted here.
            let local = SyncModel.project(rules: snap.rules, library: followed.library, selection: sel,
                                          identity: identity, state: merged, applied: applied)
            let before = SyncModel.scope(selection, state: state), after = SyncModel.scope(sel, state: merged)
            for (id, fields) in local.sorted(by: { $0.key < $1.key })
            where (id.hasPrefix("node:") || id.hasPrefix("sp:")) && (merged.entities[id] == nil || (after(id) && !before(id))) {
                for (k, v) in fields.sorted(by: { $0.key < $1.key }) where merged.entities[id]?[k]?.value != v {
                    merged.entities[id, default: [:]][k] = Stamped(v, clock.tick(now: Self.ms(now)))
                }
                if merged.entities[id]?["deleted"]?.value != .bool(false) {
                    merged.entities[id, default: [:]]["deleted"] = Stamped(.bool(false), clock.tick(now: Self.ms(now)))
                }
            }
        }

        // `state` takes the merge one file at a time, once that file holds it:
        // the next push records whatever the files say that `state` doesn't,
        // so merging ahead of a file that isn't written would stamp this Mac's
        // old values as new edits and revert the other Mac's.
        func adopt(_ mine: (String) -> Bool) {
            for (id, fields) in merged.entities where mine(id) { state.entities[id] = fields }
            for (id, e) in pending where mine(id) { found[id] = e }
        }
        let r = SyncModel.materialize(merged, rules: snap.rules, library: kept.library, selection: sel, resolve: resolve)
        // A sync that starts over may have moved things already: keep its notes.
        report.notes.unresolvedRules = r.notes.unresolvedRules
        report.notes.missingProfiles = r.notes.missingProfiles
        report.notes.profileNames = r.notes.profileNames
        report.notes.orphansMovedToTop += r.notes.orphansMovedToTop.filter { !report.notes.orphansMovedToTop.contains($0) }
        report.notes.cyclesBroken += r.notes.cyclesBroken.filter { !report.notes.cyclesBroken.contains($0) }

        try replace(snap.rules, with: r.rules, in: rules.update, &report)
        // Off, sync puts nothing in place; what it had is still what the rules say.
        if sel.global { applied = r.applied }
        adopt(Self.isRules)

        // The new selection is saved before the sidebar it describes: with
        // the request still in the notes, a profile in it that isn't in
        // sidebar.json yet is never read as deleted (push), while a merged
        // profile still selected after its sidebar entry went would be.
        if sel != selection {
            try saveSelection?(sel)
            selection = sel; report.selectionChanged = true
        }
        try replace(snap.library, with: r.library, in: sidebar.update, &report)
        adopt(Self.isLibrary)

        if selection.global, let synced = merged.value(SyncModel.configID, "text"), synced.string != snap.config {
            let stamp = ISO8601DateFormatter().string(from: now).replacingOccurrences(of: ":", with: "-")
            report.configReplaced = try ConfigSwap.replace(settings.configFile, expected: snap.config, with: synced.string,
                                                           backup: "config.ts.\(Self.safe(name)).\(stamp)")
            report.changedSettings = true
        }
        state = merged
        joined = selection
    }

    /// Writes `new` over `old` under the store's lock, unless the file is no
    /// longer `old`.
    private func replace<T: Equatable>(_ old: T, with new: T, in update: ((inout T) throws -> Void) throws -> T,
                                       _ report: inout Report) throws {
        guard new != old else { return }
        _ = try update { now in
            guard now == old else { throw ChangedMeanwhile() }
            now = new
        }
        report.changedSettings = true
    }

    /// Sidebar Profiles other Macs share that aren't on this Mac, to offer
    /// with Add, and with Merge when one here has the same name.
    public func offers() -> [SyncOffer] {
        SyncModel.offers(state: state, selected: Set(selection.profiles.keys), library: (try? sidebar.load()) ?? SidebarLibrary())
    }

    static func ms(_ d: Date) -> Int64 { Int64(d.timeIntervalSince1970 * 1000) }
    static func safe(_ s: String) -> String { String(s.map { $0.isLetter || $0.isNumber ? $0 : "-" }) }
}
