import Foundation

/// A browser betterlink can open links in.
public struct Browser: Equatable, Hashable, Sendable, Identifiable {
    public enum Family: String, Codable, Sendable {
        /// Chrome and its relatives: profiles listed in "Local State", opened
        /// with --profile-directory.
        case chromium
        /// Firefox and its relatives: profiles listed in profiles.ini, opened with -P.
        case firefox
        /// No profile betterlink can pick (Safari, Arc): the link just opens in the browser.
        case plain
    }

    public let name: String
    public let bundleId: String
    public let family: Family
    /// The browser's data folder under ~/Library/Application Support, when it
    /// keeps a profile list there.
    public let dataFolder: String?
    /// The browser refuses a second process, so a profile can't travel on a
    /// fresh command line: betterlink switches the running browser to the
    /// profile by AppleScript instead (Dia, whose profiles are its spaces).
    public let switchesProfileByScript: Bool
    /// The browser keeps each profile's color as a user color theme in the
    /// profile's Preferences and records no frame color in Local State (Dia:
    /// `profile_highlight_color` is black for every profile), so the color is
    /// read from Preferences only (`ProfileCatalog.profileColor`).
    public let colorsByUserColor: Bool
    public var id: String { bundleId }

    public init(name: String, bundleId: String, family: Family, dataFolder: String?,
                switchesProfileByScript: Bool = false, colorsByUserColor: Bool = false) {
        self.name = name; self.bundleId = bundleId; self.family = family; self.dataFolder = dataFolder
        self.switchesProfileByScript = switchesProfileByScript
        self.colorsByUserColor = colorsByUserColor
    }

