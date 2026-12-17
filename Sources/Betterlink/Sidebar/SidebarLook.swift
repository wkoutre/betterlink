import BetterlinkCore
import Foundation
import TabSyncCore

/// What one window's sidebar shows: that window's tabs, or why there are none.
/// Worked out per window from the tab sync (SidebarController) and handed to
/// the view only when it differs, so a change in another window redraws nothing
/// here.
enum SidebarLook: Equatable {
    case window(Match)
    /// The browser is connected, but this window isn't one the extension
    /// reports (Incognito without permission, a profile without it).
    case unseen
    /// Connected, with the first list of tabs still on its way, or which
    /// window this is being settled (a moment).
    case connecting
    /// A copy of the extension that could be this window's has said hello
    /// and sent no tabs. `profile`: its browser profile's name, when known;
    /// `stall`: the browser call it has waited on longer than the
    /// extension's `STALL_MS` (0.7), when it said. Dia left such a sidebar
    /// blank, its ⚙ greyed, for as long as the browser never answered
    /// (MAC-MINI-24's "Uniswap" profile, Dec 11 to 17).
    case waitingForTabs(profile: String?, stall: BrowserCall?)
    case notConnected
    /// A window showing a browser profile with no copy of the extension, as
    /// its title says for certain (Dia, which shows all its profiles in one
    /// window: `WindowPairing.profileWithoutExtension`). `profile` is its name.
    case missingExtension(profile: String)
    /// A Dia window showing a Space whose tabs no connected copy of the
    /// extension holds (`WindowPairing.showsNobodysSpace`): the profile it
    /// runs on has none. Dia doesn't say which profile that is.
    case spaceWithoutExtension(space: String)

    var match: Match? {
        if case .window(let m) = self { return m }
        return nil
    }

    /// A browser profile, as the sidebar shows it.
    struct Profile: Equatable {
        var ref: ProfileRef
        var name: String
        /// The color the browser paints this profile's window frame, when it has one.
        var color: UInt32?
    }

    struct Match: Equatable {
        /// The browser profile's session, as of when this window last changed:
        /// its other windows' tabs may be older.
        var session: BrowserSession
        var window: TabStore.WindowEntry?
        /// The window's Browser Profile, once known.
        var profile: Profile?
        /// The tabs that profile's saved links hold.
        var holds = LinkHolds()
        /// Which tab each saved link stands for in this window (`resolving`).
        var links = LinkResolution()
        var byId: [Int: BrowserTab] = [:]

        var incognito: Bool { window?.window.incognito ?? false }

        func tab(for link: SavedLink) -> BrowserTab? { links.tab(for: link.id).flatMap { byId[$0] } }

        /// What a click on a saved link does from this window's sidebar.
        enum Open: Equatable {
            /// Its tab in this window.
            case switchTo(BrowserTab)
            /// It has none here: a new tab in this window.
            case openHere(windowId: Int?)
        }

        /// A click acts in the window whose sidebar was clicked: its tab
        /// here, else a new one here. Never the link's tab in another window
        /// of the profile, which stays where it is (Nick, 2026-12-07: a
        /// Favorite clicked in a second window brought the first forward).
        func open(_ link: SavedLink) -> Open {
            tab(for: link).map(Open.switchTo) ?? .openHere(windowId: window?.id)
        }

        /// The saved links whose tab is the window's active one: what a closed
        /// folder still shows (`SidebarRows.peek`).
        var activeLinks: Set<UUID> { Set(links.tabs.compactMap { byId[$0.value]?.active == true ? $0.key : nil }) }

        /// This match with its saved links resolved against the window's tabs.
        func resolving(_ p: SidebarProfile?) -> Match {
            var m = self
            let open = window?.tabs ?? []
            m.byId = Dictionary(open.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            if let p {
                m.links = LinkResolution(links: p.allLinks, tabs: open.map { OpenTab(id: $0.id, url: $0.url) }, holds: holds)
            }
            return m
        }

        /// Only what the sidebar shows or acts on. The session's other windows
        /// and timings, and where this window is or whether it has the focus,
        /// redraw nothing.
        static func == (a: Match, b: Match) -> Bool {
            a.session.id == b.session.id && a.session.ops == b.session.ops && a.session.browser == b.session.browser
                && a.session.instance == b.session.instance && a.window?.id == b.window?.id
                && a.window?.window.incognito == b.window?.window.incognito && a.window?.tabs == b.window?.tabs && a.window?.groups == b.window?.groups
                && a.profile == b.profile && a.holds == b.holds
        }
    }

    /// `new` is this look with only some tabs' titles changed: the same tabs
    /// in the same order, and everything else the same. A sidebar hands such
    /// a change to the rows' titles alone (`SidebarInstance.show`).
    func differsOnlyInTitles(from new: SidebarLook) -> Bool {
        guard case .window(let old) = self, case .window(var titled) = new,
              let before = old.window?.tabs, var entry = titled.window, entry.tabs.count == before.count else { return false }
        entry.tabs = zip(entry.tabs, before).map { t, was in
            var t = t
            t.title = was.title
            return t
        }
        titled.window = entry
        return titled == old
    }

