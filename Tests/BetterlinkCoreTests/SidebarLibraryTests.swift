import Foundation
import Testing
@testable import BetterlinkCore

struct SidebarLibraryTests {
    let chromeDefault = ProfileRef(browser: "com.google.Chrome", directory: "Default")
    let chromeClaude = ProfileRef(browser: "com.google.Chrome", directory: "Profile 1")

    /// Nick (2026-12-12): a browser profile linked to no Sidebar Profile
    /// shows none. On MAC-MINI-24 a Sidebar Profile synced in ("Uniswap",
    /// linked to nothing there, as sync leaves links per Mac) became the one
    /// every unlinked Dia profile showed.
    @Test func aBrowserProfileLinkedToNoneShowsNone() {
        let work = SidebarProfile(name: "Work", browserProfiles: [chromeClaude])
        let synced = SidebarProfile(name: "Synced")
        let lib = SidebarLibrary(profiles: [work, synced])
        #expect(lib.profile(for: chromeClaude)?.name == "Work")
        #expect(lib.profile(for: chromeDefault) == nil)
        #expect(lib.profile(for: nil) == nil)
        #expect(SidebarLibrary(profiles: [work]).profile(for: chromeDefault) == nil, "linked elsewhere: not this one")
    }

    /// Nick (2026-12-16): a Sidebar Profile is never linked to a browser
    /// profile automatically. Even the library's only one, linked to
    /// nothing, as a new install's "Primary" is, shows nowhere until it is
    /// chosen; and a window whose browser profile isn't known shows none.
    @Test func theOnlySidebarProfileShowsNowhereUntilChosen() {
        var lib = SidebarLibrary.starter
        #expect(lib.profile(for: chromeDefault) == nil)
        #expect(lib.profile(for: nil) == nil)
        lib.link(chromeDefault, to: lib.profiles[0].id)
        #expect(lib.profile(for: chromeDefault)?.name == "Primary")
        #expect(lib.profile(for: chromeClaude) == nil, "chosen for one browser profile: not for the others")
        #expect(lib.profile(for: nil) == nil)
    }

    /// Adding a Sidebar Profile (made, synced in, imported) links nothing:
    /// before, the one that showed everywhere was linked to every browser
    /// profile on this Mac when a second arrived (keepingShown, removed).
    @Test func aSecondSidebarProfileLinksNothing() {
        var lib = SidebarLibrary.starter
        lib.addProfile(named: "Work")
        #expect(lib.profiles.allSatisfy { $0.browserProfiles.isEmpty })
        #expect(lib.profile(for: chromeDefault) == nil)
        // Made from a window's cog: shown for that window's browser profile, which the person chose.
        lib.addProfile(named: "Job", showingFor: chromeClaude)
        #expect(lib.profile(for: chromeClaude)?.name == "Job")
        #expect(lib.profile(for: chromeDefault) == nil)
        #expect(lib.profiles.filter { !$0.browserProfiles.isEmpty }.map(\.name) == ["Job"])
    }

    /// `tabs save` with no profile named: the one the tabs' sidebar shows;
    /// tabs whose sidebars show different profiles, or none, name none.
    @Test func theProfileSeveralTabsSidebarsShow() {
        let work = SidebarProfile(name: "Work", browserProfiles: [chromeClaude])
        let other = SidebarProfile(name: "Other")
        let lib = SidebarLibrary(profiles: [work, other])
        #expect(lib.shownProfile(for: [nil]) == nil, "a profile that can't be told shows none")
        #expect(lib.shownProfile(for: [chromeDefault]) == nil)
        #expect(lib.shownProfile(for: [chromeClaude, chromeClaude]) == work.id)
        #expect(lib.shownProfile(for: [chromeClaude, chromeDefault]) == nil, "one shows Work, one none: ask")
        #expect(lib.shownProfile(for: []) == nil)
        #expect(SidebarLibrary.starter.shownProfile(for: [nil, chromeDefault]) == nil, "the starter, chosen nowhere, shows nowhere")
    }

