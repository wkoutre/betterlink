import Foundation

/// What betterlink Pro adds on top of Standard. Pro never gates anything
/// that decides where a link goes: routing, Link Rules, modifier keys,
/// config.ts, Sync and the CLI are Standard, so an expired license can never
/// break someone's default browser.
public enum ProFeature: String, CaseIterable, Sendable {
    /// A fourth Sidebar Profile and beyond. Standard has three.
    case moreSidebarProfiles
    /// A Sidebar Profile's own color, opacity and blur. Standard keeps the
    /// color betterlink reads from the browser profile.
    case profileThemes
    /// ⌘1 to ⌘9 (or other keys) visiting the sidebar's Favorites.
    case favoriteShortcuts
    /// "Switch to a tab that has the link".
    case switchToOpenTab

    public var title: String {
        switch self {
        case .moreSidebarProfiles: return "More than \(ProLicense.standardSidebarProfiles) Sidebar Profiles"
        case .profileThemes: return "Sidebar Profile themes"
        case .favoriteShortcuts: return "Favorites shortcuts"
        case .switchToOpenTab: return "Switch to a tab that has the link"
        }
    }
}

/// A license key Polar issued and this Mac activated.
public struct ProLicenseRecord: Codable, Equatable, Sendable {
    public var key: String
    /// Polar's id for this Mac's activation, needed to validate and to free
    /// the slot again (deactivate).
    public var activationID: String
    public var email: String?
    /// When Polar last said the key is good.
    public var validatedAt: Date

    public init(key: String, activationID: String, email: String?, validatedAt: Date) {
        self.key = key; self.activationID = activationID; self.email = email; self.validatedAt = validatedAt
    }

    /// The key with all but its last group hidden, for the window and the CLI.
    public var shownKey: String {
        let tail = key.split(separator: "-").last.map(String.init) ?? ""
        return tail.count >= 4 && tail.count < key.count ? "…-" + tail.suffix(4) : "…" + key.suffix(4)
    }
}

/// What this Mac remembers about Pro. Per Mac and never synced: the trial is
/// one Mac's, and a license is activated on each Mac it is used on.
public struct ProState: Codable, Equatable, Sendable {
    /// When this Mac first ran a betterlink that knows about Pro; the trial
    /// counts from here.
    public var firstSeen: Date?
    /// Installed before Pro existed: Pro for life on this Mac.
    public var founding = false
    public var license: ProLicenseRecord?

    public init(firstSeen: Date? = nil, founding: Bool = false, license: ProLicenseRecord? = nil) {
        self.firstSeen = firstSeen; self.founding = founding; self.license = license
    }
}

/// Where this copy of betterlink came from, which decides whether Pro needs a
/// license. Read from the app itself, so a copy stays what it is through
/// updates: each release edition has its own update feed.
public enum ProEdition: Equatable, Sendable {
    /// Built from source (`make install`): Pro is on.
    case source
    /// The release on GitHub, which Homebrew installs too: Pro is on.
    case included
    /// The download from betterlink.dev: Pro needs a license after the trial.
    case website

    /// The Info.plist key only the betterlink.dev download has
    /// (scripts/release.sh adds it).
    public static let needsLicenseKey = "BetterlinkNeedsLicense"

    public init(info: [String: Any]) {
        // Only a release carries the update key; `make install` empties it.
        guard let key = info["SUPublicEDKey"] as? String, Data(base64Encoded: key)?.count == 32 else { self = .source; return }
        self = info[Self.needsLicenseKey] as? Bool == true ? .website : .included
    }

    public static var current: ProEdition { ProEdition(info: Bundle.main.infoDictionary ?? [:]) }
}

/// Who can use Pro on this Mac, and why.
public enum ProAccess: Equatable, Sendable {
    /// Built from source (`make install`): everything is unlocked.
    case sourceBuild
    /// Installed with Homebrew or from GitHub Releases: everything is unlocked.
    case included
    /// betterlink was on this Mac before Pro existed.
    case founding
    case licensed(email: String?)
    /// Days left in the 14-day trial, at least 1.
    case trial(daysLeft: Int)
    case standard

    public var isPro: Bool { self != .standard }

