import Foundation
import Testing
@testable import BetterlinkCore

private let chrome = Browser.known(bundleId: "com.google.Chrome")!

@Suite struct AgentFixesTests {
    func folder(_ c: RuleStore.Contents = .init(profiles: [primary, work])) throws -> SettingsFolder {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("bl-fixes-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let f = SettingsFolder(directory: d)
        try RuleStore(folder: f).save(c)
        return f
    }

    func run(_ command: String, _ input: [String: Any], _ f: SettingsFolder, installed: [Browser] = [.brave], ask: ModifierKeys = []) -> AgentResponse {
        Agent.run(command, input: input, env: AgentEnvironment(folder: f, installed: installed, askWhereKeys: ask))
    }

    func data(_ r: AgentResponse) -> [String: Any] { r.data as? [String: Any] ?? [:] }
    func contents(_ f: SettingsFolder) throws -> RuleStore.Contents { try RuleStore(folder: f).load() }

    // MARK: Rules

    @Test func aRuleThatCoversMoreThanItReadsIsRefused() throws {
        let f = try folder()
        #expect(run("rules.add", ["kind": "domain", "pattern": "localhost:3000", "profile": "Work"], f).error?.contains("URLs starting with") == true)
        #expect(run("rules.add", ["kind": "startsWith", "pattern": "localhost:3000", "profile": "Work"], f).ok)
    }

    /// A rule saved before is only held to it when its pattern or kind changes.
    @Test func anOldRuleCanStillBePointedElsewhere() throws {
        let old = Rule(kind: .domain, pattern: "acme.com/x", profile: "Profile 1")
        let f = try folder(.init(rules: [old], profiles: [primary, work]))
        #expect(run("rules.update", ["id": old.id.uuidString, "profile": "Primary"], f).ok)
        #expect(!run("rules.update", ["id": old.id.uuidString, "pattern": "acme.com/y"], f).ok)
    }

    @Test func savingWhatDoesNothingHereSaysSo() throws {
        let other = BrowserProfile(browser: chrome.bundleId, directory: "Default", name: "Client", color: nil)
        let f = try folder(.init(profiles: [primary, work, other]))
        for (command, input) in [("rules.add", ["kind": "domain", "pattern": "a.com"]), ("keys.add", ["keys": "control,option"]), ("fallback.set", [:])] as [(String, [String: Any])] {
            let note = data(run(command, input.merging(["profile": "Client"]) { a, _ in a }, f))["note"] as? String
            #expect(note?.contains("Google Chrome isn't installed on this Mac") == true, "\(command): \(note ?? "no note")")
            #expect(data(run(command, input.merging(["profile": "Work", "keys": "option,shift"]) { _, b in b }, f))["note"].map { ($0 as? String)?.contains("installed") } != true)
        }
    }

    @Test func theSameRuleAgainSaysSo() throws {
        let f = try folder()
        let rule = ["kind": "domain", "pattern": "a.com", "profile": "Work"]
        #expect(data(run("rules.add", rule, f))["note"] == nil)
        #expect((data(run("rules.add", rule, f))["note"] as? String)?.contains("Rule 1 has the same") == true)
    }

    @Test func nothingToChangeIsRefused() throws {
        let rule = Rule(kind: .domain, pattern: "a.com", profile: "Profile 1"), keys = ModifierRule(keys: [.control, .option], profile: "Profile 1")
        let f = try folder(.init(rules: [rule], profiles: [primary, work], modifierRules: [keys]))
        #expect(run("rules.update", ["id": rule.id.uuidString], f).error?.contains("Nothing to change") == true)
        #expect(run("keys.update", ["id": keys.id.uuidString], f).error?.contains("Nothing to change") == true)
        #expect(run("profiles.update", ["browser": "Brave", "directory": "Default"], f).error?.contains("Nothing to change") == true)
    }

    @Test func textLosesItsTrailingNewline() throws {
        let f = try folder()
        #expect(run("rules.add", ["kind": "contains", "pattern": "invoice\n", "profile": "Work\n"], f).ok)
        #expect(try contents(f).rules.first?.pattern == "invoice")
    }

    @Test func aProfileOfAnotherBrowserIsPointedTo() throws {
        let rule = Rule(kind: .domain, pattern: "a.com", profile: "Profile 1")
        let other = BrowserProfile(browser: chrome.bundleId, directory: "Default", name: "Client", color: nil)
        let f = try folder(.init(rules: [rule], profiles: [primary, work, other]))
        #expect(run("rules.update", ["id": rule.id.uuidString, "profile": "Client"], f).error?.contains("--browser \"Google Chrome\"") == true)
    }

    // MARK: Keys

    @Test func aClashNamesTheOtherRule() throws {
        let a = ModifierRule(keys: [.control, .option], profile: "Profile 1"), b = ModifierRule(keys: [.option, .command], profile: "Profile 1")
        let f = try folder(.init(profiles: [primary, work], modifierRules: [a, b]))
        #expect(run("keys.update", ["id": a.id.uuidString, "keys": "option,command"], f).error?.contains("rule 2") == true)
        #expect(run("keys.update", ["id": b.id.uuidString, "keys": "control,option"], f).error?.contains("rule 1") == true)
    }

    @Test func askWheresKeysAreTaken() throws {
        let old = ModifierRule(keys: [.option, .shift], profile: "Profile 1")
        let f = try folder(.init(profiles: [primary, work], modifierRules: [old]))
        let ask: ModifierKeys = [.option, .shift]
        #expect(run("keys.add", ["keys": "option,shift,command", "profile": "Work"], f, ask: ask).ok)
        // Saved that way already, it can still be pointed elsewhere.
        #expect(run("keys.update", ["id": old.id.uuidString, "profile": "Primary"], f, ask: ask).ok)
        let g = try folder()
        #expect(run("keys.add", ["keys": "option+shift", "profile": "Work"], g, ask: ask).error?.contains("Ask Where") == true)
        #expect(try contents(g).modifierRules == nil)
    }

    @Test func theTesterSaysAskWhereWouldAsk() throws {
        let f = try folder(.init(rules: [Rule(kind: .domain, pattern: "a.com", profile: "Profile 1")], profiles: [primary, work]))
        let asked = data(run("test", ["link": "https://a.com/", "keys": "option,shift"], f, ask: [.option, .shift]))
        #expect(asked["asks"] as? Bool == true)
        #expect((asked["reason"] as? String)?.contains("Holding ⌥⇧ asks where") == true)
        #expect(asked["profile"] as? String == "Profile 1")
        #expect(data(run("test", ["link": "https://a.com/"], f, ask: [.option, .shift]))["asks"] as? Bool == false)
        #expect(data(run("test", ["link": "file:///a.html", "keys": "option,shift"], f, ask: [.option, .shift]))["asks"] as? Bool == false)
    }

    @Test func keysAreReadTheSameEverywhere() {
        for v in ["option,shift", "option+shift", "⌥⇧", ["option+shift"], ["option", "shift"]] as [Any] {
            #expect(ModifierKeys(parsing: v) == [.option, .shift], "\(v)")
        }
        #expect(ModifierKeys(parsing: ["hyper"]) == nil)
        #expect(ModifierKeys(parsing: 3) == nil)
        #expect(ModifierKeys(parsing: [String]()) == [])
    }

    // MARK: Profiles

    @Test func aColorIsSixHexDigits() throws {
        let f = try folder()
        #expect(!run("profiles.update", ["browser": "Brave", "directory": "Default", "color": "+12345"], f).ok)
        #expect(run("profiles.update", ["browser": "Brave", "directory": "Default", "color": "#12345f"], f).ok)
    }

    @Test func theProfileTheFallbackUsesStays() throws {
        let f = try folder() // no fallback chosen: Brave's Default is used
        #expect(run("profiles.remove", ["browser": "Brave", "directory": "Default"], f).error?.contains("unmatched links open") == true)
        #expect(run("profiles.remove", ["browser": "Brave", "directory": "Profile 1"], f).ok)
    }

    @Test func renamingAProfileUpdatesConfigTsTypes() throws {
        let f = try folder()
        #expect(run("config.init", [:], f).ok)
        #expect(run("profiles.update", ["browser": "Brave", "directory": "Profile 1", "name": "Office"], f).ok)
        #expect(try String(contentsOf: f.declarationsFile, encoding: .utf8).contains("\"Office\""))
    }

    @Test func statusCountsTheProfilesTheListShows() throws {
        let f = try folder(.init())
        let safari = Browser.known(bundleId: "com.apple.Safari")!
        #expect(data(run("status", [:], f, installed: [safari]))["profiles"] as? Int == (run("profiles.list", [:], f, installed: [safari]).data as? [Any])?.count)
    }

    @Test func aFirefoxProfileNamesItsOption() throws {
        let f = try folder()
        let r = run("profiles.add", ["browser": "Firefox", "name": "Work", "directory": "-x"], f)
        #expect(r.error?.contains("about:profiles") == true && r.error?.contains("--directory") == true)
    }
}

@Suite struct ProfileRefreshTests {
    func p(_ dir: String, _ name: String, _ color: UInt32? = nil, ownName: Bool? = nil, ownColor: Bool? = nil) -> BrowserProfile {
        BrowserProfile(directory: dir, name: name, color: color, ownName: ownName, ownColor: ownColor)
    }