    /// A Dia Space on a profile's data is a target of its own: linking it
    /// leaves the profile alone, and the other way round.
    @Test func aDiaSpaceIsATargetOfItsOwn() {
        let dia = ProfileRef(browser: "company.thebrowser.dia", directory: "Default")
        let pod = dia.space("Montclair Pod")
        #expect(pod.directory == "Default#Montclair Pod")
        #expect(pod.spaceName == "Montclair Pod" && pod.profileDirectory == "Default")
        #expect(dia.spaceName == nil && dia.profileDirectory == "Default")
        #expect(pod.space("Other") == dia.space("Other"), "a Space of a Space is a Space of the profile")
        let primary = SidebarProfile(name: "Primary"), work = SidebarProfile(name: "Pod")
        var lib = SidebarLibrary(profiles: [primary, work])
        lib.link(dia, to: primary.id)
        #expect(lib.profile(for: dia)?.name == "Primary")
        #expect(lib.profile(for: pod) == nil, "the Space shows nothing until it is chosen for it")
        lib.link(pod, to: work.id)
        #expect(lib.profile(for: pod)?.name == "Pod")
        #expect(lib.profile(for: dia)?.name == "Primary")
        lib.unlink(pod)
        #expect(lib.profile(for: pod) == nil && lib.profile(for: dia)?.name == "Primary")
        // Only Dia has Spaces: a "#" in another browser's profile is just its name.
        let firefox = ProfileRef(browser: "org.mozilla.firefox", directory: "Work#2")
        #expect(firefox.spaceName == nil && firefox.profileDirectory == "Work#2")
        // Round trip through the stored form (rules and UserDefaults).
        #expect(ProfileRef(stored: pod.stored) == pod)
    }

    /// What a sidebar shows for a browser profile linked to none is in no
    /// library, so a save aimed at it changes nothing.
    @Test func theNoProfileStandInSavesNothing() {
        var lib = SidebarLibrary.starter
        let before = lib
        lib.update(SidebarProfile.noProfile.id) { $0.addFavorite(SavedLink(title: "A", url: "https://a.example/")) }
        #expect(lib == before)
        #expect(SidebarProfile.noProfile.isNoProfile && !before.profiles[0].isNoProfile)
    }

    /// The ⚙'s None and `sidebar profiles unassign`.
    @Test func unlinkingShowsNone() {
        var lib = SidebarLibrary(profiles: [SidebarProfile(name: "A", browserProfiles: [chromeClaude]), SidebarProfile(name: "B")])
        lib.unlink(chromeClaude)
        #expect(lib.profile(for: chromeClaude) == nil)
    }

    @Test func linkingABrowserProfileMovesItToThatSidebarProfile() {
        let a = SidebarProfile(name: "A", browserProfiles: [chromeClaude]), b = SidebarProfile(name: "B")
        var lib = SidebarLibrary(profiles: [a, b])
        lib.link(chromeClaude, to: b.id)
        #expect(lib.profile(for: chromeClaude)?.name == "B")
        #expect(lib.profiles[0].browserProfiles.isEmpty)
        lib.removeProfile(a.id)
        lib.removeProfile(b.id)
        #expect(lib.profiles.map(\.name) == ["B"])
    }

    /// Option-click: every folder, at every depth, goes the way the clicked one went.
    @Test func everyFolderOpensOrClosesAtOnce() {
        var p = SidebarProfile(name: "P")
        let a = p.addFolder("A"), b = p.addFolder("B")
        let inner = p.addFolder("Inner", in: a)
        p.toggleExpanded(b)
        func states() -> [Bool] {
            [a, b, inner].map { id in
                if case .folder(let f)? = SidebarProfile.find(id, in: p.items) { return f.expanded }
                return false
            }
        }
        p.setAllExpanded(false)
        #expect(states() == [false, false, false])
        p.setAllExpanded(true)
        #expect(states() == [true, true, true])
        let before = p
        p.setAllExpanded(true) // already open: nothing changes
        #expect(p == before)
    }

    @Test func foldersNestAndLinksLandWhereTheyAreDropped() {
        var p = SidebarProfile(name: "Primary")
        let travel = p.addFolder("Travel")
        let flights = p.addFolder("Flights", in: travel)
        p.addLink(SavedLink(title: "Airline", url: "https://air.example/"), in: flights)
        p.addLink(SavedLink(title: "Top", url: "https://top.example/"))
        guard case .folder(let t) = p.items[0], case .folder(let f) = t.items[0] else { Issue.record("no folders"); return }
        #expect(f.name == "Flights")
        #expect(f.items.count == 1)
        #expect(p.allLinks.map(\.title) == ["Airline", "Top"])
    }

