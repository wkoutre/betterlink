import Foundation
import Testing
@testable import BetterlinkCore

@Suite struct SidebarDragTests {
    @Test func aKeyComesBackFromItsData() {
        for key in ["betterlink-saved:\(UUID().uuidString)", "betterlink-tab:3:17"] {
            #expect(SidebarDrag.key(from: SidebarDrag.data(for: key)) == key)
        }
        #expect(SidebarDrag.key(from: Data()) == nil)
        #expect(SidebarDrag.key(from: Data([0xFF, 0xFE])) == nil)
    }

    /// The shipped Info.plist declares the drag's type, and as data only: a
    /// type that was also text or a URL is one other apps would take.
    @Test func infoPlistExportsTheTypeAsDataOnly() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let data = try Data(contentsOf: root.appendingPathComponent("Info.plist"))
        let info = try #require(try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        let exported = info["UTExportedTypeDeclarations"] as? [[String: Any]] ?? []
        let mine = try #require(exported.first { $0["UTTypeIdentifier"] as? String == SidebarDrag.typeIdentifier })
        #expect(mine["UTTypeConformsTo"] as? [String] == ["public.data"])
        // No file extension or MIME type: nothing on disk or the web is one.
        #expect(mine["UTTypeTagSpecification"] == nil)
    }
}

@Suite struct SidebarDragOnlySavedTests {
    @Test func savedRowsOnly() {
        let a = SidebarDrag.savedPrefix + UUID().uuidString, b = SidebarDrag.savedPrefix + UUID().uuidString
        #expect(SidebarDrag.onlySaved(a))
        #expect(SidebarDrag.onlySaved(SidebarDrag.joined([a, b])))
        // A tab in the drag: it can be saved, so the New Tab row stays the place to save.
        #expect(!SidebarDrag.onlySaved(SidebarDrag.joined([a, "betterlink-tab:3:17"])))
        #expect(!SidebarDrag.onlySaved("betterlink-tab:3:17"))
        #expect(!SidebarDrag.onlySaved(""))
    }
}