    /// One line for the window, the menu and the CLI.
    public var summary: String {
        switch self {
        case .sourceBuild: return "Pro (built from source)"
        case .included: return "Pro, included"
        case .founding: return "Pro, free for life (founding user)"
        case .licensed(let email): return email.map { "Pro, licensed to \($0)" } ?? "Pro, licensed"
        case .trial(let days): return days == 1 ? "Pro trial, 1 day left" : "Pro trial, \(days) days left"
        case .standard: return "Standard"
        }
    }

    /// The word the CLI prints for scripts.
    public var kind: String {
        switch self {
        case .sourceBuild: return "source"
        case .included: return "included"
        case .founding: return "founding"
        case .licensed: return "licensed"
        case .trial: return "trial"
        case .standard: return "standard"
        }
    }
}

public enum ProLicense {
    public static let trialDays = 14
    public static let standardSidebarProfiles = 3
    /// How often a license is checked with Polar again (a yearly plan that
    /// lapses is revoked there).
    public static let revalidateAfter: TimeInterval = 7 * 86_400
    /// How long a license keeps working while Polar can't be reached. Only
    /// Polar saying the key is no good ends a license; no network never does
    /// until this runs out.
    public static let offlineGrace: TimeInterval = 30 * 86_400

    public static let buyURL = URL(string: "https://betterlink.dev/pricing")!

    // MARK: First run

    /// Notes the first run of a betterlink that knows about Pro. If betterlink
    /// was already set up on this Mac (its settings folder has rules.json or
    /// sidebar.json, or a settings folder was chosen), this Mac is a
    /// founding user and keeps Pro for life. Call it before anything writes
    /// settings. Returns the state, changed or not.
    public static func noteFirstRun(_ state: ProState, now: Date, settingsExisted: Bool) -> ProState {
        guard state.firstSeen == nil else { return state }
        var s = state
        s.firstSeen = now
        if settingsExisted { s.founding = true }
        return s
    }

    /// Whether betterlink was set up here before: what `noteFirstRun` needs.
    public static func settingsExist(in folder: SettingsFolder, chosenFolder: Bool, fileManager: FileManager = .default) -> Bool {
        if chosenFolder { return true }
        return [folder.rulesFile, folder.directory.appendingPathComponent("sidebar.json")]
            .contains { fileManager.fileExists(atPath: $0.path) }
    }

    // MARK: Access

    public static func access(_ state: ProState, now: Date, edition: ProEdition) -> ProAccess {
        switch edition {
        case .source: return .sourceBuild
        case .included: return .included
        case .website: break
        }
        if state.founding { return .founding }
        if let l = state.license, now.timeIntervalSince(l.validatedAt) <= offlineGrace { return .licensed(email: l.email) }
        let start = state.firstSeen ?? now
        let used = max(0, now.timeIntervalSince(start))
        let left = Double(trialDays) - used / 86_400
        if left > 0 { return .trial(daysLeft: Int(left.rounded(.up))) }
        return .standard
    }

    /// Whether the license should be checked with Polar again now.
    public static func needsValidation(_ state: ProState, now: Date) -> Bool {
        guard let l = state.license else { return false }
        return now.timeIntervalSince(l.validatedAt) >= revalidateAfter
    }

    // MARK: Gates

    /// Whether another Sidebar Profile can be added when there are `count`.
    public static func canAddSidebarProfile(count: Int, access: ProAccess) -> Bool {
        access.isPro || count < standardSidebarProfiles
    }

    /// Sidebar Profiles past the third, in library order, can't be changed
    /// without Pro. They keep working and stay as they are; nothing is lost.
    public static func isLocked(profileAt index: Int, access: ProAccess) -> Bool {
        !access.isPro && index >= standardSidebarProfiles
    }