    /// What a window of browser profile `profile` shows: that profile, or a
    /// Dia Space running on its data, as its title says
    /// (`WindowPairing.spaceName`). A Space is a target of its own for a
    /// Sidebar Profile (`ProfileRef.space`), with the profile's color.
    /// `diaSpace`: the Space Dia's AppleScript says the window shows
    /// (`DiaSpaceReader`), which beats its title, often stale after a switch.
    static func shown(_ profile: Profile, title: String, app: String, entry: TabStore.WindowEntry?,
                      browserProfiles: [String: Set<String>], diaSpace: String? = nil) -> Profile {
        let names = browserProfiles[profile.ref.browser] ?? []
        let tab = entry?.tabs.first { $0.active }?.title ?? ""
        let space = diaSpace.map { names.isEmpty || names.contains($0) ? nil : $0 }
            ?? WindowPairing.spaceName(title, app: app, browserProfiles: names, tab: tab)
        guard let space else { return profile }
        return Profile(ref: profile.ref.space(space), name: space, color: profile.color)
    }

    /// The look for a window of process `pid` (of the browser named `app`)
    /// that `found` says is this browser window.
    @MainActor
    static func make(_ found: WindowPairing.Found, pid: Int, app: String, title: String = "", diaSpace: String? = nil, sessions: [BrowserSession],
                     profiles: [String: Profile], browserProfiles: [String: Set<String>] = [:], ledger: HoldLedger,
                     showsNobodysSpace: (Set<String>) -> Bool = { _ in false }) -> SidebarLook {
        let candidates = WindowPairing.candidates(pid: pid, app: app, in: sessions)
        switch found {
        case .window(let hit):
            guard let s = candidates.first(where: { $0.id == hit.session }) else { return .unseen }
            let entry = s.store.entry(hit.windowId)
            return .window(Match(session: s, window: entry,
                                 profile: s.instance.flatMap { profiles[$0] }.map { shown($0, title: title, app: app, entry: entry, browserProfiles: browserProfiles, diaSpace: diaSpace) },
                                 holds: ledger.holds(for: SidebarHoldsModel.key(s))))
        case .notConnected:
            return .notConnected
        case .waiting:
            return .connecting
        case .unseen:
            let named = candidates.map { s in s.instance.flatMap { profiles[$0]?.name } }
            // Every profile the browser has, to tell a Dia Space from a profile.
            let all = candidates.compactMap { s in s.instance.flatMap { profiles[$0] }.flatMap { browserProfiles[$0.ref.browser] } }.first ?? []
            if let p = WindowPairing.profileWithoutExtension(title: title, app: app, sessionProfiles: named, browserProfiles: all) {
                return .missingExtension(profile: p)
            }
            if let space = WindowPairing.spaceName(title, app: app, browserProfiles: all), showsNobodysSpace(all),
               candidates.allSatisfy(\.store.hasSnapshot) {
                return .spaceWithoutExtension(space: space)
            }
            // A copy still sending its first tabs could be this window's,
            // unless the title names another profile than that copy's: in Dia
            // a copy that never sends them (frozen) left every other
            // profile's sidebar waiting with its cog greyed.
            let shown = WindowPairing.titleProfile(title, app: app, names: named.compactMap { $0 })
            let silent = zip(candidates, named).filter { s, name in
                !s.store.hasSnapshot && (shown == nil || name == nil || name == shown)
            }
            guard !silent.isEmpty else { return .unseen }
            // The one the title names, else the one that has waited longest
            // on its browser: what the sidebar says it waits for.
            let first = silent.first { $0.1 != nil && $0.1 == shown }
                ?? silent.filter { $0.0.stall != nil }.min { $0.0.stall!.since < $1.0.stall!.since } ?? silent[0]
            return .waitingForTabs(profile: first.1, stall: first.0.stall)
        }
    }
}

/// What one window's sidebar shows of the library (SidebarLibraryModel): the
/// Sidebar Profile its window's browser profile shows, and every profile's
/// name for the header's menu. Worked out per window when the library or the
/// window's look changes, and handed to the view only when it differs, so an
/// edit to another Sidebar Profile (in another window's sidebar, from the
/// command or from another Mac) redraws nothing here (#50).
struct SidebarShelf: Equatable {
    struct Name: Equatable, Identifiable {
        var id: UUID
        var name: String
    }

    var profile: SidebarProfile?
    var names: [Name] = []
    /// Goes up when the profile changes apart from which folders are open,
    /// or another profile is shown. A row is drawn again only when what it
    /// shows changes, and its menus and drop places come from the rest of the
    /// profile: comparing this stands for that.
    var shape = 0
    /// Goes up when the profile's saved links (which, and their addresses)
    /// change, or another profile is shown: what the links are resolved
    /// against the window's tabs with (`SidebarInstance.resolved()`).
    var links = 0

    /// This shelf after `library` changed or the window's browser profile is
    /// now `ref`. A browser profile linked to no Sidebar Profile shows
    /// `SidebarProfile.noProfile`: its tabs, and nothing saved.
    func next(_ library: SidebarLibrary, ref: ProfileRef?) -> SidebarShelf {
        var s = self
        let p = library.profile(for: ref) ?? (library.profiles.isEmpty ? nil : SidebarProfile.noProfile)
        let names = library.profiles.map { Name(id: $0.id, name: $0.name) }
        if names != s.names { s.names = names }
        guard p != profile else { return s }
        if let p, let was = profile, p.id == was.id {
            if !p.sameApartFromOpenFolders(as: was) { s.shape += 1 }
            if Self.linkKeys(p) != Self.linkKeys(was) { s.links += 1 }
        } else {
            s.shape += 1
            s.links += 1
        }
        s.profile = p
        return s
    }

    private struct LinkKey: Equatable { var id: UUID; var url: String }
    private static func linkKeys(_ p: SidebarProfile) -> [LinkKey] {
        p.allLinks.map { LinkKey(id: $0.id, url: $0.url) }
    }
}