    /// The file listing the browser's profiles, under `home`.
    public func profilesFile(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL? {
        guard let dataFolder else { return nil }
        let dir = home.appendingPathComponent("Library/Application Support").appendingPathComponent(dataFolder)
        switch family {
        case .chromium: return dir.appendingPathComponent("Local State")
        case .firefox: return dir.appendingPathComponent("profiles.ini")
        case .plain: return nil
        }
    }

    public static let brave = known[0]

    /// Browsers betterlink knows. Bundle ids and data folders for most come
    /// from Finicky's browsers.json (github.com/johnste/finicky, MIT); Dia's
    /// from Raycast's Dia extension. Opening a link in a profile was tested by
    /// hand with Brave only; the rest follow their family's documented flags,
    /// except Dia, which allows one process only (see `DiaSpace`).
    /// Order matters: with no usable fallback, links open in the first
    /// installed Chromium browser here (the README lists this order).
    public static let known: [Browser] = [
        Browser(name: "Brave", bundleId: "com.brave.Browser", family: .chromium, dataFolder: "BraveSoftware/Brave-Browser"),
        Browser(name: "Brave Nightly", bundleId: "com.brave.Browser.nightly", family: .chromium, dataFolder: "BraveSoftware/Brave-Browser-Nightly"),
        Browser(name: "Google Chrome", bundleId: "com.google.Chrome", family: .chromium, dataFolder: "Google/Chrome"),
        Browser(name: "Google Chrome Beta", bundleId: "com.google.Chrome.beta", family: .chromium, dataFolder: "Google/Chrome Beta"),
        Browser(name: "Google Chrome Canary", bundleId: "com.google.Chrome.canary", family: .chromium, dataFolder: "Google/Chrome Canary"),
        Browser(name: "Chromium", bundleId: "org.chromium.Chromium", family: .chromium, dataFolder: "Chromium"),
        Browser(name: "Microsoft Edge", bundleId: "com.microsoft.edgemac", family: .chromium, dataFolder: "Microsoft Edge"),
        Browser(name: "Dia", bundleId: "company.thebrowser.dia", family: .chromium, dataFolder: "Dia/User Data", switchesProfileByScript: true, colorsByUserColor: true),
        Browser(name: "Comet", bundleId: "ai.perplexity.comet", family: .chromium, dataFolder: "Comet"),
        Browser(name: "Vivaldi", bundleId: "com.vivaldi.Vivaldi", family: .chromium, dataFolder: "Vivaldi"),
        Browser(name: "Helium", bundleId: "net.imput.helium", family: .chromium, dataFolder: "net.imput.helium"),
        Browser(name: "Opera", bundleId: "com.operasoftware.Opera", family: .chromium, dataFolder: "com.operasoftware.Opera"),
        Browser(name: "Opera GX", bundleId: "com.operasoftware.OperaGX", family: .chromium, dataFolder: "com.operasoftware.OperaGX"),
        Browser(name: "Ecosia", bundleId: "org.ecosia.browser", family: .chromium, dataFolder: "EcosiaBrowser"),
        Browser(name: "Wavebox", bundleId: "com.bookry.wavebox", family: .chromium, dataFolder: "WaveboxApp"),
        Browser(name: "Yandex", bundleId: "ru.yandex.desktop.yandex-browser", family: .chromium, dataFolder: "Yandex/YandexBrowser"),
        Browser(name: "Firefox", bundleId: "org.mozilla.firefox", family: .firefox, dataFolder: "Firefox"),
        Browser(name: "Firefox Developer Edition", bundleId: "org.mozilla.firefoxdeveloperedition", family: .firefox, dataFolder: "Firefox"),
        Browser(name: "Zen", bundleId: "app.zen-browser.zen", family: .firefox, dataFolder: "zen"),
        Browser(name: "Safari", bundleId: "com.apple.Safari", family: .plain, dataFolder: nil),
        Browser(name: "Arc", bundleId: "company.thebrowser.Browser", family: .plain, dataFolder: nil),
    ]

    public static func known(bundleId: String) -> Browser? { known.first { $0.bundleId == bundleId } }

    /// The known browsers `isInstalled` accepts, in `known`'s order. With
    /// `BETTERLINK_HOME` set (a test folder), `BETTERLINK_BROWSERS` (bundle
    /// ids, comma separated) narrows them, to see how a Mac without some
    /// browser treats settings synced from one with it. Ignored otherwise,
    /// so it can never change what a real setup routes.
    public static func installed(_ isInstalled: (String) -> Bool,
                                 environment: [String: String] = ProcessInfo.processInfo.environment) -> [Browser] {
        let list = known.filter { isInstalled($0.bundleId) }
        guard let home = environment["BETTERLINK_HOME"], !home.isEmpty, let only = environment["BETTERLINK_BROWSERS"] else { return list }
        let keep = Set(only.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) })
        return list.filter { keep.contains($0.bundleId) }
    }

    /// How the Tabs extension in a browser reaches betterlink.
    public enum TabRoute: Equatable, Sendable {
        /// A Chromium browser, or Firefox or Zen, starts betterlink-tabhost
        /// over native messaging, from the helper file betterlink writes where
        /// the browser reads it (`HostRegistration`); profiles are read from
        /// the browser's data folder.
        case nativeHost(dataFolder: String)
        /// Safari runs the extension that ships inside betterlink.app (an app
        /// extension) and has no helper file or profile folder: the app relays
        /// its messages itself (`SafariRelay`).
        case safariExtension
    }

    /// The bundle id of the one browser whose extension rides in the app.
    public static let safariBundleId = "com.apple.Safari"

    /// How this browser's Tabs extension reaches betterlink, or nil when it
    /// has none (Arc).
    public var tabRoute: TabRoute? {
        if family != .plain, let dataFolder { return .nativeHost(dataFolder: dataFolder) }
        if bundleId == Self.safariBundleId { return .safariExtension }
        return nil
    }

    /// The helper file's data folder, for a browser that starts the tab helper.
    public var hostFolder: String? {
        if case .nativeHost(let f) = tabRoute { return f }
        return nil
    }

    /// Whether the sidebar can attach to this browser: it has a Tabs extension
    /// that reaches betterlink (`tabRoute`).
    public var hostsSidebar: Bool { tabRoute != nil }

    /// Whether the sidebar attaches to this browser before anyone picks: the
    /// Chromium browsers. Safari is on every Mac and its extension is off
    /// until a person turns it on, so it waits for its Attach switch:
    /// otherwise every Safari window would get an empty sidebar. Firefox and
    /// Zen wait for theirs too: their add-on is installed separately.
    public var attachesByDefault: Bool { family == .chromium && hostFolder != nil }

    /// Of `bundleIds`, the browsers the sidebar can attach to. A saved list
    /// may name one that can't (Firefox, an unknown id).
    public static func sidebarHosts(_ bundleIds: some Sequence<String>) -> Set<String> {
        Set(bundleIds.filter { known(bundleId: $0)?.hostsSidebar == true })
    }
}