    @Test func namesAndColorsChosenHereStay() {
        let edited = BrowserProfile.markingEdits([p("Default", "Mine", 1), p("Profile 1", "Work", 9)], since: [p("Default", "Person 1", 1), p("Profile 1", "Work", 2)])
        let r = BrowserProfile.refresh(edited, with: [p("Default", "Person 1", 3), p("Profile 1", "Work 2", 2)])
        // Only what was chosen here stays; the rest follows the browser.
        #expect(r.profiles.map(\.name) == ["Mine", "Work 2"])
        #expect(r.profiles.map(\.color) == [3, 9])
        #expect(r.renamed.map(\.name) == ["Work"])
        // And again, so the next refresh keeps them too.
        #expect(BrowserProfile.refresh(r.profiles, with: [p("Default", "Person 1", 3), p("Profile 1", "Work 2", 2)]).profiles == r.profiles)
        // The browser agrees: it is the browser's name again.
        #expect(BrowserProfile.refresh(r.profiles, with: [p("Default", "Mine", 3)]).profiles.first?.ownName == nil)
    }

    /// Dia's script looks a profile up by name: a name of our own would miss it.
    @Test func aDiaNameFollowsDia() {
        let dia = "company.thebrowser.dia"
        let saved = BrowserProfile(browser: dia, directory: "Default", name: "Mine", color: 7, ownName: true, ownColor: true)
        let r = BrowserProfile.refresh([saved], with: [BrowserProfile(browser: dia, directory: "Default", name: "Primary", color: nil)])
        #expect(r.profiles == [BrowserProfile(browser: dia, directory: "Default", name: "Primary", color: 7, ownColor: true)])
        #expect(Router.renameHint("Dia") == "rename one in Dia")
    }

