import Testing
@testable import BetterlinkCore

/// Edit Address on a saved link (#42): what a typed address becomes.
@Suite struct SavedLinkAddressTests {
    @Test func fullAddressesStayAsTyped() {
        #expect(SavedLink.address(typed: "https://example.com/a?b=1") == "https://example.com/a?b=1")
        #expect(SavedLink.address(typed: "  http://intranet.example/x  ") == "http://intranet.example/x")
        #expect(SavedLink.address(typed: "http://localhost:3000/") == "http://localhost:3000/")
    }

    @Test func aBareAddressIsTakenAsHttps() {
        #expect(SavedLink.address(typed: "example.com/page") == "https://example.com/page")
        #expect(SavedLink.address(typed: "mail.google.com") == "https://mail.google.com")
    }

    @Test func notAnAddressIsRefused() {
        #expect(SavedLink.address(typed: "") == nil)
        #expect(SavedLink.address(typed: "two words") == nil)
        #expect(SavedLink.address(typed: "notes") == nil)
        #expect(SavedLink.address(typed: "javascript:alert(1)") == nil)
        #expect(SavedLink.address(typed: "file:///etc/hosts") == nil)
        #expect(SavedLink.address(typed: "ftp://example.com") == nil)
        #expect(SavedLink.address(typed: "https://") == nil)
    }
}