/// A browser profile betterlink can open links in.
public struct BrowserProfile: Codable, Equatable, Hashable, Sendable, Identifiable {
    /// Bundle id of the profile's browser.
    public let browser: String
    /// What the browser needs to pick the profile: the folder name for
    /// Chromium ("Default", "Profile 1"), the profile name for Firefox, and
    /// "" for a browser without profiles.
    public let directory: String
    /// The name shown in betterlink: "Personal", "Work".
    public let name: String
    /// The profile's color as 0xRRGGBB, when the browser records one.
    public let color: UInt32?
    /// The name or color was chosen in betterlink, so reading the browser's
    /// profiles again keeps it. Absent (nil) for what came from the browser.
    public let ownName: Bool?
    public let ownColor: Bool?
    public var id: String { browser + "|" + directory }
    public var ref: ProfileRef { ProfileRef(browser: browser, directory: directory) }

    public init(browser: String = Browser.brave.bundleId, directory: String, name: String, color: UInt32?,
                ownName: Bool? = nil, ownColor: Bool? = nil) {
        self.browser = browser; self.directory = directory; self.name = name; self.color = color
        self.ownName = ownName; self.ownColor = ownColor
    }

    private enum CodingKeys: String, CodingKey { case browser, directory, name, color, ownName, ownColor }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        // Before 0.2 betterlink only knew Brave, so a profile without a browser is Brave's.
        browser = try c.decodeIfPresent(String.self, forKey: .browser) ?? Browser.brave.bundleId
        directory = try c.decode(String.self, forKey: .directory)
        name = try c.decode(String.self, forKey: .name)
        color = try c.decodeIfPresent(UInt32.self, forKey: .color)
        ownName = try c.decodeIfPresent(Bool.self, forKey: .ownName)
        ownColor = try c.decodeIfPresent(Bool.self, forKey: .ownColor)
    }

    /// `list` as a person left it, with each name and color that isn't the
    /// one in `before` marked as chosen in betterlink. So is everything typed
    /// for a profile added by hand.
    public static func markingEdits(_ list: [BrowserProfile], since before: [BrowserProfile]) -> [BrowserProfile] {
        list.map { p in
            let old = before.first { $0.ref == p.ref }
            return BrowserProfile(browser: p.browser, directory: p.directory, name: p.name, color: p.color,
                                  ownName: p.name == old?.name ? old?.ownName : true,
                                  ownColor: p.color == old?.color ? old?.ownColor : true)
        }
    }

    /// What reading the browsers' own profile lists changed.
    public struct Refresh: Equatable, Sendable {
        public var profiles: [BrowserProfile]
        /// Saved profiles the browser no longer lists: still saved because `keep` said so, or gone.
        public var kept: [BrowserProfile]
        public var dropped: [BrowserProfile]
        /// Saved profiles that got another name from the browser, as they were.
        public var renamed: [BrowserProfile]
    }

    /// The saved profiles after the browsers in `live` were read: theirs are
    /// the browser's now, but for names and colors chosen in betterlink.
    public static func refresh(_ saved: [BrowserProfile], with live: [BrowserProfile], keep: (ProfileRef) -> Bool = { _ in false }) -> Refresh {
        let read = Set(live.map(\.browser)), listed = Set(live.map(\.ref))
        let now = live.map { p -> BrowserProfile in
            guard let old = saved.first(where: { $0.ref == p.ref }) else { return p }
            // Once the browser says the same, it is the browser's again.
            // Dia finds a profile by its name there, so another name would
            // send its links to the fallback.
            let byName = Browser.known(bundleId: p.browser)?.switchesProfileByScript == true
            let ownName = old.ownName == true && old.name != p.name && !byName, ownColor = old.ownColor == true && old.color != p.color
            return BrowserProfile(browser: p.browser, directory: p.directory, name: ownName ? old.name : p.name,
                                  color: ownColor ? old.color : p.color, ownName: ownName ? true : nil, ownColor: ownColor ? true : nil)
        }
        let missing = saved.filter { read.contains($0.browser) && !listed.contains($0.ref) }
        let kept = missing.filter { keep($0.ref) }
        return Refresh(profiles: saved.filter { !read.contains($0.browser) } + now + kept, kept: kept,
                       dropped: missing.filter { !keep($0.ref) },
                       renamed: saved.filter { old in now.contains { $0.ref == old.ref && $0.name != old.name } })
    }

    /// The first profile in `list` that shares its name with another profile
    /// of the same browser, counting only names a change brought in: a
    /// profile that is new, or renamed, since `before`.
    ///
    /// Browsers let two profiles share a name (Dia, Chrome and Brave all
    /// do), and betterlink reads the browsers' profile lists as they are. A
    /// clash already in the list is the browser's own, and refusing it used to
    /// refuse every later edit too, even adding an unrelated profile.
    /// Routing copes with one (config.ts must name the browser, or the folder).
    public static func newNameClash(in list: [BrowserProfile], before: [BrowserProfile]) -> BrowserProfile? {
        list.enumerated().first { i, p in
            list.enumerated().contains { j, q in j != i && q.browser == p.browser && q.name == p.name }
                && !before.contains { $0.browser == p.browser && $0.directory == p.directory && $0.name == p.name }
        }?.element
    }

    /// Chromium names profile folders "Default" and "Profile <n>". Only those
    /// reach a Chromium browser's command line.
    public static func isValidDirectory(_ d: String) -> Bool {
        d.wholeMatch(of: #/Default|Profile [1-9][0-9]{0,3}/#) != nil
    }

    /// Whether `directory` may reach the command line of a browser in `family`.
    public static func isValid(directory d: String, family: Browser.Family) -> Bool {
        switch family {
        case .chromium: return isValidDirectory(d)
        case .firefox:
            // A Firefox profile name follows -P. It must not look like a switch.
            return !d.isEmpty && d.count <= 100 && !d.hasPrefix("-")
                && d.unicodeScalars.allSatisfy { $0.value >= 0x20 && $0.value != 0x7F }
        case .plain: return d.isEmpty
        }
    }
}

