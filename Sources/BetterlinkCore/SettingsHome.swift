import Foundation

/// Each Mac keeps its settings in one place, the standard folder, and the
/// Sync folder is the only folder a person chooses (Nick, 2026-12-17: two
/// folder settings were confusing, and one shared settings folder let two
/// Macs overwrite each other's rules.json and sidebar.json with no merge).
///
/// A settings folder chosen before then (the old Sync › Settings folder,
/// `betterlink folder set`) is brought back here once, at launch: its
/// settings replace the standard folder's, whatever they replace is kept in a
/// dated folder beside them, and the chosen folder is left as it is.
public enum SettingsHome {
    /// Files that carry settings, in the order they are brought back.
    /// betterlink.d.ts and tsconfig.json are left out: the app writes them
    /// again for the folder it uses.
    public static let carried = ["rules.json", "sidebar.json", "config.ts", "sidebar-history.json"]
    static let notes = "sync-local.json"

    public struct Moved: Equatable, Sendable {
        /// The folder the settings came from; it is left as it was.
        public let from: URL
        /// The files brought back, by name.
        public let files: [String]
        /// Where the standard folder's earlier files went, when any differed.
        public let earlier: URL?
        /// Sync's notes in the chosen folder were another Mac's, so they
        /// stayed behind and the next sync treats the folder as new here.
        public let notesLeftBehind: Bool
    }

    public enum Outcome: Equatable, Sendable {
        /// No folder was chosen (or BETTERLINK_HOME picks one): nothing to do.
        case nothingChosen
        /// The chosen folder isn't there or holds no settings (its cloud
        /// drive isn't up yet). The choice is kept and the next launch tries
        /// again; meanwhile everything uses the standard folder, never the
        /// chosen one (`SettingsFolder.resolve`), and Sync waits (`waiting`).
        case waiting(String)
        /// FileSafety refuses something in the chosen folder. It stays in
        /// use, as before, and the next launch tries again; nothing changed.
        case notYet(String)
        case moved(Moved)
    }

    /// Brings a chosen settings folder's files back to `standard` and forgets
    /// the choice. `device` is this Mac's sync device id: Sync's notes come
    /// along only when they are this Mac's own (or name no device).
    public static func bringBack(defaults: UserDefaults,
                                 environment: [String: String] = ProcessInfo.processInfo.environment,
                                 standard: SettingsFolder = SettingsFolder(directory: SettingsFolder.defaultDirectory),
                                 device: String?, now: Date = Date()) -> Outcome {
        if let home = environment["BETTERLINK_HOME"], !home.isEmpty { return .nothingChosen }
        guard let path = defaults.string(forKey: SettingsFolder.defaultsKey), !path.isEmpty else { return .nothingChosen }
        let chosen = SettingsFolder(directory: URL(fileURLWithPath: (path as NSString).expandingTildeInPath, isDirectory: true))
        if chosen.directory.resolvingSymlinksInPath().standardizedFileURL.path
            == standard.directory.resolvingSymlinksInPath().standardizedFileURL.path {
            defaults.removeObject(forKey: SettingsFolder.defaultsKey)
            return .nothingChosen
        }
        do {
            let moved = try move(from: chosen, to: standard, device: device, now: now)
            defaults.removeObject(forKey: SettingsFolder.defaultsKey)
            return .moved(moved)
        } catch let NotYet.waiting(why) {
            return .waiting(why)
        } catch let NotYet.because(why) {
            return .notYet(why)
        } catch {
            return .notYet("\(error)")
        }
    }

    private enum NotYet: Error { case waiting(String), because(String) }

