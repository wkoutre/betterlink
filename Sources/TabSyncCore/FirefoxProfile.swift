import Foundation

/// Which Firefox (or Zen) profile a copy of the Tabs add-on runs in.
///
/// Firefox runs each open profile in a process of its own, and that process
/// holds its profile folder's `.parentlock` open for as long as it runs. So
/// the browser process a session reports (`browserPid`) names its profile by
/// the lock it holds, and profiles.ini names the folder. No storage is read.
///
/// macOS 27 can keep other apps out of Firefox's data folder (App Data
/// protection: reading profiles.ini failed with EPERM in a live test), so a
/// profiles.ini that can't be read isn't needed: the folder Firefox made for
/// a profile is named "<8 random characters>.<the profile's name>".
public enum FirefoxProfile {
    /// The profile whose folder holds a lock among `openPaths` (the paths the
    /// browser process has open): its name in `profilesINI`, or from the
    /// folder's own name when profiles.ini is unread (nil) or doesn't list it.
    /// `root` is the browser's data folder, which relative profile paths
    /// start from.
    public static func name(openPaths: [String], profilesINI: String?, root: URL) -> String? {
        let locked = openPaths.compactMap { path -> String? in
            let url = URL(fileURLWithPath: path)
            guard [".parentlock", "parent.lock"].contains(url.lastPathComponent) else { return nil }
            return url.deletingLastPathComponent().standardizedFileURL.path
        }
        guard let lock = locked.first else { return nil }
        for p in profiles(profilesINI ?? "") {
            let dir = p.isRelative ? root.appendingPathComponent(p.path) : URL(fileURLWithPath: p.path)
            if Set(locked).contains(dir.standardizedFileURL.path) { return p.name }
        }
        return name(folder: URL(fileURLWithPath: lock).lastPathComponent)
    }

    /// A profile's name from its folder's: what follows the random prefix
    /// Firefox gives each folder it makes ("z4lg4g16.Work" is Work), or the
    /// whole name for a folder made some other way.
    static func name(folder: String) -> String? {
        guard !folder.isEmpty else { return nil }
        if let dot = folder.firstIndex(of: "."), folder.distance(from: folder.startIndex, to: dot) == 8,
           folder[..<dot].allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }), folder.index(after: dot) < folder.endIndex {
            return String(folder[folder.index(after: dot)...])
        }
        return folder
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