/// Which browser and profile: what a rule and the fallback point at.
public struct ProfileRef: Codable, Equatable, Hashable, Sendable {
    public let browser: String
    public let directory: String
    public init(browser: String, directory: String) { self.browser = browser; self.directory = directory }

    /// "com.brave.Browser|Profile 1" (the UserDefaults form), or a bare
    /// directory from before 0.2, which was always Brave's.
    public init(stored: String) {
        if let bar = stored.firstIndex(of: "|") {
            browser = String(stored[..<bar]); directory = String(stored[stored.index(after: bar)...])
        } else {
            browser = Browser.brave.bundleId; directory = stored
        }
    }
    public var stored: String { browser + "|" + directory }

    /// A Dia Space that runs on this profile's data, as a target of its own
    /// for a Sidebar Profile. Dia (1.61) can run several Spaces on one
    /// profile's folder ("Montclair Pod" on Primary's `Default`, MAC-MINI-24,
    /// 2026-12-16): the extension reports their tabs as that profile's, and
    /// only the window's title, "<Space>: <tab>", tells them apart. Kept as
    /// "Default#Montclair Pod" in `directory`, so a build from before Spaces
    /// sees a folder it doesn't have and shows nothing for it, never the
    /// profile's own Sidebar Profile. A Chromium folder never holds "#".
    public func space(_ name: String) -> ProfileRef {
        ProfileRef(browser: browser, directory: profileDirectory + Self.spaceMark + name)
    }

