import Foundation
import Testing
@testable import BetterlinkCore

/// A folder's color (#41): Chrome's tab group colors, drawn on the folder's
/// glyph only as dark or light as reads on the sidebar, kept and synced as
/// a folder's icon is.
struct FolderColorTests {
    typealias RGB = SidebarPalette.RGB

    @Test func theChoicesAreChromesGroupColors() {
        #expect(FolderColor.names == ["grey", "blue", "red", "yellow", "green", "pink", "purple", "cyan", "orange"])
        #expect(FolderColor.rgb("blue") == RGB(hex: 0x1A73E8))
        #expect(FolderColor.rgb("chartreuse") == nil)
    }

    /// Every choice reads at 3:1 on every background it can be on: the system
    /// sidebar in light and dark, and profile colors from pale to dark.
    @Test(arguments: [nil, 0xFFFFFF, 0x000000, 0xF9AB00, 0x1A73E8, 0x7F7F7F, 0xE8F0FE] as [UInt32?])
    func everyColorReadsOnEverySidebar(_ profile: UInt32?) {
        let palette = profile.map { SidebarPalette(profileColor: $0) }
        for dark in [false, true] {
            let backgrounds = FolderColor.backgrounds(palette: palette, dark: dark)
            for name in FolderColor.names {
                let c = FolderColor.shown(name, palette: palette, dark: dark)!
                for bg in backgrounds {
                    #expect(SidebarPalette.contrast(c, bg) >= FolderColor.minimumContrast, "\(name) on \(String(bg.hex, radix: 16))")
                }
            }
        }
    }

    /// A color that already reads is drawn as Chrome draws it.
    @Test func aColorThatReadsIsUnchanged() {
        let white = RGB(1, 1, 1)
        #expect(FolderColor.readable(RGB(hex: 0x1A73E8), on: [white]) == RGB(hex: 0x1A73E8))
        // Yellow on white doesn't: it is darkened, not lightened.
        let y = FolderColor.readable(RGB(hex: 0xF9AB00), on: [white])
        #expect(SidebarPalette.luminance(y) < SidebarPalette.luminance(RGB(hex: 0xF9AB00)))
    }

    @Test func noColorOrAnUnknownOneIsDrawnPlain() {
        #expect(FolderColor.shown(nil, palette: nil, dark: false) == nil)
        #expect(FolderColor.shown("chartreuse", palette: nil, dark: false) == nil)
    }

    // MARK: Kept and synced

    @Test func setColorChangesOnlyFoldersAndRoundTrips() throws {
        var p = SidebarProfile(name: "Primary")
        let id = p.addFolder("Docs")
        let link = SavedLink(title: "A", url: "https://a.example")
        p.addLink(link, in: id)
        var changed = p.setColor(id, to: "green")
        #expect(changed)
        changed = p.setColor(link.id, to: "green")
        #expect(!changed)
        let lib = SidebarLibrary(profiles: [p])
        let json = String(decoding: try JSONEncoder().encode(lib), as: UTF8.self)
        #expect(json.contains(#""color":"green""#))
        #expect(try JSONDecoder().decode(SidebarLibrary.self, from: Data(json.utf8)) == lib)
        changed = p.setColor(id, to: nil)
        #expect(changed)
        #expect(p.folder(id)?.color == nil)
        #expect(p.folder(id)?.colorRemoved == true)
    }

    @Test func aColorSyncsAndSoDoesRemovingIt() {
        typealias Mac = FolderIconTests.Mac
        let folder = FolderIconTests.folderID, profile = FolderIconTests.profileID
        var a = Mac("A", library: FolderIconTests.starter()), b = Mac("B", library: FolderIconTests.starter())
        a.record(now: 1_000); b.read(a.state, now: 1_001); a.read(b.state, now: 1_002)
        func color(_ m: Mac) -> String? { m.library.profiles.first?.folder(folder)?.color }
        a.library.update(profile) { $0.setColor(folder, to: "purple") }
        a.record(now: 2_000)
        b.read(a.state, now: 2_001)
        #expect(color(b) == "purple")
        b.library.update(profile) { $0.setColor(folder, to: nil) }
        b.record(now: 3_000)
        a.read(b.state, now: 3_001)
        #expect(color(a) == nil)
        b.read(a.state, now: 3_002)
        #expect(b.library.profiles.first?.folder(folder)?.colorRemoved == nil)
    }

    /// A Mac from before folder colors sends no color field: that neither
    /// clears a color nor stamps "none" over one.
    @Test func aMacThatDoesNotKnowColorsLeavesThemAlone() {
        typealias Mac = FolderIconTests.Mac
        let folder = FolderIconTests.folderID, profile = FolderIconTests.profileID
        var a = Mac("A", library: FolderIconTests.starter()), b = Mac("B", library: FolderIconTests.starter())
        a.record(now: 1_000)
        #expect(a.state.entities[SyncModel.nodeID(folder)]?["color"] == nil)
        a.library.update(profile) { $0.setColor(folder, to: "red") }
        a.record(now: 2_000)
        b.record(now: 9_000)
        b.read(a.state, now: 9_001)
        a.read(b.state, now: 9_002)
        #expect(a.library.profiles.first?.folder(folder)?.color == "red")
        #expect(b.library.profiles.first?.folder(folder)?.color == "red")
    }
}
