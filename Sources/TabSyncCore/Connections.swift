import Foundation

/// What the Sidebar page and `betterlink tabs helpers` say about one browser's
/// Tabs extension: which of its profiles are connected, and on what version.
/// The helper file (`HostRegistration`) only says the browser *can* start the
/// helper; this says whether an extension really did.
public struct ExtensionConnections: Equatable, Sendable {
    /// One connected copy of the extension, one per browser profile.
    public struct Profile: Equatable, Sendable {
        /// The profile's name in the browser ("Work"), or nil while not yet found.
        public var name: String?
        /// The extension version it runs, from its hello.
        public var version: String?
        /// It runs an older version than the folder holds. A copy that can
        /// reload itself is asked to at once (`TabsModel`), so this lasts
        /// only for one that can't (before 0.3) or that was loaded from
        /// another folder.
        public var needsReload: Bool
        /// It said hello and has sent no tabs: what it waits for. Nil once
        /// it sent them.
        public var waiting: Waiting?

        public init(name: String?, version: String?, needsReload: Bool, waiting: Waiting? = nil) {
            self.name = name; self.version = version; self.needsReload = needsReload; self.waiting = waiting
        }
    }

    /// What a copy that said hello and sent no tabs waits for.
    public enum Waiting: Equatable, Sendable {
        /// Nothing it says: its first list of tabs is on its way, or it is
        /// older than 0.7 and can't say.
        case tabs
        /// The browser hasn't answered this call (`BrowserSession.stall`).
        case browser(BrowserCall)
        /// Asked whether it is running (`Command.ping`), it didn't answer.
        case noAnswer
    }

    public enum State: String, Sendable {
        /// The browser isn't open, so nothing can be connected.
        case notRunning
        /// Open, but no copy of the extension has said hello.
        case none
        /// Every connected copy runs the folder's version (or can't be compared).
        case connected
        /// At least one connected copy needs reloading by hand.
        case outdated
    }

    public var state: State
    /// Connected profiles, sorted by name.
    public var profiles: [Profile]

    /// `sessions` are this browser's connected copies; `folderVersion` is the
    /// version in the folder browsers load the extension from.
    /// `waiting`: for each session, what it waits for when it has sent no
    /// tabs (`Profile.waiting`).
    public init(running: Bool, sessions: [(name: String?, version: String?)], folderVersion: String?, waiting: [Waiting?] = []) {
        profiles = sessions.enumerated().map { i, s in
            let older = s.version.flatMap { v in folderVersion.map { ExtensionCopy.compare(v, $0) == .orderedAscending } } ?? false
            return Profile(name: s.name, version: s.version, needsReload: older, waiting: i < waiting.count ? waiting[i] : nil)
        }
        .sorted { ($0.name ?? "\u{10FFFF}").localizedStandardCompare($1.name ?? "\u{10FFFF}") == .orderedAscending }
        if profiles.isEmpty { state = running ? .none : .notRunning }
        else { state = profiles.contains(where: \.needsReload) ? .outdated : .connected }
    }

    /// One line for under the browser's row, or nil when there's nothing to say.
    /// `helperSetUp`: the helper file is in place (without it no extension
    /// can connect, and the row's own badge says so).
    /// `addOn`: a Firefox-family browser, which installs the add-on from a
    /// file instead of loading a folder in chrome://extensions.
    public func line(browser: String, helperSetUp: Bool, addOn: Bool = false) -> String? {
        switch state {
        case .notRunning:
            return nil
        case .none:
            guard helperSetUp else { return nil }
            return addOn
                ? "No Tabs add-on is connected in \(browser). Install it in each profile from the setup guide."
                : "No Tabs extension is connected in \(browser). Add it in each profile, and check that Developer mode is still on in chrome://extensions."
        case .connected, .outdated:
            let names = labels
            var text = "Connected: " + names.joined(separator: ", ") + "."
            let stale = profiles.indices.filter { profiles[$0].needsReload }.map { names[$0] }
            if !stale.isEmpty {
                let which = stale.joined(separator: " and ") + (stale.count == 1 ? ", which runs" : ", which run")
                text += addOn
                    ? " Install the add-on again from the setup guide for " + which + " an older copy than betterlink's."
                    : " Reload the Tabs extension in chrome://extensions for " + which + " an older copy than betterlink's, or load the folder Show in Finder opens."
            }
            let silent = profiles.indices.filter { profiles[$0].waiting != nil }
            for i in silent { text += " " + Self.waitingLine(names[i], browser: browser, profiles[i].waiting!) }
            return text
        }
    }

    /// What a copy that said hello and sent no tabs waits for, as a sentence.
    static func waitingLine(_ label: String, browser: String, _ w: Waiting) -> String {
        switch w {
        case .tabs:
            return "\(label) hasn't sent its tabs yet."
        case .browser(let call):
            return "\(label) hasn't sent its tabs: \(browser) hasn't answered the extension's \(call.step) since "
                + Self.clock(call.since) + "."
        case .noAnswer:
            return "\(label) hasn't sent its tabs and doesn't answer: \(browser) may have stopped the extension in that profile."
        }
    }

    /// A browser-clock time (ms since 1970) as the time of day here.
    static func clock(_ ms: Double) -> String {
        let f = DateFormatter()
        f.dateStyle = .short
        f.timeStyle = .short
        return f.string(from: Date(timeIntervalSince1970: ms / 1000))
    }

    /// Each profile's name and version. A profile whose name isn't found yet
    /// (a copy loaded under another id, or one just connected) is "Unnamed
    /// profile", numbered when there are several, so no two read the same.
    var labels: [String] {
        let unnamed = profiles.filter { $0.name == nil }.count
        var n = 0
        return profiles.map { p in
            let name: String
            if let given = p.name { name = given } else {
                n += 1
                name = unnamed > 1 ? "Unnamed profile \(n)" : "Unnamed profile"
            }
            return name + (p.version.map { " (\($0))" } ?? "")
        }
    }
}

/// When to check a browser's tab list against the browser (`Command.refresh`):
/// as it comes to the front, at most once a minute per connection, never in
/// the first minute after it connected (its snapshot is that fresh). A list
/// that went wrong without a sequence gap is put right the next time you
/// switch to the browser, for the cost of one list without icons.
public struct RefreshPacer: Sendable {
    public static let interval: TimeInterval = 60

    private var last: [String: TimeInterval] = [:]

    public init() {}

    /// A connection appeared: its first snapshot counts as a check.
    public mutating func connected(_ id: String, now: TimeInterval) {
        if last[id] == nil { last[id] = now }
    }

    /// Its browser came to the front: whether to check it now.
    public mutating func browserInFront(_ id: String, now: TimeInterval) -> Bool {
        if let at = last[id], now - at < Self.interval { return false }
        last[id] = now
        return true
    }

    /// Forgets connections that are gone.
    public mutating func keep(_ ids: Set<String>) {
        last = last.filter { ids.contains($0.key) }
    }
}