    /// Why a change to the Sidebar Profiles needs Pro, or nil when it
    /// doesn't. Made by a person (the window or the CLI), never by Sync,
    /// which applies what a Pro Mac changed as it always has.
    ///
    /// Without Pro: no Sidebar Profile past the third can be added (an
    /// import may, `allowingNewProfiles`, and may refill those it made), the ones past the third keep what
    /// they hold but can't be renamed or edited (a delete is fine), and no
    /// profile already there can be given a theme other than the standard
    /// one. A profile that comes with a theme keeps it on file: importing
    /// from Arc is free, a Space's color included, and so is undoing a
    /// delete. It is drawn only with Pro (`theme(of:access:trying:)`). Which
    /// browser profiles show a Sidebar Profile, its folders' icons and which
    /// folders are open stay free on all of them.
    public static func editProblem(before: SidebarLibrary, after: SidebarLibrary, access: ProAccess,
                                   allowingNewProfiles: Bool = false) -> String? {
        guard !access.isPro else { return nil }
        let old = Dictionary(before.profiles.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let added = after.profiles.filter { old[$0.id] == nil }
        if !allowingNewProfiles, !added.isEmpty, after.profiles.count > standardSidebarProfiles {
            return refusal(.moreSidebarProfiles)
        }
        for p in after.profiles {
            guard let was = old[p.id] else { continue }
            let theme = p.theme ?? .standard
            if theme != .standard, theme != (was.theme ?? .standard) { return refusal(.profileThemes) }
        }
        for (i, p) in before.profiles.enumerated() where !allowingNewProfiles && isLocked(profileAt: i, access: access) {
            guard let now = after.profiles.first(where: { $0.id == p.id }) else { continue }
            if Content(p) != Content(now) { return refusal(.moreSidebarProfiles) }
        }
        return nil
    }

    /// What a person edits in a Sidebar Profile, leaving out what betterlink
    /// keeps up to date by itself (site icons, folder icons, open folders)
    /// and which browser profiles show it.
    struct Content: Equatable {
        struct Entry: Equatable { var id: UUID; var name: String; var url: String?; var depth: Int }
        var name: String
        var favorites: [Entry]
        var items: [Entry]

        init(_ p: SidebarProfile) {
            name = p.name
            favorites = p.favorites.map { Entry(id: $0.id, name: $0.title, url: $0.url, depth: 0) }
            var out: [Entry] = []
            func walk(_ items: [SidebarItem], _ depth: Int) {
                for item in items {
                    switch item {
                    case .folder(let f):
                        out.append(Entry(id: f.id, name: f.name, url: nil, depth: depth))
                        walk(f.items, depth + 1)
                    case .link(let l):
                        out.append(Entry(id: l.id, name: l.title, url: l.url, depth: depth))
                    }
                }
            }
            walk(p.items, 0)
            items = out
        }
    }

    /// The theme a sidebar is drawn with: its own with Pro, else the
    /// standard one (the browser profile's color).
    public static func theme(of profile: SidebarProfile, access: ProAccess, trying draft: SidebarTheme? = nil) -> SidebarTheme {
        access.isPro ? draft ?? profile.look : .standard
    }

    /// What a refused Pro action says, in the window and the CLI.
    public static func refusal(_ feature: ProFeature) -> String {
        "\(feature.title) is part of betterlink Pro. Start the trial, or buy a license at \(buyURL.absoluteString) and run `betterlink license activate <key>`."
    }

    // MARK: Storage

    public static let defaultsKey = "proState"

    public static func load(_ defaults: UserDefaults) -> ProState {
        guard let data = defaults.data(forKey: defaultsKey),
              let s = try? JSONDecoder().decode(ProState.self, from: data) else { return ProState() }
        return s
    }

    public static func save(_ state: ProState, in defaults: UserDefaults) {
        if let data = try? JSONEncoder().encode(state) { defaults.set(data, forKey: defaultsKey) }
    }

    /// The same per-Mac domain as the other per-Mac settings
    /// (`MenuBarIcon.defaults`), so `BETTERLINK_HOME` keeps tests apart.
    public static func defaults(environment: [String: String] = ProcessInfo.processInfo.environment) -> UserDefaults {
        MenuBarIcon.defaults(environment: environment)
    }

    /// This Mac's access right now: the one call the app and the CLI make.
    public static func current(info: [String: Any] = Bundle.main.infoDictionary ?? [:],
                               environment: [String: String] = ProcessInfo.processInfo.environment,
                               now: Date = Date()) -> ProAccess {
        access(load(defaults(environment: environment)), now: now, edition: ProEdition(info: info))
    }
}
