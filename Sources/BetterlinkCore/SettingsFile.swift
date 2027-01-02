import Foundation

/// Writing a JSON file in the settings folder safely; shared by rules.json and
/// sidebar.json.
public enum SettingsFile {
    /// Pretty-printed JSON, readable only by the user. When the file is a
    /// symlink (into a dotfiles repo, say), the file it points to is written:
    /// an atomic write to the link itself would replace the link with a plain
    /// file and leave its target stale. A link to a file that isn't there is
    /// refused: saving would create that file wherever the link points, with
    /// betterlink's own permissions, and any program can plant such a link in a
    /// settings folder. (fileExists follows the link, so it is false for one.)
    /// `compact`: no indents or sorted keys, for a file nobody reads by hand.
    public static func write<T: Encodable>(_ value: T, to file: URL, what: String, compact: Bool = false) throws {
        let dir = file.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let enc = JSONEncoder(); enc.outputFormatting = compact ? [] : [.prettyPrinted, .sortedKeys]
        let fm = FileManager.default
        if let destination = try? fm.destinationOfSymbolicLink(atPath: file.path), !fm.fileExists(atPath: file.path) {
            throw ConfigError.unsafeFile("Refused to save \(what): it is a link to \(destination), which doesn't exist. Create that file or remove the link.")
        }
        let target = file.resolvingSymlinksInPath()
        try enc.encode(value).write(to: target, options: [.atomic])
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: target.path)
        removeLeftovers(of: target)
    }

    /// Removes what an atomic write of `file` leaves behind when its program
    /// is killed halfway: "sidebar.json.sb-1a2b3c4d-AbCdEf", a copy of the
    /// settings nobody reads. Only ones older than ten minutes: a newer one
    /// may be another program's write, under way.
    private static func removeLeftovers(of file: URL) {
        let fm = FileManager.default, dir = file.deletingLastPathComponent()
        for name in (try? fm.contentsOfDirectory(atPath: dir.path)) ?? [] where name.hasPrefix(file.lastPathComponent + ".sb-") {
            let path = dir.appendingPathComponent(name).path
            guard let a = try? fm.attributesOfItem(atPath: path), a[.type] as? FileAttributeType == .typeRegular,
                  let at = a[.modificationDate] as? Date, Date().timeIntervalSince(at) > 600 else { continue }
            try? fm.removeItem(atPath: path)
        }
    }

    /// Runs `body` holding an exclusive lock on a file beside `file`, so the app
    /// and the CLI (an agent) never interleave a read-change-write. Gives up
    /// after `wait` seconds: a save takes milliseconds, so by then another
    /// betterlink is stuck holding it, and waiting would freeze this one too.
    public static func withLock<T>(beside file: URL, name: String, what: String, wait: TimeInterval = 5, _ body: () throws -> T) throws -> T {
        let dir = file.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let fd = open(dir.appendingPathComponent(name).path, O_RDWR | O_CREAT, 0o600)
        guard fd >= 0 else { throw ConfigError.unsafeFile("Couldn't lock \(what) (\(String(cString: strerror(errno)))).") }
        defer { close(fd) }
        let start = ProcessInfo.processInfo.systemUptime
        while flock(fd, LOCK_EX | LOCK_NB) != 0 {
            let why = errno
            guard why == EINTR || why == EWOULDBLOCK else { throw ConfigError.unsafeFile("Couldn't lock \(what) (\(String(cString: strerror(why)))).") }
            guard ProcessInfo.processInfo.systemUptime - start < wait else {
                throw ConfigError.unsafeFile("Another betterlink is still changing \(what), so nothing was changed. Try again. If it keeps happening, quit betterlink and open it again.")
            }
            usleep(why == EINTR ? 0 : 5_000)
        }
        defer { flock(fd, LOCK_UN) }
        return try body()
    }
}