    /// The Dia Space this names (`space(_:)`), or nil for a profile. Only
    /// Dia has Spaces: another browser's folder or profile name with a "#"
    /// in it (a Firefox profile's name) is just a profile.
    public var spaceName: String? {
        guard browser == Self.dia, let mark = directory.range(of: Self.spaceMark) else { return nil }
        let name = String(directory[mark.upperBound...])
        return name.isEmpty ? nil : name
    }

    /// The profile folder: the profile whose data a Space runs on, or this one.
    public var profileDirectory: String {
        guard browser == Self.dia else { return directory }
        return directory.range(of: Self.spaceMark).map { String(directory[..<$0.lowerBound]) } ?? directory
    }

    static let spaceMark = "#"
    static let dia = "company.thebrowser.dia"
}

public struct ProfileCatalog: Equatable, Sendable {
    public let profiles: [BrowserProfile]

    public init(profiles: [BrowserProfile]) { self.profiles = profiles }

    /// Whether there is a real profile to pick (not only Safari or Arc).
    public var hasProfilesToChoose: Bool { profiles.contains { !$0.directory.isEmpty } }

    /// This catalog plus one entry for each installed browser without
    /// profiles (Safari, Arc). Those are never stored: they follow what is installed.
    public func addingPlain(installed: [Browser]) -> ProfileCatalog {
        let real = profiles.filter { !$0.directory.isEmpty }
        let plain = installed.filter { $0.family == .plain }
            .map { BrowserProfile(browser: $0.bundleId, directory: "", name: $0.name, color: nil) }
        return ProfileCatalog(profiles: real + plain)
    }

    /// Names that profiles in more than one browser use.
    public var ambiguousNames: Set<String> {
        var browsers: [String: Set<String>] = [:]
        for p in profiles { browsers[p.name, default: []].insert(p.browser) }
        return Set(browsers.filter { $0.value.count > 1 }.keys)
    }

    /// Names more than one profile uses, in one browser or several: a bare
    /// name like these can't pick a profile.
    public var repeatedNames: Set<String> {
        var count: [String: Int] = [:]
        for p in profiles { count[p.name, default: 0] += 1 }
        return Set(count.filter { $0.value > 1 }.keys)
    }

    /// Whether two profiles in one browser share this name.
    public func isRepeated(_ name: String, in browser: String) -> Bool {
        profiles.filter { $0.name == name && ($0.browser == browser || Browser.known(bundleId: $0.browser)?.name == browser) }.count > 1
    }

    public func profile(_ ref: ProfileRef) -> BrowserProfile? {
        profiles.first { $0.browser == ref.browser && $0.directory == ref.directory }
    }

    /// For config.ts: a profile by its name, optionally within one browser
    /// (by name or bundle id). Nil when there is none, or several.
    public func profile(named name: String, browser: String? = nil) -> BrowserProfile? {
        let matches = profiles.filter { p in
            guard p.name == name else { return false }
            guard let browser else { return true }
            return p.browser == browser || Browser.known(bundleId: p.browser)?.name == browser
        }
        return matches.count == 1 ? matches[0] : nil
    }

