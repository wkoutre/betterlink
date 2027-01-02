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
        /// It was loaded from a folder and runs an older version than the
        /// folder holds. A copy that can reload itself is asked to at once
        /// (`TabsModel`), so this lasts only for one that can't (before 0.3)
        /// or that was loaded from another folder. Never a store copy: the
        /// browser updates that one, some time after betterlink's own update.
        public var needsReload: Bool
        /// It said hello and has sent no tabs: what it waits for. Nil once
        /// it sent them.
        public var waiting: Waiting?
        /// It came from the Chrome Web Store (`ProfileLocator.isStoreCopy`);
        /// false for one loaded from a folder; nil while its profile isn't
        /// found, and in Firefox and Zen, which the store doesn't serve.
        public var fromStore: Bool?

        public init(name: String?, version: String?, needsReload: Bool, waiting: Waiting? = nil, fromStore: Bool? = nil) {
            self.name = name; self.version = version; self.needsReload = needsReload; self.waiting = waiting
            self.fromStore = fromStore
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
    /// `fromStore`: for each session, where it was installed from
    /// (`Profile.fromStore`).
    /// `storeServes`: a Chromium browser, whose copy can be the store's. Until
    /// its origin is known, an older copy there isn't called outdated: it may
    /// be the store's, which reloading doesn't update.
    public init(running: Bool, sessions: [(name: String?, version: String?)], folderVersion: String?, waiting: [Waiting?] = [],
                fromStore: [Bool?] = [], storeServes: Bool = false) {
        profiles = sessions.enumerated().map { i, s in
            let older = s.version.flatMap { v in folderVersion.map { ExtensionCopy.compare(v, $0) == .orderedAscending } } ?? false
            let store = i < fromStore.count ? fromStore[i] : nil
            return Profile(name: s.name, version: s.version, needsReload: older && (storeServes ? store == false : store != true),
                           waiting: i < waiting.count ? waiting[i] : nil, fromStore: store)
        }
        .sorted { ($0.name ?? "\u{10FFFF}").localizedStandardCompare($1.name ?? "\u{10FFFF}") == .orderedAscending }
        if profiles.isEmpty { state = running ? .none : .notRunning }
        else { state = profiles.contains(where: \.needsReload) ? .outdated : .connected }
    }

    /// The profiles whose copy was loaded from a folder, which can move to
    /// the Chrome Web Store's, by the names the line gives them.
    public var loadedFromFolder: [String] {
        zip(profiles, labels).filter { $0.0.fromStore == false }.map { $0.0.name ?? $0.1 }
    }

    /// What the setup guide says to someone whose copy was loaded from a
    /// folder, or nil when there is none. The store's page offers Remove, not
    /// Add, while a copy with the same id is there, and turns to Add once it
    /// is gone.
    public var moveToStoreLine: String? {
        let names = loadedFromFolder
        guard let last = names.last else { return nil }
        let which = names.count == 1 ? last : names.dropLast().joined(separator: ", ") + " and " + last
        return "\(which) \(names.count == 1 ? "runs a copy" : "run copies") loaded from a folder, which still works. "
            + "To switch, open the store's page in that profile, click Remove, then Add on the same page. "
            + "Removing it forgets names you gave to open tabs and turns Allow in Incognito off. "
            + "Once every profile has switched, you can turn Developer mode off."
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
                : "No Tabs extension is connected in \(browser). Add it in each profile from the setup guide. If you loaded it from a folder, check that Developer mode is still on in chrome://extensions."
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
