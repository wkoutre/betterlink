import Foundation

/// Names you give open tabs (the sidebar's Rename Tab, `betterlink tabs
/// rename`): shown in place of the page's title until the tab closes. Useful
/// for five tabs all titled "Dashboard". The browser never hears of them.
///
/// Kept per browser profile and per run of the browser: a browser numbers its
/// tabs again from the start after a restart, so a name kept past its run
/// would land on whichever new tab got the old number.
public struct TabNames: Equatable, Sendable {
    /// One browser profile's names, for the run of the browser they were given in.
    public struct Run: Equatable, Sendable {
        public var pid: Int
        public var names: [Int: String]
    }

    /// Browser profile (`profile(instance:session:)`) -> its run's names.
    public private(set) var runs: [String: Run] = [:]

    /// Longer names are cut: a tab row shows one line.
    public static let maxLength = 200

    public init() {}

    /// From what `stored` wrote. Anything malformed is dropped.
    public init(stored: [String: Any]) {
        for (profile, value) in stored {
            guard let d = value as? [String: Any], let pid = d["pid"] as? Int, let raw = d["names"] as? [String: String] else { continue }
            var names: [Int: String] = [:]
            for (k, v) in raw { if let id = Int(k), let n = Self.clean(v) { names[id] = n } }
            if !names.isEmpty { runs[profile] = Run(pid: pid, names: names) }
        }
    }

    /// For UserDefaults: profile -> {pid, names: {tab id: name}}.
    public var stored: [String: Any] {
        runs.mapValues { r in
            ["pid": r.pid, "names": Dictionary(uniqueKeysWithValues: r.names.map { (String($0.key), $0.value) })] as [String: Any]
        }
    }

    /// The browser profile a connection belongs to: the extension's id for it,
    /// which stays the same across restarts, else the connection itself.
    public static func profile(instance: String?, session: String) -> String {
        if let instance, !instance.isEmpty { return instance }
        return session
    }

    /// What `name` becomes when kept: trimmed, one line, at most `maxLength`;
    /// nil when nothing is left (which takes a name away).
    public static func clean(_ name: String?) -> String? {
        guard let name else { return nil }
        let line = name.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        return line.isEmpty ? nil : String(line.prefix(maxLength))
    }

    /// The name of `tab`, given in this run of the browser.
    public func name(_ tab: Int, profile: String, pid: Int) -> String? {
        guard let r = runs[profile], r.pid == pid else { return nil }
        return r.names[tab]
    }

    /// Names `tab`, or takes its name away when `name` is empty or nil.
    /// Returns whether anything changed.
    @discardableResult
    public mutating func set(_ name: String?, tab: Int, profile: String, pid: Int) -> Bool {
        var r = runs[profile].flatMap { $0.pid == pid ? $0 : nil } ?? Run(pid: pid, names: [:])
        let old = r.names[tab]
        r.names[tab] = Self.clean(name)
        guard r.names[tab] != old else { return false }
        runs[profile] = r.names.isEmpty ? nil : r
        return true
    }

    /// One connected browser profile and every tab it has open now.
    public struct Open: Sendable {
        public var profile: String
        public var pid: Int
        public var tabs: Set<Int>
        public init(profile: String, pid: Int, tabs: Set<Int>) {
            self.profile = profile
            self.pid = pid
            self.tabs = tabs
        }
    }

    /// Forgets the names of tabs that closed, and every name from an earlier
    /// run of a browser that is running again. A profile that isn't connected
    /// keeps its names: its browser may only be quitting. Returns whether
    /// anything was forgotten.
    @discardableResult
    public mutating func settle(_ open: [Open]) -> Bool {
        var changed = false
        for o in open {
            guard var r = runs[o.profile] else { continue }
            if r.pid != o.pid {
                runs[o.profile] = nil
                changed = true
                continue
            }
            let kept = r.names.filter { o.tabs.contains($0.key) }
            guard kept.count != r.names.count else { continue }
            r.names = kept
            runs[o.profile] = kept.isEmpty ? nil : r
            changed = true
        }
        return changed
    }
}