    /// Reads every profile of `browsers` from their files under `home`.
    /// Files that can't be read (absent, or blocked by macOS) contribute nothing.
    public static func load(browsers: [Browser], home: URL = FileManager.default.homeDirectoryForCurrentUser) -> ProfileCatalog {
        ProfileCatalog(profiles: browsers.flatMap { b -> [BrowserProfile] in
            switch b.family {
            case .plain:
                return []   // see addingPlain(installed:)
            case .chromium:
                guard let f = b.profilesFile(home: home), let data = try? Data(contentsOf: f) else { return [] }
                return parse(localStateJSON: data, browser: b.bundleId).profiles
            case .firefox:
                guard let f = b.profilesFile(home: home), let text = try? String(contentsOf: f, encoding: .utf8) else { return [] }
                return parse(profilesINI: text, browser: b.bundleId).profiles
            }
        })
    }

    /// The profiles in a Chromium "Local State" file, in the browser's order.
    public static func parse(localStateJSON data: Data, browser: String = Browser.brave.bundleId) -> ProfileCatalog {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let profile = root["profile"] as? [String: Any],
              let cache = profile["info_cache"] as? [String: Any]
        else { return ProfileCatalog(profiles: []) }
        let order = (profile["profiles_order"] as? [String]) ?? []
        let dirs = order.filter { cache[$0] != nil } + cache.keys.sorted().filter { !order.contains($0) }
        let list: [BrowserProfile] = dirs.compactMap { dir in
            guard BrowserProfile.isValidDirectory(dir), let info = cache[dir] as? [String: Any] else { return nil }
            let name = (info["name"] as? String) ?? dir
            // Chromium stores colors as signed 32-bit ARGB.
            let seed = (info["profile_color_seed"] as? NSNumber)?.int64Value
            let color = seed.map { UInt32(truncatingIfNeeded: $0) & 0xFFFFFF }
            return BrowserProfile(browser: browser, directory: dir, name: name, color: color)
        }
        return ProfileCatalog(profiles: list)
    }

