import Foundation
import Testing
@testable import BetterlinkCore

/// betterlink Pro: who has it, what it gates, and the license commands.
struct ProLicenseTests {
    let day: TimeInterval = 86_400
    let start = Date(timeIntervalSince1970: 1_800_000_000)
    let key32 = Data(repeating: 7, count: 32).base64EncodedString()

    func record(checked: Date) -> ProLicenseRecord {
        ProLicenseRecord(key: "BETTERLINK-1234-ABCD", activationID: "act-1", email: "a@example.com", validatedAt: checked)
    }

    // MARK: Builds

    @Test func onlyTheWebsiteDownloadNeedsALicense() {
        #expect(ProEdition(info: ["SUPublicEDKey": key32]) == .included)
        #expect(ProEdition(info: ["SUPublicEDKey": key32, "BetterlinkNeedsLicense": false]) == .included)
        #expect(ProEdition(info: ["SUPublicEDKey": key32, "BetterlinkNeedsLicense": true]) == .website)
        #expect(ProEdition(info: ["SUPublicEDKey": "", "BetterlinkNeedsLicense": true]) == .source)  // make install empties it
        #expect(ProEdition(info: [:]) == .source)
    }

    /// The repository's Info.plist is the GitHub and Homebrew edition;
    /// scripts/release.sh adds the license key to the website's copy only.
    @Test func theShippedInfoPlistIncludesPro() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let data = try Data(contentsOf: root.appendingPathComponent("Info.plist"))
        let info = try #require(try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        #expect(ProEdition(info: info) == .included)
        let script = try String(contentsOf: root.appendingPathComponent("scripts/release.sh"), encoding: .utf8)
        #expect(script.contains("Add :\(ProEdition.needsLicenseKey) bool true"))
    }

    /// No trial, no end date, and an old license or none changes nothing.
    @Test func aReleaseFromGitHubOrHomebrewHasPro() {
        var s = ProState(firstSeen: start)
        #expect(ProLicense.access(s, now: start + 400 * day, edition: .included) == .included)
        s.license = record(checked: start)
        #expect(ProLicense.access(s, now: start + 400 * day, edition: .included) == .included)
        #expect(ProAccess.included.isPro)
    }

    @Test func aBuildFromSourceHasPro() {
        #expect(ProLicense.access(ProState(), now: start, edition: .source) == .sourceBuild)
        #expect(ProAccess.sourceBuild.isPro)
    }

    // MARK: Trial

    @Test func theTrialRunsFourteenDaysFromTheFirstRun() {
        let s = ProLicense.noteFirstRun(ProState(), now: start, settingsExisted: false)
        #expect(!s.founding)
        #expect(ProLicense.access(s, now: start, edition: .website) == .trial(daysLeft: 14))
        #expect(ProLicense.access(s, now: start + 13.5 * day, edition: .website) == .trial(daysLeft: 1))
        #expect(ProLicense.access(s, now: start + 14 * day, edition: .website) == .standard)
        #expect(!ProAccess.standard.isPro)
    }

    @Test func theFirstRunIsNotedOnce() {
        let s = ProLicense.noteFirstRun(ProState(), now: start, settingsExisted: false)
        let again = ProLicense.noteFirstRun(s, now: start + 30 * day, settingsExisted: true)
        #expect(again == s)
    }

    /// A Mac that had betterlink set up before Pro existed keeps Pro.
    @Test func existingSettingsMakeAFoundingUser() {
        let s = ProLicense.noteFirstRun(ProState(), now: start, settingsExisted: true)
        #expect(s.founding)
        #expect(ProLicense.access(s, now: start + 400 * day, edition: .website) == .founding)
    }

    @Test func settingsExistWhenRulesOrTheSidebarDoOrAFolderWasChosen() throws {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("bl-pro-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        let f = SettingsFolder(directory: d)
        #expect(!ProLicense.settingsExist(in: f, chosenFolder: false))
        #expect(ProLicense.settingsExist(in: f, chosenFolder: true))
        try Data("{}".utf8).write(to: d.appendingPathComponent("sidebar.json"))
        #expect(ProLicense.settingsExist(in: f, chosenFolder: false))
    }

    // MARK: License

    @Test func aLicenseKeepsWorkingOfflineForThirtyDays() {
        var s = ProLicense.noteFirstRun(ProState(), now: start, settingsExisted: false)
        s.license = record(checked: start + 20 * day)
        #expect(ProLicense.access(s, now: start + 40 * day, edition: .website) == .licensed(email: "a@example.com"))
        #expect(ProLicense.access(s, now: start + 51 * day, edition: .website) == .standard)
    }

    @Test func aLicenseIsCheckedAgainAfterAWeek() {
        let s = ProState(firstSeen: start, license: record(checked: start))
        #expect(!ProLicense.needsValidation(s, now: start + 6 * day))
        #expect(ProLicense.needsValidation(s, now: start + 7 * day))
        #expect(!ProLicense.needsValidation(ProState(firstSeen: start), now: start + 70 * day))
    }

    /// Only Polar saying the key is no good ends a license; no answer never does.
    @Test func refreshKeepsTheLicenseUnlessPolarRevokesIt() {
        let s = ProState(firstSeen: start, license: record(checked: start))
        let later = start + 8 * day
        let good = PolarLicense.refresh(s, now: later) { r in var r = r; r.validatedAt = later; return .success(r) }
        #expect(good.license?.validatedAt == later)
        let offline = PolarLicense.refresh(s, now: later) { _ in .failure(.unreachable("")) }
        #expect(offline == s)
        let revoked = PolarLicense.refresh(s, now: later) { _ in .failure(.invalidKey("")) }
        #expect(revoked.license == nil)
        // Not due yet: Polar isn't asked.
        let early = PolarLicense.refresh(s, now: start + day) { _ in Issue.record("asked too early"); return .failure(.invalidKey("")) }
        #expect(early == s)
    }

    @Test func theKeyIsShownWithItsEndOnly() {
        #expect(record(checked: start).shownKey == "…-ABCD")
    }

    @Test func storedStateRoundTrips() {
        let d = UserDefaults(suiteName: "bl-pro-\(UUID().uuidString)")!
        #expect(ProLicense.load(d) == ProState())
        let s = ProState(firstSeen: start, founding: false, license: record(checked: start))
        ProLicense.save(s, in: d)
        #expect(ProLicense.load(d) == s)
    }

    // MARK: Polar

    @Test func requestsCarryOnlyTheKeyTheOrganizationAndTheActivation() throws {
        let r = PolarLicense.activateRequest(key: "K", label: PolarLicense.label(model: "Mac15,3"))
        #expect(r.httpMethod == "POST")
        #expect(r.url?.absoluteString == "https://api.polar.sh/v1/customer-portal/license-keys/activate")
        #expect(r.value(forHTTPHeaderField: "Authorization") == nil)
        let body = try #require(JSONSerialization.jsonObject(with: r.httpBody ?? Data()) as? [String: String])
        #expect(body == ["key": "K", "organization_id": PolarLicense.organizationID, "label": "betterlink on Mac15,3"])
        let v = try #require(JSONSerialization.jsonObject(with: PolarLicense.validateRequest(key: "K", activationID: "A").httpBody ?? Data()) as? [String: String])
        #expect(v == ["key": "K", "organization_id": PolarLicense.organizationID, "activation_id": "A"])
    }

    @Test func everyRequestPinsThePolarAPIVersion() {
        let requests = [
            PolarLicense.activateRequest(key: "K", label: "L"),
            PolarLicense.validateRequest(key: "K", activationID: "A"),
            PolarLicense.deactivateRequest(key: "K", activationID: "A"),
        ]
        for r in requests { #expect(r.value(forHTTPHeaderField: "Polar-Version") == "2026-10") }
    }

    @Test func pastedKeysAreCleaned() {
        #expect(PolarLicense.cleanKey("  \"BL-1234\"\n") == "BL-1234")
        #expect(PolarLicense.cleanKey("two words") == nil)
        #expect(PolarLicense.cleanKey("   ") == nil)
    }

    @Test func activateAnswersAreRead() {
        let ok = Data(#"{"id":"act-9","license_key":{"status":"granted","customer":{"email":"b@example.com"}}}"#.utf8)
        guard case .success(let r) = PolarLicense.parseActivate(status: 200, data: ok, key: "K", now: start) else {
            Issue.record("not activated"); return
        }
        #expect(r == ProLicenseRecord(key: "K", activationID: "act-9", email: "b@example.com", validatedAt: start))
        let full = Data(#"{"error":"NotPermitted","detail":"License key activation limit reached"}"#.utf8)
        #expect(PolarLicense.parseActivate(status: 403, data: full, key: "K", now: start) == .failure(.limitReached("")))
        #expect(PolarLicense.parseActivate(status: 404, data: notFound, key: "K", now: start) == .failure(.invalidKey("")))
        #expect(PolarLicense.parseActivate(status: 500, data: Data(), key: "K", now: start) == .failure(.unreachable("Polar answered 500.")))
    }

    @Test func validateAnswersAreRead() {
        let r = record(checked: start)
        let later = start + 8 * day
        let ok = Data(#"{"status":"granted","customer":{"email":"c@example.com"}}"#.utf8)
        guard case .success(let n) = PolarLicense.parseValidate(status: 200, data: ok, record: r, now: later) else {
            Issue.record("not valid"); return
        }
        #expect(n.validatedAt == later && n.email == "c@example.com")
        #expect(PolarLicense.parseValidate(status: 404, data: notFound, record: r, now: later) == .failure(.invalidKey("")))
        #expect(PolarLicense.parseValidate(status: 503, data: Data(), record: r, now: later) == .failure(.unreachable("Polar answered 503.")))
    }

    /// What Polar answers for a key or activation it doesn't have.
    let notFound = Data(#"{"error":"ResourceNotFound","detail":"Not found"}"#.utf8)

    /// A hotel's sign-in page or an address that moved also answers 404: only
    /// Polar's own words end a license.
    @Test func a404ThatIsntPolarsKeepsTheLicense() {
        let r = record(checked: start)
        for body in ["", "<html>404</html>", #"{"detail":"Not Found"}"#, "[]"] {
            let data = Data(body.utf8), later = start + 8 * day
            #expect(PolarLicense.parseValidate(status: 404, data: data, record: r, now: later) == .failure(.unreachable("Polar answered 404.")), "\(body)")
            #expect(PolarLicense.parseActivate(status: 404, data: data, key: "K", now: later) == .failure(.unreachable("Polar answered 404.")), "\(body)")
            let kept = PolarLicense.refresh(ProState(license: r), now: later) { PolarLicense.parseValidate(status: 404, data: data, record: $0, now: later) }
            #expect(kept.license == r)
        }
    }

    /// The key that is on this Mac already is checked, not activated again.
    @Test func theSameKeyAgainUsesNoSecondActivation() {
        let suite = "bl-pro-again-\(UUID().uuidString)", d = UserDefaults(suiteName: suite)!
        defer { d.removePersistentDomain(forName: suite) }
        let here = ProLicenseRecord(key: "K-1", activationID: "act-1", email: nil, validatedAt: start)
        var answer: Result<ProLicenseRecord, PolarLicense.Failure> = .failure(.unreachable(""))
        var activated = 0
        func activate() -> Result<[String: Any], ProAgent.Refusal> {
            ProAgent.run("license.activate", input: ["key": " K-1 "], context: .init(
                defaults: d, edition: .website, now: start + day, model: "Mac",
                activate: { k, _ in activated += 1; return .success(ProLicenseRecord(key: k, activationID: "act-2", email: nil, validatedAt: start + day)) },
                deactivate: { _ in Issue.record("freed its own activation"); return true },
                validate: { _ in answer }))
        }
        ProLicense.save(ProState(license: here), in: d)
        // Polar out of reach: said, and the license stays as it is.
        guard case .failure = activate() else { Issue.record("said ok"); return }
        #expect(ProLicense.load(d).license == here && activated == 0)
        var checked = here
        checked.validatedAt = start + day
        answer = .success(checked)
        _ = activate()
        #expect(ProLicense.load(d).license == checked && activated == 0)
        // Freed in the Polar portal: a new activation is the way back.
        answer = .failure(.invalidKey(""))
        _ = activate()
        #expect(ProLicense.load(d).license?.activationID == "act-2" && activated == 1)
    }

    // MARK: Gates

    func library(_ names: [String]) -> SidebarLibrary {
        SidebarLibrary(profiles: names.map { SidebarProfile(name: $0) })
    }

    @Test func standardAddsUpToThreeSidebarProfiles() {
        #expect(ProLicense.canAddSidebarProfile(count: 2, access: .standard))
        #expect(!ProLicense.canAddSidebarProfile(count: 3, access: .standard))
        #expect(ProLicense.canAddSidebarProfile(count: 3, access: .trial(daysLeft: 3)))
        var lib = library(["A", "B", "C"])
        let before = lib
        _ = lib.addProfile(named: "D")
        #expect(ProLicense.editProblem(before: before, after: lib, access: .standard) == ProLicense.refusal(.moreSidebarProfiles))
        #expect(ProLicense.editProblem(before: before, after: lib, access: .licensed(email: nil)) == nil)
        // An import may add them; they are then locked like the rest.
        #expect(ProLicense.editProblem(before: before, after: lib, access: .standard, allowingNewProfiles: true) == nil)
    }

    /// Past the third, a Sidebar Profile keeps what it has but can't be
    /// changed without Pro; deleting it, linking browser profiles and what
    /// betterlink updates by itself stay free.
    @Test func profilesPastTheThirdAreLockedWithoutPro() {
        var lib = library(["A", "B", "C", "D"])
        lib.profiles[3].items = [.folder(SidebarFolder(name: "F", items: [.link(SavedLink(title: "x", url: "https://x.example/"))]))]
        let before = lib
        let d = lib.profiles[3].id

        var renamed = lib
        renamed.update(d) { $0.name = "Dee" }
        #expect(ProLicense.editProblem(before: before, after: renamed, access: .standard) != nil)
        #expect(ProLicense.editProblem(before: before, after: renamed, access: .founding) == nil)

        var added = lib
        added.update(d) { $0.addFavorite(SavedLink(title: "y", url: "https://y.example/")) }
        #expect(ProLicense.editProblem(before: before, after: added, access: .standard) != nil)

        var folded = lib
        folded.update(d) { $0.setAllExpanded(false) }
        #expect(ProLicense.editProblem(before: before, after: folded, access: .standard) == nil)

        var linked = lib
        linked.link(ProfileRef(browser: "com.google.Chrome", directory: "Default"), to: d)
        #expect(ProLicense.editProblem(before: before, after: linked, access: .standard) == nil)

        // An import may refill a Sidebar Profile it made, locked or not.
        #expect(ProLicense.editProblem(before: before, after: renamed, access: .standard, allowingNewProfiles: true) == nil)

        var removed = lib
        removed.removeProfile(d)
        #expect(ProLicense.editProblem(before: before, after: removed, access: .standard) == nil)

        // The first three stay free.
        var first = lib
        first.update(lib.profiles[0].id) { $0.name = "Ay" }
        #expect(ProLicense.editProblem(before: before, after: first, access: .standard) == nil)
    }

    @Test func themesNeedPro() {
        let lib = library(["A"])
        var themed = lib
        var t = SidebarTheme.standard
        t.opacity = 0.5
        themed.update(lib.profiles[0].id) { $0.look = t }
        #expect(ProLicense.editProblem(before: lib, after: themed, access: .standard) == ProLicense.refusal(.profileThemes))
        #expect(ProLicense.editProblem(before: lib, after: themed, access: .trial(daysLeft: 1)) == nil)
        // Back to the standard theme is always allowed, and a theme set during
        // the trial is kept on file (only drawn with Pro).
        #expect(ProLicense.editProblem(before: themed, after: lib, access: .standard) == nil)
        var renamed = themed
        renamed.update(lib.profiles[0].id) { $0.name = "Ay" }
        #expect(ProLicense.editProblem(before: themed, after: renamed, access: .standard) == nil)
        #expect(ProLicense.theme(of: themed.profiles[0], access: .standard) == .standard)
        #expect(ProLicense.theme(of: themed.profiles[0], access: .founding) == t)
    }

    /// Importing from Arc is free (README), so a Space with a color comes in
    /// after the trial too. Its color is kept on file and drawn with Pro.
    @Test func anArcSpaceWithAColorImportsWithoutPro() throws {
        var red = ImportedSidebar(name: "Red", favorites: [SavedLink(title: "r", url: "https://r.example/")], source: "arc:1")
        red.theme = SidebarTheme(color: .custom(0xF25E6B))
        let before = library(["A"])
        var after = before
        let id = after.addProfiles([red])[0]
        #expect(ProLicense.editProblem(before: before, after: after, access: .standard, allowingNewProfiles: true) == nil)
        let made = try #require(after.profiles.first { $0.id == id })
        #expect(made.look.color == .custom(0xF25E6B))
        #expect(ProLicense.theme(of: made, access: .standard) == .standard)

        // Importing it again refills it.
        var again = after
        red.favorites.append(SavedLink(title: "s", url: "https://s.example/"))
        again.addProfiles([red], replacing: true)
        #expect(ProLicense.editProblem(before: after, after: again, access: .standard, allowingNewProfiles: true) == nil)

        // Deleted by mistake, Undo brings it back.
        #expect(ProLicense.editProblem(before: before, after: after, access: .standard) == nil)

        // Picking another color for it is still Pro.
        var recolored = after
        recolored.update(id) { $0.look = SidebarTheme(color: .custom(0x00FF00)) }
        #expect(ProLicense.editProblem(before: after, after: recolored, access: .standard) == ProLicense.refusal(.profileThemes))
    }

    @Test func theCommandLineRefusesAFourthSidebarProfileWithoutPro() throws {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("bl-pro-agent-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let f = SettingsFolder(directory: d)
        func call(_ c: String, _ input: [String: Any], _ access: ProAccess) -> AgentResponse {
            Agent.run(c, input: input, env: AgentEnvironment(folder: f, installed: [], proAccess: access))
        }
        #expect(call("sidebar.profiles.add", ["name": "B"], .standard).ok)
        #expect(call("sidebar.profiles.add", ["name": "C"], .standard).ok)
        let fourth = call("sidebar.profiles.add", ["name": "D"], .standard)
        #expect(!fourth.ok)
        #expect(fourth.error?.contains("betterlink Pro") == true)
        #expect(call("sidebar.profiles.add", ["name": "D"], .trial(daysLeft: 2)).ok)
        #expect(!call("sidebar.profiles.rename", ["profile": "D", "name": "E"], .standard).ok)
        #expect(call("sidebar.profiles.rename", ["profile": "B", "name": "Bee"], .standard).ok)
        #expect(!call("sidebar.profiles.theme", ["profile": "Bee", "opacity": 50], .standard).ok)
        #expect(call("sidebar.profiles.theme", ["profile": "Bee", "opacity": 50], .founding).ok)
    }

    // MARK: Commands

    func context(_ edition: ProEdition = .website, defaults: UserDefaults,
                 activate: @escaping (String, String) -> Result<ProLicenseRecord, PolarLicense.Failure> = { _, _ in .failure(.unreachable("")) },
                 deactivate: @escaping (ProLicenseRecord) -> Bool = { _ in true }) -> ProAgent.Context {
        ProAgent.Context(defaults: defaults, edition: edition, now: start, model: "Mac15,3",
                         activate: activate, deactivate: deactivate)
    }

    @Test func licenseCommandsActivateAndDeactivate() throws {
        let d = UserDefaults(suiteName: "bl-pro-\(UUID().uuidString)")!
        ProLicense.save(ProState(firstSeen: start - 20 * day), in: d)
        var sent: (String, String)?
        let c = context(defaults: d, activate: { k, m in sent = (k, m); return .success(ProLicenseRecord(key: k, activationID: "a1", email: "e@example.com", validatedAt: self.start)) })
        guard case .success(let before) = ProAgent.run("license.status", input: [:], context: c) else { Issue.record("status"); return }
        #expect(before["access"] as? String == "standard")
        guard case .success(let after) = ProAgent.run("license.activate", input: ["key": " BL-77 "], context: c) else { Issue.record("activate"); return }
        #expect(sent?.0 == "BL-77" && sent?.1 == "Mac15,3")
        #expect(after["access"] as? String == "licensed")
        #expect(ProLicense.load(d).license?.activationID == "a1")
        guard case .success = ProAgent.run("license.deactivate", input: [:], context: c) else { Issue.record("deactivate"); return }
        #expect(ProLicense.load(d).license == nil)
        guard case .failure(let none) = ProAgent.run("license.deactivate", input: [:], context: c) else { Issue.record("deactivated twice"); return }
        #expect(none.message == "No license key is active on this Mac.")
    }

    @Test(arguments: [(ProEdition.source, "built from source"), (.included, "GitHub or Homebrew")])
    func whereProIsIncludedNoKeyIsNeeded(edition: ProEdition, says: String) {
        let d = UserDefaults(suiteName: "bl-pro-\(UUID().uuidString)")!
        let c = context(edition, defaults: d, activate: { _, _ in Issue.record("Polar asked"); return .failure(.unreachable("")) })
        guard case .failure(let r) = ProAgent.run("license.activate", input: ["key": "K"], context: c) else { Issue.record("activated"); return }
        #expect(r.message.contains(says))
    }

    @Test func aFailedActivationSaysWhy() {
        let d = UserDefaults(suiteName: "bl-pro-\(UUID().uuidString)")!
        let c = context(defaults: d, activate: { _, _ in .failure(.limitReached("")) })
        guard case .failure(let r) = ProAgent.run("license.activate", input: ["key": "K"], context: c) else { Issue.record("activated"); return }
        #expect(r.message.contains("as many Macs"))
        #expect(ProLicense.load(d).license == nil)
    }
}