    @Test func aProfileInUseIsKeptAndReported() {
        var c = RuleStore.Contents(rules: [Rule(kind: .domain, pattern: "a.com", profile: "Profile 1")],
                                   profiles: [p("Default", "A"), p("Profile 1", "Old"), p("Profile 2", "Unused"),
                                              BrowserProfile(browser: "org.mozilla.firefox", directory: "x", name: "x", color: nil)])
        c.fallback = ProfileRef(browser: Browser.brave.bundleId, directory: "Default")
        let r = BrowserProfile.refresh(c.profiles!, with: [p("Default", "A")], keep: c.uses)
        #expect(r.profiles.map(\.name) == ["x", "A", "Old"])
        #expect(r.kept.map(\.name) == ["Old"] && r.dropped.map(\.name) == ["Unused"])
        let report = Agent.importReport(r, imported: 1)
        #expect((report["note"] as? String)?.contains("Brave Old (Profile 1)") == true)
    }

    @Test func profilesSavedBeforeTheMarksLoadAndStayAsWritten() throws {
        let old = #"{"browser":"com.brave.Browser","directory":"Default","name":"A"}"#
        let q = try JSONDecoder().decode(BrowserProfile.self, from: Data(old.utf8))
        #expect(q.ownName == nil)
        #expect(!String(decoding: try JSONEncoder().encode(q), as: UTF8.self).contains("own"))
    }
}
