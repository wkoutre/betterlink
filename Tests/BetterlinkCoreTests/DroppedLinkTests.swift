import Foundation
import Testing
@testable import BetterlinkCore

struct DroppedLinkTests {
    @Test func aDraggedLinkKeepsItsTitle() {
        let l = DroppedLink.link(url: "https://example.com/a?b=1", text: nil, title: "  Example A ")
        #expect(l?.url == "https://example.com/a?b=1")
        #expect(l?.title == "Example A")
    }

    @Test func withoutATitleTheHostNamesIt() {
        #expect(DroppedLink.link(url: "https://docs.example.com/x", text: nil, title: nil)?.title == "docs.example.com")
        #expect(DroppedLink.link(url: "https://docs.example.com/x", text: nil, title: "")?.title == "docs.example.com")
        // A title of several lines is a paragraph of the page, not the link's name.
        #expect(DroppedLink.link(url: "https://a.example/", text: nil, title: "one\ntwo")?.title == "a.example")
    }

    @Test func plainTextCountsOnlyWhenItIsOneWebAddress() {
        #expect(DroppedLink.link(url: nil, text: "  https://a.example/page\n", title: nil)?.url == "https://a.example/page")
        #expect(DroppedLink.link(url: nil, text: "see https://a.example/page", title: nil) == nil)
        #expect(DroppedLink.link(url: nil, text: "a.example/page", title: nil) == nil)
        #expect(DroppedLink.link(url: nil, text: "https://a.example\nhttps://b.example", title: nil) == nil)
    }

    @Test func onlyWebAddresses() {
        for bad in ["file:///Users/x/notes.txt", "javascript:alert(1)", "chrome://settings", "mailto:a@b.example", "https://", "http:///x"] {
            #expect(DroppedLink.link(url: bad, text: nil, title: "x") == nil, "\(bad)")
        }
        #expect(DroppedLink.link(url: "HTTP://A.example/", text: nil, title: nil) != nil)
    }

    /// A URL that isn't a web address doesn't hide text that is.
    @Test func aFileURLFallsBackToTheText() {
        #expect(DroppedLink.link(url: "file:///tmp/x", text: "https://a.example/", title: nil)?.url == "https://a.example/")
    }
}
