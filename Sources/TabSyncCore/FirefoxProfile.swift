import Foundation

/// Which Firefox (or Zen) profile a copy of the Tabs add-on runs in.
///
/// Firefox runs each open profile in a process of its own, and that process
/// holds its profile folder's `.parentlock` open for as long as it runs. So
/// the browser process a session reports (`browserPid`) names its profile by
/// the lock it holds, and profiles.ini names the folder. No storage is read.
public enum FirefoxProfile {
    /// The profile whose folder holds a lock among `openPaths` (the paths the
    /// browser process has open), by its name in `profilesINI`. `root` is the
    /// browser's data folder, which relative profile paths start from.
    public static func name(openPaths: [String], profilesINI: String, root: URL) -> String? {
        let locked = Set(openPaths.compactMap { path -> String? in
            let url = URL(fileURLWithPath: path)
            guard [".parentlock", "parent.lock"].contains(url.lastPathComponent) else { return nil }
            return url.deletingLastPathComponent().standardizedFileURL.path
        })
        guard !locked.isEmpty else { return nil }
        for p in profiles(profilesINI) {
            let dir = p.isRelative ? root.appendingPathComponent(p.path) : URL(fileURLWithPath: p.path)
            if locked.contains(dir.standardizedFileURL.path) { return p.name }
        }
        return nil
    }

    /// Each [ProfileN] section's Name, Path and IsRelative.
    static func profiles(_ text: String) -> [(name: String, path: String, isRelative: Bool)] {
        var out: [(name: String, path: String, isRelative: Bool)] = []
        var fields: [String: String]?
        func flush() {
            if let f = fields, let name = f["Name"], let path = f["Path"], !name.isEmpty, !path.isEmpty {
                out.append((name, path, f["IsRelative"] != "0"))
            }
        }
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("[") {
                flush()
                fields = line.wholeMatch(of: #/\[Profile[0-9]+\]/#) != nil ? [:] : nil
            } else if fields != nil, let eq = line.firstIndex(of: "=") {
                fields?[String(line[..<eq])] = String(line[line.index(after: eq)...])
            }
        }
        flush()
        return out
    }
}
