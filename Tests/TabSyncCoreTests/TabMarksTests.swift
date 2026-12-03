import Foundation
import Testing
@testable import TabSyncCore

struct TabMarksTests {
    @Test func aBackgroundTabThatChangesItsTitleIsMarkedUntilItIsActive() {
        #expect(TabMarks.unread(marked: false, old: "Inbox", new: "Inbox (1)", active: false))
        #expect(TabMarks.unread(marked: true, old: "Inbox (1)", new: "Inbox (1)", active: false))
        #expect(!TabMarks.unread(marked: true, old: "Inbox (1)", new: "Inbox (1)", active: true))
        // The tab you are on is never marked, and the first title is no change.
        #expect(!TabMarks.unread(marked: false, old: "Inbox", new: "Inbox (1)", active: true))
        #expect(!TabMarks.unread(marked: false, old: "", new: "Inbox", active: false))
        #expect(!TabMarks.unread(marked: false, old: "Inbox", new: "Inbox", active: false))
    }

    @Test func theHoverShowsTheFullTitleAndTheSite() {
        #expect(TabMarks.hover(title: "A very long title", url: "https://mail.example/inbox") == "A very long title\nmail.example")
        #expect(TabMarks.hover(title: "", url: "https://mail.example/") == "https://mail.example/")
        #expect(TabMarks.hover(title: "New Tab", url: "chrome://newtab/") == "New Tab")
        #expect(TabMarks.hover(title: "Dia chat", url: "chrome-extension://cnmkapobonpnoikggfbonmdkknnglejo/chat.html") == "Dia chat")
        #expect(TabMarks.hover(title: "Blank", url: "about:blank") == "Blank")
    }

    @Test func theSoundRowNamesTheTabPlaying() {
        #expect(TabMarks.playing([(1, false, false), (2, true, true), (3, true, false)]) == 3)
        #expect(TabMarks.playing([(1, false, false), (2, true, true)]) == 2)
        #expect(TabMarks.playing([(1, false, false), (2, false, true)]) == nil)
        #expect(TabMarks.playing([]) == nil)
    }
}
