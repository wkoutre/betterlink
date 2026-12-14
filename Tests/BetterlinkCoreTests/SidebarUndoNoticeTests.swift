import Foundation
import Testing
@testable import BetterlinkCore

/// The Undo bar says what happened, in the past tense, and to what.
struct SidebarUndoNoticeTests {
    @Test func oneClosedTabIsNamedAsClosed() {
        let n = SidebarUndoNotice.closed([.init(url: "https://example.com/md", title: "HTML is the new markdown", index: 3)])
        #expect(n == SidebarUndoNotice(headline: "Tab closed", detail: "HTML is the new markdown"))
        #expect(n.spoken == "Tab closed: HTML is the new markdown")
        // Never the menu's imperative wording, which read as a question about closing it.
        #expect(!n.headline.hasPrefix("Close "))
    }

    @Test func aTabWithNoTitleIsNamedByItsAddress() {
        let n = SidebarUndoNotice.closed([.init(url: "https://example.com", title: "", index: 0)])
        #expect(n.detail == "https://example.com")
    }

    @Test func severalClosedTabsAreCounted() {
        let tabs = (0..<3).map { SidebarHistory.ClosedTab(url: "https://\($0).example", title: "T\($0)", index: $0) }
        let n = SidebarUndoNotice.closed(tabs)
        #expect(n == SidebarUndoNotice(headline: "3 tabs closed"))
        #expect(n.spoken == "3 tabs closed")
    }

    @Test func removedSaysWhatWentAndFromWhere() {
        var p = SidebarProfile(name: "P")
        let fav = SavedLink(title: "Mail", url: "https://mail.example")
        p.addFavorite(fav)
        let link = SavedLink(title: "", url: "https://docs.example")
        p.addLink(link)
        let folder = p.addFolder("Work")

        var q = p
        #expect(SidebarUndoNotice.removed(q.take([fav.id])) == .init(headline: "Removed from Favorites", detail: "Mail"))
        q = p
        #expect(SidebarUndoNotice.removed(q.take([link.id])) == .init(headline: "Link removed", detail: "https://docs.example"))
        q = p
        #expect(SidebarUndoNotice.removed(q.take([folder])) == .init(headline: "Folder deleted", detail: "Work"))
        q = p
        #expect(SidebarUndoNotice.removed(q.take([fav.id, link.id, folder])) == .init(headline: "3 items removed"))
    }

    @Test func unsavedSaysTheRowsAreNoLongerSaved() {
        var p = SidebarProfile(name: "P")
        let a = SavedLink(title: "A", url: "https://a.example")
        p.addLink(a)
        let folder = p.addFolder("F")
        var q = p
        #expect(SidebarUndoNotice.unsaved(q.unsave([a.id]).removed) == .init(headline: "No longer saved", detail: "A"))
        q = p
        #expect(SidebarUndoNotice.unsaved(q.unsave([folder]).removed) == .init(headline: "No longer saved", detail: "F"))
        q = p
        #expect(SidebarUndoNotice.unsaved(q.unsave([a.id, folder]).removed) == .init(headline: "2 items no longer saved"))
    }
}
