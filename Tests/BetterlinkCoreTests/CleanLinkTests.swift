import Foundation
import Testing
@testable import BetterlinkCore

/// Copy Clean Link: tracking parameters go, everything else stays as typed.
struct CleanLinkTests {
    @Test func dropsTrackingParametersAndKeepsTheRest() {
        let r = CleanLink.clean("https://example.com/a/b?id=7&utm_source=news&utm_medium=email&fbclid=IwAR0&page=2#top")
        #expect(r.url == "https://example.com/a/b?id=7&page=2#top")
        #expect(r.removed == ["utm_source", "utm_medium", "fbclid"])
    }

    @Test func dropsTheQuestionMarkWhenNothingIsLeft() {
        #expect(CleanLink.clean("https://example.com/post?utm_campaign=x&gclid=1").url == "https://example.com/post")
        #expect(CleanLink.clean("https://example.com/post?utm_campaign=x#c3").url == "https://example.com/post#c3")
    }

    @Test func leavesCleanAndOtherAddressesAlone() {
        for u in ["https://example.com/", "https://example.com/?q=utm_source", "https://example.com/?a=1&&b=2",
                  "mailto:someone@example.com?utm_source=x", "chrome://settings/?utm_source=x",
                  "https://example.com/#/route?utm_source=x", "not a link"] {
            let r = CleanLink.clean(u)
            #expect(r.url == u && r.removed.isEmpty, "\(u)")
        }
    }

    @Test func keepsSpellingAndOrderOfWhatStays() {
        // Percent escapes, `+`, empty values and repeated keys are not rewritten.
        let u = "https://shop.example/s?q=red+shoes&size=&tag=a%20b&tag=c&MC_EID=9&utm_Term=z"
        let r = CleanLink.clean(u)
        #expect(r.url == "https://shop.example/s?q=red+shoes&size=&tag=a%20b&tag=c")
        #expect(r.removed == ["MC_EID", "utm_Term"])
    }

    @Test func siteParametersOnlyOnTheirSite() {
        #expect(CleanLink.clean("https://www.youtube.com/watch?v=abc&si=XYZ&t=42").url == "https://www.youtube.com/watch?v=abc&t=42")
        #expect(CleanLink.clean("https://youtu.be/abc?si=XYZ").url == "https://youtu.be/abc")
        #expect(CleanLink.clean("https://x.com/a/status/1?s=20&t=Ab").url == "https://x.com/a/status/1")
        #expect(CleanLink.clean("https://www.google.com/search?q=swift&ei=1&ved=2&oq=swift").url == "https://www.google.com/search?q=swift")
        // `si`, `s` and `t` mean something elsewhere.
        for u in ["https://example.com/?si=1", "https://example.com/v?t=42&s=3", "https://notyoutube.com/?si=1"] {
            #expect(CleanLink.clean(u).url == u, "\(u)")
        }
    }

    @Test func readsTheHostPastUserPortAndCase() {
        #expect(CleanLink.host(of: "https://me@WWW.YouTube.com:443") == "www.youtube.com")
        #expect(CleanLink.clean("HTTPS://user@M.YOUTUBE.COM:8443/watch?v=1&si=2").url == "HTTPS://user@M.YOUTUBE.COM:8443/watch?v=1")
    }

    @Test func dropsEmptyPiecesOnlyWhenSomethingWent() {
        #expect(CleanLink.clean("https://example.com/?a=1&&utm_source=x&").url == "https://example.com/?a=1")
    }

    @Test func summarySaysHowManyWent() {
        #expect(CleanLink.summary([]) == "Nothing to take off")
        #expect(CleanLink.summary(["fbclid"]) == "1 tracker taken off")
        #expect(CleanLink.summary(["utm_source", "fbclid"]) == "2 trackers taken off")
    }
}
