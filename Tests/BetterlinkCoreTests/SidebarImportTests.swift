import Foundation
import Testing
@testable import BetterlinkCore

struct SidebarImportTests {
    /// The shape of Arc's StorableSidebar.json: Swift's encoding, so every
    /// dictionary is a flat `key, value` array and every enum a one-key object.
    /// A standalone window's pair comes first here, as it can in real files.
    static let arc = #"""
    {
      "version" : 1,
      "sidebar" : { "containers" : [
        { "standalone" : { "_0" : "6A1F" } },
        { "spaces" : [ ], "items" : [ "S1", { "id" : "S1", "parentID" : null, "childrenIds" : [ ], "title" : null,
            "data" : { "tab" : { "savedURL" : "https:\/\/standalone.example\/", "savedTitle" : "Not in the sidebar" } } } ],
          "topAppsContainerIDs" : [ ] },
        { "global" : { } },
        {
          "topAppsContainerIDs" : [ { "default" : true }, "FAV-DEFAULT",
                                    { "custom" : { "_0" : { "directoryBasename" : "Profile 1", "machineID" : "M" } } }, "FAV-WORK" ],
          "spaces" : [
            "thebrowser.company.defaultPersonalSpaceID",
            { "id" : "thebrowser.company.defaultPersonalSpaceID", "title" : "Personal", "profile" : { "default" : true },
              "containerIDs" : [ "unpinned", "P-TODAY", "pinned", "P-PINNED" ],
              "newContainerIDs" : [ { "pinned" : { } }, "P-PINNED", { "unpinned" : { "_0" : { "shared" : { } } } }, "P-TODAY" ] },
            "SPACE-WORK",
            { "id" : "SPACE-WORK", "title" : "Work",
              "profile" : { "custom" : { "_0" : { "directoryBasename" : "Profile 1", "machineID" : "M" } } },
              "newContainerIDs" : [ { "unpinned" : { "_0" : { "shared" : { } } } }, "W-TODAY", { "pinned" : { } }, "W-PINNED" ] },
            "SPACE-EMPTY",
            { "id" : "SPACE-EMPTY", "profile" : { "default" : { } },
              "containerIDs" : [ "pinned", "E-PINNED", "unpinned", "E-TODAY" ] }
          ],
          "items" : [
            "FAV-DEFAULT", { "id" : "FAV-DEFAULT", "parentID" : null, "childrenIds" : [ "F1", "F2" ], "title" : null,
              "data" : { "itemContainer" : { "containerType" : { "topApps" : { "_0" : { "default" : true } } } } } },
            "F1", { "id" : "F1", "parentID" : "FAV-DEFAULT", "childrenIds" : [ ], "title" : null,
              "data" : { "tab" : { "savedURL" : "https:\/\/mail.example\/", "savedTitle" : "Mail" } } },
            "F2", { "id" : "F2", "parentID" : "FAV-DEFAULT", "childrenIds" : [ ], "title" : "Cal",
              "data" : { "tab" : { "savedURL" : "https:\/\/calendar.example\/", "savedTitle" : "Calendar - Week" } } },
            "FAV-WORK", { "id" : "FAV-WORK", "parentID" : null, "childrenIds" : [ "F3" ], "title" : null,
              "data" : { "itemContainer" : { "containerType" : { "topApps" : { "_0" : { } } } } } },
            "F3", { "id" : "F3", "parentID" : "FAV-WORK", "childrenIds" : [ ], "title" : null,
              "data" : { "tab" : { "savedURL" : "https:\/\/tracker.example\/", "savedTitle" : "Tracker" } } },

            "P-PINNED", { "id" : "P-PINNED", "parentID" : null, "childrenIds" : [ "T2", "FOLDER", "SPLIT", "EASEL", "T-INTERNAL", "GHOST" ], "title" : null,
              "data" : { "itemContainer" : { "containerType" : { "spaceItems" : { "_0" : "thebrowser.company.defaultPersonalSpaceID" } } } } },
            "T2", { "id" : "T2", "parentID" : "P-PINNED", "childrenIds" : [ ], "title" : "",
              "data" : { "tab" : { "savedURL" : "https:\/\/news.example\/front", "savedTitle" : "News" } } },
            "FOLDER", { "id" : "FOLDER", "parentID" : "P-PINNED", "childrenIds" : [ "T3", "INNER" ], "title" : "Trips", "data" : { "list" : { } } },
            "T3", { "id" : "T3", "parentID" : "FOLDER", "childrenIds" : [ ], "title" : "Flights",
              "data" : { "tab" : { "savedURL" : "https:\/\/air.example\/", "savedTitle" : "Air - Book flights" } } },
            "INNER", { "id" : "INNER", "parentID" : "FOLDER", "childrenIds" : [ "T4", "FOLDER" ], "title" : null, "data" : { "list" : { } } },
            "T4", { "id" : "T4", "parentID" : "INNER", "childrenIds" : [ ], "title" : null,
              "data" : { "tab" : { "savedURL" : "https:\/\/hotel.example\/", "savedTitle" : "" } } },
            "SPLIT", { "id" : "SPLIT", "parentID" : "P-PINNED", "childrenIds" : [ "T5", "T6" ], "title" : null, "data" : { "splitView" : { } } },
            "T5", { "id" : "T5", "parentID" : "SPLIT", "childrenIds" : [ ], "title" : null,
              "data" : { "tab" : { "savedURL" : "https:\/\/left.example\/", "savedTitle" : "Left" } } },
            "T6", { "id" : "T6", "parentID" : "SPLIT", "childrenIds" : [ ], "title" : null,
              "data" : { "tab" : { "savedURL" : "https:\/\/right.example\/", "savedTitle" : "Right" } } },
            "EASEL", { "id" : "EASEL", "parentID" : "P-PINNED", "childrenIds" : [ ], "title" : "Board", "data" : { "easel" : { "easelID" : "E" } } },
            "T-INTERNAL", { "id" : "T-INTERNAL", "parentID" : "P-PINNED", "childrenIds" : [ ], "title" : null,
              "data" : { "tab" : { "savedURL" : "chrome:\/\/settings\/", "savedTitle" : "Settings" } } },

            "P-TODAY", { "id" : "P-TODAY", "parentID" : null, "childrenIds" : [ "T1" ], "title" : null,
              "data" : { "itemContainer" : { "containerType" : { "spaceItems" : { "_0" : "thebrowser.company.defaultPersonalSpaceID" } } } } },
            "T1", { "id" : "T1", "parentID" : "P-TODAY", "childrenIds" : [ ], "title" : null,
              "data" : { "tab" : { "savedURL" : "https:\/\/today.example\/", "savedTitle" : "Only open today" } } },

            "W-PINNED", { "id" : "W-PINNED", "parentID" : null, "childrenIds" : [ "T7" ], "title" : null,
              "data" : { "itemContainer" : { "containerType" : { "spaceItems" : { "_0" : "SPACE-WORK" } } } } },
            "T7", { "id" : "T7", "parentID" : "W-PINNED", "childrenIds" : [ ], "title" : null,
              "data" : { "tab" : { "savedURL" : "https:\/\/docs.example\/", "savedTitle" : "Docs" } } },
            "E-PINNED", { "id" : "E-PINNED", "parentID" : null, "childrenIds" : [ ], "title" : null,
              "data" : { "itemContainer" : { "containerType" : { "spaceItems" : { "_0" : "SPACE-EMPTY" } } } } }
          ]
        }
      ] }
    }
    """#

    func names(_ items: [SidebarItem]) -> [String] {
        items.map { item in
            switch item {
            case .link(let l): return l.title
            case .folder(let f): return "[\(f.name): \(names(f.items).joined(separator: ", "))]"
            }
        }
    }

    @Test func eachArcSpaceComesInWithItsPinnedTabsFoldersAndItsProfilesFavorites() throws {
        let spaces = try SidebarImport.arc(Data(Self.arc.utf8))
        #expect(spaces.map(\.name) == ["Personal", "Work", "Space 3"])

        let personal = spaces[0]
        #expect(personal.favorites.map(\.title) == ["Mail", "Cal"])
        #expect(personal.favorites.map(\.url) == ["https://mail.example/", "https://calendar.example/"])
        // Pinned in Arc's order, then Today's tabs in a closed folder of their
        // own: the easel, the internal page and the missing item are left out;
        // the split view is its two tabs; the folder that lists its own parent
        // doesn't loop.
        #expect(names(personal.items) == ["News", "[Trips: Flights, [Folder: https://hotel.example/]]", "Left", "Right",
                                          "[Today in Arc: Only open today]"])
        #expect(personal.linkCount == 8)
        #expect(personal.notes.splitViews == 1 && personal.notes.today == 1)
        #expect(personal.notes.skipped >= 2, "the easel and the internal page are counted")

        let work = spaces[1]
        #expect(work.favorites.map(\.title) == ["Tracker"], "a Space gets the Favorites of its own profile")
        #expect(names(work.items) == ["Docs"])

        // The third Space shares the default profile's Favorites and has nothing pinned.
        #expect(spaces[2].favorites.map(\.title) == ["Mail", "Cal"])
        #expect(spaces[2].items.isEmpty)
        // Shared Favorites are separate saved links, not the same ids twice.
        #expect(Set(spaces[0].favorites.map(\.id)).isDisjoint(with: spaces[2].favorites.map(\.id)))
    }

    @Test func importedArcFoldersStartClosed() throws {
        let spaces = try SidebarImport.arc(Data(Self.arc.utf8))
        guard case .folder(let trips) = spaces[0].items[1] else { Issue.record("no folder"); return }
        #expect(!trips.expanded)
    }

    @Test func aFileThatIsNotArcsIsRefused() {
        #expect(throws: SidebarImportError.notArc) { try SidebarImport.arc(Data("{}".utf8)) }
        #expect(throws: SidebarImportError.notArc) { try SidebarImport.arc(Data("not json".utf8)) }
        #expect(throws: SidebarImportError.notArc) {
            try SidebarImport.arc(Data(#"{"sidebar":{"containers":[{"global":{}},{"items":[],"spaces":[]}]}}"#.utf8))
        }
    }

    @Test func anArcFileWithoutTheGlobalMarkerStillFindsItsSidebar() throws {
        let json = #"{"sidebar":{"containers":[{"spaces":["A",{"id":"A","title":"Solo","containerIDs":["pinned","P"]}],"items":["P",{"id":"P","childrenIds":["T"],"data":{"itemContainer":{}}},"T",{"id":"T","childrenIds":[],"title":null,"data":{"tab":{"savedURL":"https://solo.example/","savedTitle":"Solo page"}}}]}]}}"#
        let spaces = try SidebarImport.arc(Data(json.utf8))
        #expect(spaces.count == 1)
        #expect(names(spaces[0].items) == ["Solo page"])
        #expect(spaces[0].favorites.isEmpty)
    }

    /// A scrubbed copy of a file Arc 1.149 wrote (two of its Spaces, every
    /// title and address replaced): flat `[id, item]` arrays, both container
    /// lists in their own orders, folder icons, split views inside nested
    /// folders, a custom profile with no Favorites, and a local file.
    @Test func aFileArcItselfWroteComesInWhole() throws {
        let url = try #require(Bundle.module.url(forResource: "arc-sidebar", withExtension: "json", subdirectory: "Fixtures"))
        let data = try Data(contentsOf: url)
        #expect(SidebarImport.isArc(data))
        let spaces = try SidebarImport.arc(data)
        #expect(spaces.map(\.name) == ["Space A", "Space B"])

        // The default profile's Favorites, in Arc's order, in both Spaces.
        for s in spaces {
            #expect(s.favorites.map(\.title) == ["Saved 10", "Saved 7", "Saved 1"])
            #expect(s.favorites.map(\.url) == ["https://example.com/9", "https://example.com/6", "https://example.com/1"])
        }
        // A renamed tab keeps the name given in Arc; the split view is its
        // tabs; the folder whose only tab is a local file stays, empty.
        #expect(names(spaces[0].items) == [
            "[Title 1: Title 17, [Title 15: Title 13]]",
            "[Title 9: ]",
            "[Title 11: [Title 10: Title 8, Title 5]]",
        ])
        #expect(names(spaces[1].items) == [
            "[Title 2: [Title 14: Saved 8]]",
            "[Title 7: Title 6]",
            "[Title 12: [Title 4: [Title 3: Saved 5, Title 16]]]",
        ])
        #expect(spaces.map(\.linkCount) == [7, 7])

        // Arc's own folder icons become built-in symbols like them.
        guard case .folder(let code) = spaces[1].items[1], case .folder(let bulb) = spaces[1].items[2] else {
            Issue.record("no folders"); return
        }
        #expect(code.icon == .symbol("chevron.left.forwardslash.chevron.right"))
        #expect(bulb.icon == .symbol("lightbulb"))
        // Neither Space has a color of its own in this file.
        #expect(spaces.allSatisfy { $0.theme == nil })
    }

    /// The color Arc blends a Space's window from becomes its Sidebar
    /// Profile's theme (values as Arc 1.176 writes them).
    @Test func aSpacesColorBecomesItsTheme() {
        let space: [String: Any] = ["customInfo": ["windowTheme": ["background": ["single": ["_0": ["isVibrant": true,
            "style": ["color": ["_0": ["blendedSingleColor": ["_0": [
                "color": ["red": 0.949, "green": 0.369, "blue": 0.42, "alpha": 1, "colorSpace": "extendedSRGB"],
                "modifiers": ["intensityFactor": 0.8652, "noiseFactor": 0, "overlay": "grain"]]]]]]]]]]]]
        #expect(SidebarImport.spaceColor(space) == 0xF25E6B)
        #expect(SidebarImport.spaceColor(["customInfo": ["iconType": ["emoji_v2": "x"]]]) == nil)
        var lib = SidebarLibrary(profiles: [SidebarProfile(name: "Mine", favorites: [SavedLink(title: "m", url: "https://m.example/")])])
        var imp = ImportedSidebar(name: "Red", favorites: [SavedLink(title: "r", url: "https://r.example/")])
        imp.theme = SidebarTheme(color: .custom(0xF25E6B))
        let id = lib.addProfiles([imp])[0]
        #expect(lib.profiles.first { $0.id == id }?.theme?.color == .custom(0xF25E6B))
    }

    /// "Arc Data Export.md" from Settings › Advanced › Export Data (shape as
    /// Arc 1.176 writes it, scrubbed): headings are folders by depth, bullets
    /// are bare addresses, and Favorites hold loose pinned tabs too.
    @Test func arcsExportFileComesInAsFoldersByHeadingDepth() throws {
        let url = try #require(Bundle.module.url(forResource: "arc-export", withExtension: "md", subdirectory: "Fixtures"))
        let text = try String(contentsOf: url, encoding: .utf8)
        #expect(SidebarImport.isArcExport(text))
        #expect(!SidebarImport.isArcExport("# Notes\n\n- https://example.com/"))
        #expect(!SidebarImport.isArcExport("{\"roots\": {}}"))
        let spaces = SidebarImport.arcExport(text)
        #expect(spaces.map(\.name) == ["Space A", "Space B"])
        #expect(spaces[0].favorites.map(\.url) == ["https://example.com/1", "https://example.com/2", "https://example.org/3"])
        #expect(spaces[0].favorites.map(\.title) == ["example.com", "example.com", "example.org"])
        #expect(names(spaces[0].items) == [
            "[Title 1: example.com, [Title 2: example.com, [Title 3: [Title 4: [Title 5: example.com]]]]]",
            "[Title 6: ]"])
        #expect(spaces[0].notes.skipped == 1)
        #expect(spaces[0].source == nil)
        #expect(spaces[1].favorites.map(\.url) == ["https://example.net/7"])
        #expect(names(spaces[1].items) == ["[Title 7: example.com]"])
    }

    @Test func importingTheSameSpacesAgainCanRefillWhatTheFirstImportMade() throws {
        let url = try #require(Bundle.module.url(forResource: "arc-sidebar", withExtension: "json", subdirectory: "Fixtures"))
        let spaces = try SidebarImport.arc(try Data(contentsOf: url))
        #expect(spaces.allSatisfy { $0.source?.hasPrefix("arc:") == true })
        var lib = SidebarLibrary(profiles: [SidebarProfile(name: "Mine", items: [.link(SavedLink(title: "x", url: "https://x.example/"))])])
        let first = lib.addProfiles(spaces)
        #expect(lib.importedBefore(spaces).map(\.id) == first)

        // The person changed one in betterlink, then imports again.
        let a = try #require(lib.profiles.firstIndex { $0.id == first[0] })
        lib.profiles[a].name = "Reading"
        lib.profiles[a].items = []
        let ref = ProfileRef(browser: "com.google.Chrome", directory: "Profile 2")
        lib.profiles[a].browserProfiles = [ref]

        // Add: a copy beside it, as before.
        var added = lib
        let copies = added.addProfiles(spaces)
        #expect(Set(copies).isDisjoint(with: first) && added.profiles.count == 5)
        // Copies are snapshots: only the first import is refilled later.
        #expect(copies.allSatisfy { id in added.profiles.first { $0.id == id }?.source == nil })

        // Replace: the same Sidebar Profiles, filled again, keeping the person's name and links.
        let refilled = lib.addProfiles(spaces, replacing: true)
        #expect(refilled == first && lib.profiles.count == 3)
        let again = try #require(lib.profiles.first { $0.id == first[0] })
        #expect(again.name == "Reading" && again.browserProfiles == [ref])
        #expect(names(again.items) == names(spaces[0].items))
        #expect(again.favorites.count == 3)
    }

    @Test func aSpaceIsSuggestedForTheBrowserProfileOfTheSameName() {
        let chromeWork = ProfileRef(browser: "com.google.Chrome", directory: "Profile 1")
        let braveWork = ProfileRef(browser: "com.brave.Browser", directory: "Default")
        let chromeHome = ProfileRef(browser: "com.google.Chrome", directory: "Default")
        let linked = ProfileRef(browser: "com.google.Chrome", directory: "Profile 3")
        var lib = SidebarLibrary(profiles: [SidebarProfile(name: "Old", browserProfiles: [linked], favorites: [SavedLink(title: "o", url: "https://o.example/")])])
        let ids = lib.addProfiles([
            ImportedSidebar(name: "Work", favorites: [SavedLink(title: "a", url: "https://a.example/")]),
            ImportedSidebar(name: "Hôme", favorites: [SavedLink(title: "b", url: "https://b.example/")]),
            ImportedSidebar(name: "Side", favorites: [SavedLink(title: "c", url: "https://c.example/")]),
            ImportedSidebar(name: "Old one", favorites: [SavedLink(title: "d", url: "https://d.example/")]),
        ])
        let found = lib.suggestedLinks(for: ids, browserProfiles: [
            (chromeWork, "Work"), (braveWork, "work"), (chromeHome, "home"), (linked, "Side"),
        ])
        // One browser profile each, never one a Sidebar Profile already shows.
        #expect(found.map(\.profile) == [ids[0], ids[1]])
        #expect(found.map(\.ref) == [chromeWork, chromeHome])
    }

    @Test func arcsFileIsKnownByItsContentsNotItsName() {
        #expect(SidebarImport.isArc(Data(Self.arc.utf8)))
        #expect(!SidebarImport.isArc(Data(#"{"roots":{"bookmark_bar":{"children":[]}}}"#.utf8)))
        #expect(!SidebarImport.isArc(Data("<DT><A HREF=\"https://a.example/\">A</A>".utf8)))
        #expect(!SidebarImport.isArc(Data("{}".utf8)))
    }

    @Test func chromiumBookmarksKeepTheirFoldersAndOnlyWebAddresses() throws {
        let json = #"""
        { "checksum": "x", "version": 1, "roots": {
          "bookmark_bar": { "type": "folder", "name": "Bookmarks bar", "children": [
            { "type": "url", "name": "Mail", "url": "https://mail.example/" },
            { "type": "folder", "name": "Read", "children": [
              { "type": "url", "name": "", "url": "https://blog.example/post" },
              { "type": "url", "name": "Bookmarklet", "url": "javascript:alert(1)" },
              { "type": "folder", "name": "", "children": [] } ] },
            { "type": "url", "name": "Flags", "url": "chrome://flags/" } ] },
          "other": { "type": "folder", "name": "Other bookmarks", "children": [
            { "type": "url", "name": "Later", "url": "http://later.example/" } ] },
          "synced": { "type": "folder", "name": "Mobile bookmarks", "children": [] } } }
        """#
        let b = try SidebarImport.chromiumBookmarks(Data(json.utf8))
        #expect(names(b.items) == ["Mail", "[Read: https://blog.example/post, [Folder: ]]", "[Other Bookmarks: Later]"])
        #expect(b.favorites.isEmpty)
        #expect(b.linkCount == 3)
        #expect(throws: SidebarImportError.notBookmarks) { try SidebarImport.chromiumBookmarks(Data("[]".utf8)) }
    }

    @Test func aBookmarksHTMLExportKeepsFoldersNamesAndInlineIcons() {
        let html = #"""
        <!DOCTYPE NETSCAPE-Bookmark-file-1>
        <META HTTP-EQUIV="Content-Type" CONTENT="text/html; charset=UTF-8">
        <TITLE>Bookmarks</TITLE>
        <H1>Bookmarks</H1>
        <DL><p>
            <DT><H3 ADD_DATE="1" PERSONAL_TOOLBAR_FOLDER="true">Bookmarks bar</H3>
            <DL><p>
                <DT><A HREF="https://mail.example/?a=1&amp;b=2" ADD_DATE="2" ICON="data:image/png;base64,AAAA">Mail &amp; Calendar</A>
                <DT><H3>R&#233;sum&#xE9;s &lt;2026&gt;</H3>
                <DL><p>
                    <DT><a href="https://cv.example/">CV</a>
                    <DT><A HREF="javascript:void(0)">Bookmarklet</A>
                    <DT><A HREF="place:sort=8">Most Visited</A>
                </DL><p>
            </DL><p>
            <DT><A HREF="http://loose.example/" ICON="https://loose.example/favicon.ico"></A>
        </DL><p>
        """#
        let b = SidebarImport.bookmarksHTML(html)
        #expect(names(b.items) == ["[Bookmarks bar: Mail & Calendar, [Résumés <2026>: CV]]", "http://loose.example/"])
        let links = SidebarProfile.links(in: b.items)
        #expect(links[0].url == "https://mail.example/?a=1&b=2")
        #expect(links[0].icon == "data:image/png;base64,AAAA")
        #expect(links[2].icon == nil, "a remote icon address is never kept: betterlink fetches nothing")
        #expect(SidebarImport.bookmarksHTML("").isEmpty)
        #expect(SidebarImport.bookmarksHTML("<DL><DT><A HREF=\"https://open.example/\">Never closed</A>").linkCount == 1)
    }

    @Test func anImportIsCappedSoAHugeFileCannotSwellTheSidebar() {
        let many = (0..<(SidebarImport.limit + 50)).map { "<DT><A HREF=\"https://s\($0).example/\">S\($0)</A>" }.joined(separator: "\n")
        #expect(SidebarImport.bookmarksHTML("<DL>\(many)</DL>").linkCount == SidebarImport.limit)
    }

    @Test func bookmarksLandInAClosedFolderAndFavoritesAreNotDoubled() {
        var p = SidebarProfile(name: "Primary")
        p.addFavorite(SavedLink(title: "Mail", url: "https://mail.example/"))
        p.addLink(SavedLink(title: "Mine", url: "https://mine.example/"))
        let imp = ImportedSidebar(name: "Bookmarks",
                                  favorites: [SavedLink(title: "Mail again", url: "https://mail.example"), SavedLink(title: "Cal", url: "https://cal.example/")],
                                  items: [.link(SavedLink(title: "A", url: "https://a.example/"))])
        p.add(imp, inFolder: "Chrome Bookmarks")
        #expect(p.favorites.map(\.title) == ["Mail", "Cal"])
        #expect(names(p.items) == ["Mine", "[Chrome Bookmarks: A]"])
        if case .folder(let f) = p.items[1] { #expect(!f.expanded) }
        p.add(imp, inFolder: nil)
        #expect(names(p.items) == ["Mine", "[Chrome Bookmarks: A]", "A"])
        p.add(ImportedSidebar(name: "Empty"), inFolder: "Nothing")
        #expect(p.items.count == 3, "an empty import adds no folder")
    }

    @Test func arcSpacesBecomeSidebarProfilesAndReplaceAnUntouchedStarter() {
        let chrome = ProfileRef(browser: "com.google.Chrome", directory: "Default")
        var lib = SidebarLibrary.starter
        lib.link(chrome, to: lib.profiles[0].id)
        #expect(lib.isUntouched)
        let personal = ImportedSidebar(name: "Personal", favorites: [SavedLink(title: "Mail", url: "https://mail.example/")])
        let work = ImportedSidebar(name: "Work", items: [.link(SavedLink(title: "Docs", url: "https://docs.example/"))])
        let made = lib.addProfiles([personal, ImportedSidebar(name: "Empty"), work])
        #expect(lib.profiles.map(\.name) == ["Personal", "Work"])
        #expect(made == lib.profiles.map(\.id))
        #expect(lib.profile(for: chrome)?.name == "Personal", "the first import shows where the starter did")
        #expect(!lib.isUntouched)

        // A library someone has built keeps everything; a taken name gets a number.
        let again = lib.addProfiles([work])
        #expect(lib.profiles.map(\.name) == ["Personal", "Work", "Work 2"])
        #expect(again.count == 1)
        #expect(lib.addProfiles([ImportedSidebar(name: "Empty")]).isEmpty)
        #expect(lib.profiles.count == 3)
    }

    @Test func whatABookmarksImportLeavesOutIsCounted() throws {
        let json = #"{"roots":{"bookmark_bar":{"children":[{"type":"url","name":"a","url":"https://a.example"},{"type":"url","name":"js","url":"javascript:1"},{"type":"folder","name":"F","children":[{"type":"url","name":"x","url":"chrome://x"}]}]}}}"#
        #expect(try SidebarImport.chromiumBookmarks(Data(json.utf8)).notes == ImportNotes(skipped: 2))
        #expect(SidebarImport.bookmarksHTML("<DL><DT><A HREF=\"place:x\">P</A><DT><A HREF=\"https://a.example\">A</A></DL>").notes == ImportNotes(skipped: 1))
        // A ">" inside a link's address doesn't end its tag: a bookmarklet is counted, a page comes over whole.
        let arrow = SidebarImport.bookmarksHTML(#"<DL><DT><A HREF="javascript:(()=>alert(1))()">J</A><DT><A HREF="https://a.example/?q=a>b" ICON="data:image/png;base64,AA==">A</A></DL>"#)
        #expect(arrow.notes == ImportNotes(skipped: 1) && arrow.linkCount == 1)
        guard case .link(let kept)? = arrow.items.first else { Issue.record("no link"); return }
        #expect(kept.url == "https://a.example/?q=a>b" && kept.icon != nil)
        let over = SidebarImport.bookmarksHTML("<DL>" + (0..<(SidebarImport.limit + 3)).map { "<DT><A HREF=\"https://e.example/\($0)\">x</A>" }.joined() + "</DL>")
        #expect(over.linkCount == SidebarImport.limit && over.notes == ImportNotes(overLimit: 3))
    }

    /// Links in folders nested too deep come over, in the deepest folder kept.
    @Test func deeplyNestedFoldersKeepTheirLinks() throws {
        func node(_ depth: Int) -> String {
            let link = #"{"type":"url","name":"l\#(depth)","url":"https://e.example/\#(depth)"}"#
            return depth == 60 ? link : link + #",{"type":"folder","name":"f\#(depth)","children":[\#(node(depth + 1))]}"#
        }
        let json = #"{"roots":{"bookmark_bar":{"children":[\#(node(0))]}}}"#
        let chromium = try SidebarImport.chromiumBookmarks(Data(json.utf8))
        #expect(chromium.linkCount == 61)
        func html(_ depth: Int) -> String {
            "<DT><A HREF=\"https://e.example/\(depth)\">l\(depth)</A>" + (depth == 60 ? "" : "<DT><H3>f\(depth)</H3><DL>" + html(depth + 1) + "</DL>")
        }
        let page = SidebarImport.bookmarksHTML("<DL>" + html(0) + "<DT><A HREF=\"https://last.example\">last</A></DL>")
        #expect(page.linkCount == 62)
        for imported in [chromium, page] {
            func depth(_ items: [SidebarItem]) -> Int {
                1 + (items.compactMap { item -> Int? in if case .folder(let f) = item { return depth(f.items) }; return nil }.max() ?? 0)
            }
            #expect(depth(imported.items) <= 34)
        }
        #expect(page.items.last.map { if case .link(let l) = $0 { return l.title == "last" }; return false } == true, "the lists close where they opened")
    }

    @Test func twoSpacesWhoseNamesDifferOnlyByCaseStayApart() {
        var lib = SidebarLibrary(profiles: [SidebarProfile(name: "Work", favorites: [SavedLink(title: "a", url: "https://a.example")])])
        lib.addProfiles([ImportedSidebar(name: "work", items: [.link(SavedLink(title: "b", url: "https://b.example"))]),
                         ImportedSidebar(name: " WORK ", items: [.link(SavedLink(title: "c", url: "https://c.example"))])])
        #expect(lib.profiles.map(\.name) == ["Work", "work 2", "WORK 3"])
    }
}