    /// Each Chromium profile's signed-in account (`user_name` in Local State,
    /// an email), by profile folder. Sync finds a rule's profile on another
    /// Mac by this first, then by name (docs/sync.md). Empty for a profile
    /// not signed in.
    public static func accounts(localStateJSON data: Data) -> [String: String] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let cache = (root["profile"] as? [String: Any])?["info_cache"] as? [String: Any] else { return [:] }
        var out: [String: String] = [:]
        for (dir, v) in cache {
            if let u = (v as? [String: Any])?["user_name"] as? String, !u.isEmpty { out[dir] = u }
        }
        return out
    }

    /// The profile folder on this Mac for a profile another Mac named
    /// `identity`: the one signed in to the same account, else the one with
    /// the same name, else nil.
    public static func resolve(_ identity: ProfileIdentity, profiles: [BrowserProfile], accounts: [String: String]) -> String? {
        if let a = identity.account, let dir = profiles.first(where: { accounts[$0.directory] == a })?.directory { return dir }
        if let n = identity.name, let dir = profiles.first(where: { $0.name == n })?.directory { return dir }
        return nil
    }

    /// Where a synced rule's profile is on this Mac. Only Chromium browsers
    /// keep profiles in Local State to match by account or name; any other
    /// browser (Safari, Firefox and its relatives, an unknown one) and a
    /// Chromium browser whose Local State can't be read keep the folder as it
    /// is. A folder whose own profile matches the identity is kept before any
    /// other, so two profiles with one name don't swap. With no account and
    /// no name, the same folder is the profile. nil: this Mac has no such
    /// profile.
    public static func resolveSynced(browser: Browser?, directory: String, identity: ProfileIdentity, localState: Data?) -> String? {
        guard let browser, browser.family == .chromium, let localState else { return directory }
        let profiles = parse(localStateJSON: localState, browser: browser.bundleId).profiles
        let accounts = accounts(localStateJSON: localState)
        if let own = profiles.first(where: { $0.directory == directory }) {
            // A Mac that couldn't name the profile (its browser wasn't
            // installed, or its Local State unreadable) sends neither: the
            // folder is all there is to match, so the same folder here is it.
            if identity.account == nil, identity.name == nil { return directory }
            if let a = identity.account, accounts[directory] == a { return directory }
            if identity.account == nil, accounts[directory] == nil, let n = identity.name, own.name == n { return directory }
        }
        return resolve(identity, profiles: profiles, accounts: accounts)
    }

    /// The color a Chromium browser paints a profile's window frame with
    /// (`profile_highlight_color` in Local State, signed 32-bit ARGB), as RGB.
    public static func frameColor(localStateJSON data: Data, directory: String) -> UInt32? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let info = ((root["profile"] as? [String: Any])?["info_cache"] as? [String: Any])?[directory] as? [String: Any],
              let n = (info["profile_highlight_color"] as? NSNumber)?.int64Value else { return nil }
        return UInt32(truncatingIfNeeded: n) & 0xFFFFFF
    }

    /// The color a profile with a custom color theme ("Customize Chrome" ›
    /// a color) paints its frame with, from that profile's Preferences, as RGB.
    /// `readsUserColor` (a browser that `colorsByUserColor`, Dia) also takes a
    /// user color theme's color (`user_color_theme_id`, `browser.theme.user_color2`).
    /// Chrome uses the same theme, but there `user_color2` is the seed Chrome
    /// makes a palette from, not its frame (a "Claude" profile here: seed
    /// #FF8000, frame #2F1B0C in Local State), so Chrome keeps the frame color.
    /// nil for other themes; `frameColor(localStateJSON:)` covers those.
    public static func themeColor(preferencesJSON data: Data, readsUserColor: Bool = false) -> UInt32? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        func number(_ path: [String]) -> Int64? {
            var node: Any? = root
            for key in path { node = (node as? [String: Any])?[key] }
            return (node as? NSNumber)?.int64Value
        }
        let n: Int64?
        switch ((root["extensions"] as? [String: Any])?["theme"] as? [String: Any])?["id"] as? String {
        case "autogenerated_theme_id": n = number(["autogenerated", "theme", "color"])
        case "user_color_theme_id": n = readsUserColor ? number(["browser", "theme", "user_color2"]) : nil
        default: n = nil
        }
        return n.map { UInt32(truncatingIfNeeded: $0) & 0xFFFFFF }
    }

    /// The color for a profile's sidebar, or nil for the standard look: a
    /// custom color theme's own color first (it is what the frame shows), else
    /// the frame color the browser records in Local State. A browser that
    /// `colorsByUserColor` records none there, so it gets its user color or nil.
    public static func profileColor(_ browser: Browser, preferencesJSON: Data?, localStateJSON: Data?, directory: String) -> UInt32? {
        let theme = preferencesJSON.flatMap { themeColor(preferencesJSON: $0, readsUserColor: browser.colorsByUserColor) }
        if browser.colorsByUserColor { return theme }
        return theme ?? localStateJSON.flatMap { frameColor(localStateJSON: $0, directory: directory) }
    }

    /// The profiles in a Firefox profiles.ini: each [ProfileN] section's Name.
    public static func parse(profilesINI text: String, browser: String) -> ProfileCatalog {
        var list: [BrowserProfile] = []
        var inProfile = false
        func flush(_ name: String?) {
            if let name, BrowserProfile.isValid(directory: name, family: .firefox), !list.contains(where: { $0.directory == name }) {
                list.append(BrowserProfile(browser: browser, directory: name, name: name, color: nil))
            }
        }
        var name: String?
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("[") {
                if inProfile { flush(name) }
                inProfile = line.wholeMatch(of: #/\[Profile[0-9]+\]/#) != nil
                name = nil
            } else if inProfile, line.hasPrefix("Name=") {
                name = String(line.dropFirst(5))
            }
        }
        if inProfile { flush(name) }
        return ProfileCatalog(profiles: list)
    }
}