    @Test func renameRemoveAndCollapse() {
        var p = SidebarProfile(name: "Primary")
        let a = p.addFolder("A")
        p.rename(a, to: "  Shopping ")
        p.toggleExpanded(a)
        guard case .folder(let f) = p.items[0] else { Issue.record("no folder"); return }
        #expect(f.name == "Shopping")
        #expect(!f.expanded)
        p.rename(a, to: "   ")
        if case .folder(let f2) = p.items[0] { #expect(f2.name == "Shopping") }
        p.remove(a)
        #expect(p.items.isEmpty)
    }

    @Test func aFolderNeverMovesIntoItself() {
        var p = SidebarProfile(name: "Primary")
        let outer = p.addFolder("Outer")
        let inner = p.addFolder("Inner", in: outer)
        p.move(outer, into: inner)
        p.move(outer, into: outer)
        #expect(p.items.count == 1 && p.items[0].id == outer)
        p.move(inner, into: nil)
        #expect(p.items.map(\.id) == [outer, inner])
    }

    /// Review F1: an id that isn't a folder (deleted by a sync, or a link's id)
    /// must never lose the item being moved or saved.
    @Test func nothingIsLostIntoAFolderThatIsntThere() {
        var p = SidebarProfile(name: "Primary")
        let link = SavedLink(title: "Keep", url: "https://keep.example/")
        p.addLink(link)
        p.move(link.id, into: UUID()) // a folder that no longer exists
        #expect(p.allLinks.map(\.title) == ["Keep"])
        let other = SavedLink(title: "Other", url: "https://other.example/")
        p.addLink(other)
        p.move(link.id, into: other.id) // a link, not a folder
        #expect(p.allLinks.count == 2)
        p.addLink(SavedLink(title: "Saved", url: "https://saved.example/"), in: UUID())
        #expect(p.allLinks.map(\.title).contains("Saved")) // lands at the top level instead
    }

    @Test func favoritesDoNotRepeat() {
        var p = SidebarProfile(name: "Primary")
        p.addFavorite(SavedLink(title: "Mail", url: "https://mail.example/"))
        p.addFavorite(SavedLink(title: "Mail again", url: "https://MAIL.example"))
        #expect(p.favorites.count == 1)
    }

    @Test func aSavedLinkMatchesItsOpenTabDespiteFragmentsAndSlashes() {
        #expect(SavedLink.same("https://Example.com/docs/", "https://example.com/docs#intro"))
        #expect(SavedLink.same("https://example.com", "https://example.com/"))
        #expect(!SavedLink.same("https://example.com/a", "https://example.com/b"))
        #expect(!SavedLink.same("https://example.com/?q=1", "https://example.com/?q=2"))
    }

    @Test func aProfilesFrameColorIsReadFromLocalState() {
        // Values from Chrome on the Mac mini: the "Claude" profile's dark orange frame.
        let json = #"{"profile":{"info_cache":{"Profile 1":{"name":"Claude","profile_highlight_color":-13690100}},"Default":{}}}"#
        #expect(ProfileCatalog.frameColor(localStateJSON: Data(json.utf8), directory: "Profile 1") == 0x2F1B0C)
        #expect(ProfileCatalog.frameColor(localStateJSON: Data(json.utf8), directory: "Default") == nil)
    }

    @Test func aCustomColorThemeIsReadFromPreferences() {
        // The "Your Chrome" profile on the Mac mini: a red custom color.
        let themed = #"{"extensions":{"theme":{"id":"autogenerated_theme_id"}},"autogenerated":{"theme":{"color":-4776932}}}"#
        #expect(ProfileCatalog.themeColor(preferencesJSON: Data(themed.utf8)) == 0xB71C1C)
        let other = #"{"extensions":{"theme":{"id":"user_color_theme_id"}},"autogenerated":{"theme":{"color":-4776932}}}"#
        #expect(ProfileCatalog.themeColor(preferencesJSON: Data(other.utf8)) == nil)
    }

    @Test func diasProfileColorIsReadFromPreferences() {
        // Dia 1.58.2 on MAC-MINI-24, Default ("Primary"): a red profile whose
        // Local State profile_highlight_color is opaque black for every profile.
        let primary = #"{"extensions":{"theme":{"id":"user_color_theme_id"}},"browser":{"theme":{"user_color2":-4106404}}}"#
        #expect(ProfileCatalog.themeColor(preferencesJSON: Data(primary.utf8), readsUserColor: true) == 0xC1575C)
        // Its "Simply Automated" profile (Profile 2): blue.
        let blue = #"{"extensions":{"theme":{"id":"user_color_theme_id"}},"browser":{"theme":{"user_color2":-12941116}}}"#
        #expect(ProfileCatalog.themeColor(preferencesJSON: Data(blue.utf8), readsUserColor: true) == 0x3A88C4)
        // Another theme's id leaves the user color alone.
        let other = #"{"extensions":{"theme":{"id":"some_store_theme"}},"browser":{"theme":{"user_color2":-4106404}}}"#
        #expect(ProfileCatalog.themeColor(preferencesJSON: Data(other.utf8), readsUserColor: true) == nil)
    }

    @Test func chromesUserColorIsASeedSoItsFrameColorWins() throws {
        // Chrome on MAC-MINI-24, "Claude" (Profile 1): a user color theme whose
        // user_color2 is the seed #FF8000; the frame Chrome records is #2F1B0C.
        let prefs = #"{"extensions":{"theme":{"id":"user_color_theme_id"}},"browser":{"theme":{"user_color2":-32768,"color_variant2":1}}}"#
        #expect(ProfileCatalog.themeColor(preferencesJSON: Data(prefs.utf8)) == nil)
        let state = #"{"profile":{"info_cache":{"Profile 1":{"name":"Claude","profile_highlight_color":-13690100}}}}"#
        #expect(ProfileCatalog.frameColor(localStateJSON: Data(state.utf8), directory: "Profile 1") == 0x2F1B0C)
        let chrome = try #require(Browser.known(bundleId: "com.google.Chrome"))
        #expect(ProfileCatalog.profileColor(chrome, preferencesJSON: Data(prefs.utf8), localStateJSON: Data(state.utf8), directory: "Profile 1") == 0x2F1B0C)
    }

    @Test func diaTakesItsUserColorAndNeverLocalStatesBlack() throws {
        // Dia 1.58.2 on MAC-MINI-24: Local State gives every profile -16777216
        // (opaque black). "Primary" (Default) has a red user color; "UTILITY AI"
        // (Profile 23) has no theme at all and gets the standard look.
        let dia = try #require(Browser.known(bundleId: "company.thebrowser.dia"))
        #expect(dia.colorsByUserColor)
        let state = #"{"profile":{"info_cache":{"Default":{"name":"Primary","profile_highlight_color":-16777216},"Profile 23":{"name":"UTILITY AI","profile_highlight_color":-16777216}}}}"#
        let primary = #"{"extensions":{"theme":{"id":"user_color_theme_id"}},"browser":{"theme":{"user_color2":-4106404}}}"#
        #expect(ProfileCatalog.profileColor(dia, preferencesJSON: Data(primary.utf8), localStateJSON: Data(state.utf8), directory: "Default") == 0xC1575C)
        let utilityAI = #"{"profile":{"name":"UTILITY AI"}}"#
        #expect(ProfileCatalog.profileColor(dia, preferencesJSON: Data(utilityAI.utf8), localStateJSON: Data(state.utf8), directory: "Profile 23") == nil)
        #expect(ProfileCatalog.profileColor(dia, preferencesJSON: nil, localStateJSON: Data(state.utf8), directory: "Profile 23") == nil)
        // Only Dia: Chrome and Brave don't.
        #expect(Browser.known.filter(\.colorsByUserColor).map(\.bundleId) == ["company.thebrowser.dia"])
    }

    @Test func theStoreStartsWithPrimaryAndRoundTrips() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("bl-sb-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = SidebarStore(file: dir.appendingPathComponent("sidebar.json"))
        #expect(try store.load().profiles.map(\.name) == ["Primary"])
        let saved = try store.update { lib in
            lib.update(lib.profiles[0].id) { $0.addFolder("Travel") }
            lib.profiles.append(SidebarProfile(name: "Work", browserProfiles: [chromeClaude]))
        }
        #expect(try store.load() == saved)
        let attrs = try FileManager.default.attributesOfItem(atPath: store.file.path)
        #expect((attrs[.posixPermissions] as? NSNumber)?.intValue == 0o600)
    }
}
