import Foundation
import Testing
@testable import BetterlinkCore

private struct Says: LinkScript {
    let verdict: ScriptVerdict
    func route(_ link: Link, opener: String?, modifiers: ModifierKeys) -> ScriptVerdict { verdict }
}

private let chrome = "com.google.Chrome"

@Suite struct ScriptMissingBrowserTests {
    /// config.ts naming a profile of a browser that was uninstalled dropped
    /// the link; a list, and a Link Rule, pass it over.
    @Test func aProfileOfABrowserThatIsGoneOpensInTheFallback() {
        let client = BrowserProfile(browser: chrome, directory: "Default", name: "Client", color: nil)
        var r = Router(rules: [], script: Says(verdict: .profile("Client")), catalog: ProfileCatalog(profiles: [primary, work, client]),
                       fallback: primary.ref, installed: [Browser.brave.bundleId])
        let d = r.decide("https://acme.com/")
        #expect(profile(of: d) == "Default")
        if case .open(let p, _) = d.action { #expect(p == primary) }
        #expect(d.reason == "config.ts chose Client, but Google Chrome isn't installed on this Mac: opens in Primary.")
        #expect(d.chosenBy == nil)
        r.installed = [Browser.brave.bundleId, chrome]
        if case .open(let p, _) = r.decide("https://acme.com/").action { #expect(p == client) }
    }
}

@Suite struct RulePatternTests {
    func rule(_ kind: Rule.Kind, _ pattern: String) -> Rule { Rule(kind: kind, pattern: pattern, profile: "Profile 1") }

    @Test(arguments: [
        ("https://app.example.com/#/billing", "https://app.example.com/#/billing", true),
        ("https://app.example.com/#/billing", "https://app.example.com/#/billing/7", true),
        ("https://app.example.com/#/billing", "https://app.example.com/#/team", false),
        ("https://app.example.com/#/billing", "https://app.example.com/", false),
        ("https://app.example.com/#/billing", "https://app.example.com/other/page", false),
        ("https://app.example.com/#/billing", "https://app.example.com/?q=1#/billing", false),
        ("https://a.com/pull/1#issue", "https://a.com/pull/1#issuecomment-5", true),
        // A copied address that ends in a bare # names no place in the page.
        ("https://a.com/x#", "https://a.com/x/y", true),
        // How an escape is spelled doesn't matter.
        ("https://a.com/caf%c3%a9", "https://a.com/caf%C3%A9/menu", true),
        ("https://a.com/caf%C3%A9", "https://a.com/caf%c3%a9", true),
        ("https://a.com/x?q=%c3", "https://a.com/x?q=%C3%A9", true),
        ("https://a.com/Caf", "https://a.com/caf", false),
    ])
    func startsWithReadsTheWholePattern(pattern: String, link: String, match: Bool) {
        #expect(rule(.startsWith, pattern).matches(web(link)) == match)
    }

    /// Saved before these were refused, they work as they did, and the
    /// reason names what the rule really covers.
    @Test func aSavedDomainRuleWithAPortStillWorksAndSaysWhatItCovers() {
        let r = rule(.domain, "localhost:3000")
        #expect(r.problem == nil)
        let d = router([r]).decide("http://localhost:9999/")
        #expect(profile(of: d) == "Profile 1")
        #expect(d.reason == "Rule 1 (domains matching localhost) chose Work.")
    }

    @Test(arguments: ["localhost:3000", "acme.com/billing", "https://acme.com/billing", "acme.com?x=1", "acme.com#x"])
    func aNewDomainRuleNarrowerThanADomainIsRefused(pattern: String) {
        let why = rule(.domain, pattern).refusal
        #expect(why?.contains("covers every page and port") == true, "\(why ?? "accepted")")
    }

    @Test(arguments: ["acme.com", "*.acme.com", ".acme.com", "https://acme.com", "https://acme.com/", "https://acme.com:443/", "localhost"])
    func aPlainDomainIsAccepted(pattern: String) { #expect(rule(.domain, pattern).refusal == nil) }

    @Test(arguments: ["https:/acme.com", "https:acme.com", "http:\\\\acme.com", "ftp://acme.com", "file:///etc"])
    func aStartThatCanNeverMatchIsRefused(pattern: String) {
        #expect(rule(.startsWith, pattern).refusal?.contains("http:// or https://") == true)
    }

    @Test(arguments: ["acme.com/x", "localhost:3000/x", "https://acme.com/login?next=ftp://x", "http://acme.com"])
    func aUsableStartIsAccepted(pattern: String) { #expect(rule(.startsWith, pattern).refusal == nil) }

    @Test(arguments: ["münchen.de", "xn--mnchen-3ya.de", "https://münchen.de/x"])
    func anInternationalDomainSaysWhyItIsRefused(pattern: String) {
        for kind in [Rule.Kind.domain, .startsWith] {
            #expect(rule(kind, pattern).refusal?.contains("letters outside a to z") == true)
        }
    }
}

@Suite struct LinkReadingTests {
    /// WHATWG reads an IPv6 address; letters and colons alone aren't one.
    @Test(arguments: ["[:]", "[:::]", "[1:2]", "[1:2:3:4:5:6:7:8:9]", "[12345::]", "[1::2::3]", "[::1.2.3]", "[::1.2.3.256]", "[fe80::1%25en0]"])
    func whatIsNotAnIPv6AddressIsUnroutable(host: String) {
        if case .unroutable = LinkParser.parse("http://\(host)/") { return }
        Issue.record("\(host) parsed as \(LinkParser.parse("http://\(host)/"))")
    }

    @Test(arguments: [
        ("[::1]", "[::1]"), ("[0:0:0:0:0:0:0:1]", "[::1]"), ("[2001:DB8:0:0:1:0:0:1]", "[2001:db8::1:0:0:1]"),
        ("[::ffff:1.2.3.4]", "[::ffff:102:304]"), ("[1:0:2:3:4:5:6:7]", "[1:0:2:3:4:5:6:7]"), ("[::]", "[::]"), ("[1::]", "[1::]"),
    ])
    func anIPv6AddressIsWrittenAsABrowserWritesIt(raw: String, host: String) { #expect(web("http://\(raw):8080/").host == host) }

    @Test(arguments: ["https:/münchen.de/x", "https:münchen.de/x", "https:\\\\münchen.de/x", "https:\\/münchen.de/x"])
    func aHostItCantReadOpensHoweverTheSlashesAreWritten(raw: String) {
        let d = router([]).decide(raw)
        guard case .open(_, let argument) = d.action else { Issue.record("\(raw): \(d.reason)"); return }
        #expect(argument == "https://münchen.de/x")
    }

    /// The tester says "opens" only for what the launch accepts.
    @Test(arguments: ["file:/etc/hosts", "file:///etc/hosts", "file:etc", "file:///a\u{1}b", "https://münchen.de/\u{1}", "https://a.com/\u{1}", "https:", "https://"])
    func whatTheTesterOpensTheLaunchOpens(raw: String) {
        let d = router([]).decide(raw)
        guard case .open(let p, let argument) = d.action else { return }
        guard case .success = LaunchPlan.make(profile: p, argument: argument, catalog: catalog, ownBundleId: "x") else {
            Issue.record("\(raw.debugDescription) opens by the router, refused by the launch"); return
        }
    }

    @Test func aFileLinkWithOneSlashOpens() {
        guard case .open(_, let a) = router([]).decide("file:/etc/hosts").action else { Issue.record("refused"); return }
        #expect(a == "file:///etc/hosts")
    }
}

@Suite struct RoutedTabFragmentTests {
    typealias W = RoutedTab.Window
    typealias T = RoutedTab.Tab

    func find(_ link: String, _ tabs: [T], saved: [SavedLink] = [], holds: LinkHolds = LinkHolds()) -> RoutedTab.Hit? {
        RoutedTab.find(link: link, windows: [W(id: 1, focused: true, tabs: tabs)], savedLinks: saved, holds: holds)
    }

    @Test func aPlaceInThePageIsLoadedInTheTab() {
        let t = [T(id: 10, url: "https://github.com/a/b/pull/1/#top")]
        // The tab's own address with the link's place, so the page isn't loaded again.
        #expect(find("https://github.com/a/b/pull/1#issuecomment-5", t) == RoutedTab.Hit(tab: 10, load: "https://github.com/a/b/pull/1/#issuecomment-5"))
        #expect(find("https://github.com/a/b/pull/1#top", t) == RoutedTab.Hit(tab: 10, load: nil))
        #expect(find("https://github.com/a/b/pull/1", t) == RoutedTab.Hit(tab: 10, load: nil))
        #expect(find("https://github.com/a/b/pull/1#", t) == RoutedTab.Hit(tab: 10, load: nil))
    }

    @Test func aTabAlreadyAtThePlaceComesFirst() {
        let t = [T(id: 10, url: "https://app.example/#/a", active: true), T(id: 11, url: "https://app.example/#/b")]
        #expect(find("https://app.example/#/b", t) == RoutedTab.Hit(tab: 11, load: nil))
        #expect(find("https://app.example/#/c", t) == RoutedTab.Hit(tab: 10, load: "https://app.example/#/c"))
    }

    /// A tab a saved link holds may be anywhere by now. Sending it to the
    /// link's place would leave the page it shows, so the link opens as usual,
    /// unless the saved link names that very place.
    @Test func aHeldTabElsewhereIsNotSentAway() {
        let mail = SavedLink(title: "Mail", url: "https://mail.example/#inbox")
        var holds = LinkHolds()
        holds.hold(10, for: mail.id)
        let t = [T(id: 10, url: "https://mail.example/u/0/draft")]
        #expect(find("https://mail.example/#inbox/42", t, saved: [mail], holds: holds) == nil)
        #expect(find("https://mail.example/#inbox", t, saved: [mail], holds: holds) == RoutedTab.Hit(tab: 10, load: nil))
        #expect(find("https://mail.example/", t, saved: [mail], holds: holds) == RoutedTab.Hit(tab: 10, load: nil))
    }
}