    private static func move(from chosen: SettingsFolder, to standard: SettingsFolder, device: String?, now: Date) throws -> Moved {
        let fm = FileManager.default
        var isDirectory: ObjCBool = false
        guard fm.fileExists(atPath: chosen.directory.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            throw NotYet.waiting("\(chosen.directory.path) isn't there (is its cloud drive running?)")
        }
        if let problem = FileSafety.folderProblem(chosen.directory) { throw NotYet.because(problem) }
        // A folder with neither file is one a cloud drive hasn't filled in
        // yet (or an empty one made in its place): bringing that back would
        // put this Mac's settings aside for nothing.
        guard fm.fileExists(atPath: chosen.rulesFile.path)
                || fm.fileExists(atPath: chosen.directory.appendingPathComponent("sidebar.json").path) else {
            throw NotYet.waiting("\(chosen.directory.path) has no rules.json or sidebar.json in it yet")
        }

        // What comes back: the settings files, config.ts's .bak copies, and
        // Sync's notes when they are this Mac's.
        let names = (try? fm.contentsOfDirectory(atPath: chosen.directory.path)) ?? []
        // Only config.ts's own copies (ConfigSwap names them config.ts….bak).
        let baks = names.filter { $0.hasPrefix("config.ts") && $0.hasSuffix(".bak") }.sorted()
        var bring = (carried + baks).filter { fm.fileExists(atPath: chosen.directory.appendingPathComponent($0).path) }
        let theirNotes = chosen.directory.appendingPathComponent(notes)
        var notesLeftBehind = false
        var freshNotes: SyncLocal?
        if fm.fileExists(atPath: theirNotes.path) {
            let saved = fm.contents(atPath: theirNotes.path).flatMap { try? JSONDecoder().decode(SyncLocal.self, from: $0) }
            if let saved, saved.device == nil || saved.device == device {
                bring.append(notes)
            } else {
                // Another Mac's notes (a folder two Macs shared): its history
                // and holds aren't this Mac's. Notes naming that device make
                // the next sync treat the folder as new here, the careful way
                // (docs/sync.md, Safety): shared settings win, nothing is deleted.
                notesLeftBehind = true
                var n = SyncLocal()
                n.device = saved?.device ?? "another-mac"
                freshNotes = n
            }
        }
        // Copying must not turn a file betterlink would refuse into one it trusts.
        for name in bring {
            if let problem = FileSafety.problem(with: chosen.directory.appendingPathComponent(name)) {
                throw NotYet.because(problem)
            }
        }

        try fm.createDirectory(at: standard.directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        if let problem = FileSafety.folderProblem(standard.directory) { throw NotYet.because(problem) }

        // The standard folder's own copies that would be replaced or are now
        // stale (the chosen folder no longer has them) go aside, never away.
        var replaced: [String] = []
        for name in carried + [notes] {
            let mine = standard.directory.appendingPathComponent(name)
            guard fm.fileExists(atPath: mine.path) || isLink(mine) else { continue }
            let theirs = chosen.directory.appendingPathComponent(name)
            if bring.contains(name), sameContents(mine, theirs) { continue }
            replaced.append(name)
        }
        var earlier: URL?
        if !replaced.isEmpty {
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.dateFormat = "yyyy-MM-dd HH.mm.ss"
            let dir = standard.directory.appendingPathComponent("Earlier settings \(f.string(from: now))", isDirectory: true)
            try fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            for name in replaced {
                try fm.moveItem(at: standard.directory.appendingPathComponent(name), to: dir.appendingPathComponent(name))
            }
            earlier = dir
        }

        for name in bring {
            let from = chosen.directory.appendingPathComponent(name)
            let to = standard.directory.appendingPathComponent(name)
            if fm.fileExists(atPath: to.path) || isLink(to) {
                // The same file already (nothing differed), or a .bak the
                // standard folder has of its own, which stays.
                continue
            }
            if (try? fm.destinationOfSymbolicLink(atPath: from.path)) != nil {
                // Link to the same file, by its full path (a relative link
                // would point nowhere from here). Never copy what a link
                // points to: any program can put a link to a file only
                // betterlink may read (with Full Disk Access) in a folder
                // and name it in the defaults, and a copy would hand it that
                // file's contents (security audit, Nov 2026).
                try fm.createSymbolicLink(at: to, withDestinationURL: from.resolvingSymlinksInPath())
            } else {
                try fm.copyItem(at: from, to: to)
            }
        }
        if let freshNotes {
            try SettingsFile.write(freshNotes, to: standard.directory.appendingPathComponent(notes), what: notes)
        }
        return Moved(from: chosen.directory, files: bring, earlier: earlier, notesLeftBehind: notesLeftBehind)
    }

    /// A folder chosen before is still named but not ready, so this Mac
    /// runs on the standard folder's older copy until it comes back: Sync
    /// waits meanwhile, so that copy is never sent to the other Macs.
    public static func waiting(defaults: UserDefaults = .standard,
                               environment: [String: String] = ProcessInfo.processInfo.environment) -> Bool {
        if let home = environment["BETTERLINK_HOME"], !home.isEmpty { return false }
        guard let path = defaults.string(forKey: SettingsFolder.defaultsKey), !path.isEmpty else { return false }
        let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath, isDirectory: true)
        if url.resolvingSymlinksInPath().standardizedFileURL.path
            == SettingsFolder.defaultDirectory.resolvingSymlinksInPath().standardizedFileURL.path { return false }
        return !SettingsFolder.isReady(url)
    }

    private static func isLink(_ url: URL) -> Bool {
        (try? FileManager.default.destinationOfSymbolicLink(atPath: url.path)) != nil
    }

    private static func sameContents(_ a: URL, _ b: URL) -> Bool {
        if isLink(a) || isLink(b) {
            return isLink(a) && isLink(b) && a.resolvingSymlinksInPath() == b.resolvingSymlinksInPath()
        }
        guard let x = FileManager.default.contents(atPath: a.path), let y = FileManager.default.contents(atPath: b.path) else { return false }
        return x == y
    }

    /// The Log's words for what happened.
    public static func describe(_ outcome: Outcome) -> String? {
        switch outcome {
        case .nothingChosen:
            return nil
        case .waiting(let why):
            return "betterlink now keeps settings in one place on each Mac and shares them through Sync. "
                + "It couldn't bring them back from the settings folder you chose yet: \(why). Until it can, this Mac uses its earlier copy in \(SettingsFolder.defaultDirectory.path) and Sync waits; "
                + "quit and open betterlink once that folder is back. Nothing was changed."
        case .notYet(let why):
            return "betterlink now keeps settings in one place on each Mac and shares them through Sync. "
                + "It couldn't bring them back from the settings folder you chose yet, so it keeps using that folder for now: \(why). It tries again at the next launch."
        case .moved(let m):
            var s = "betterlink now keeps this Mac's settings in \(SettingsFolder.defaultDirectory.path) and shares them only through Sync. "
                + "It brought them back from \(m.from.path) and left that folder as it was; betterlink no longer reads it."
            if let earlier = m.earlier { s += " What was here before is in \"\(earlier.lastPathComponent)\"." }
            if m.notesLeftBehind { s += " That folder's sync notes were another Mac's, so the next sync treats this Mac as new and takes the shared settings first." }
            return s
        }
    }
}
