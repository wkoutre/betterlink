import Foundation
import Testing
@testable import BetterlinkCore

/// rules.json, sidebar.json and config.ts when the file on disk isn't what
/// this betterlink can use: a link to nothing, damaged, or from a newer one.
@Suite struct SettingsFileTests {
    func folder() throws -> SettingsFolder {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("bl-settings-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        return SettingsFolder(directory: d)
    }

    func put(_ text: String, at url: URL) throws {
        try text.write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    /// What `body` throws, as people read it.
    func message(_ body: () throws -> Void) -> String {
        do { try body(); return "" } catch { return "\(error)" }
    }

    func sidebar(_ f: SettingsFolder) -> URL { SidebarStore(folder: f).file }

    // MARK: A link to a file that isn't there

    @Test func aLinkToAMissingFileIsAnErrorNotNoFile() throws {
        let f = try folder()
        for url in [f.rulesFile, sidebar(f), f.configFile] {
            try FileManager.default.createSymbolicLink(at: url, withDestinationURL: f.directory.appendingPathComponent("gone/\(url.lastPathComponent)"))
        }
        #expect(message { _ = try RuleStore(folder: f).load() }.contains("rules.json is a link to"))
        #expect(message { _ = try SidebarStore(folder: f).load() }.contains("sidebar.json is a link to"))
        // Sync reads config.ts this way: read as no file, it would be deleted on every Mac.
        #expect(message { _ = try ConfigSwap.read(f.configFile) }.contains("config.ts is a link to"))
    }

    // MARK: Damaged

    @Test func aDamagedFileSaysWhichFileAndWhatToDo() throws {
        let f = try folder()
        try put("{nope", at: f.rulesFile)
        try put(#"{"version":1,"profiles":[{"name":5}]}"#, at: sidebar(f))
        let rules = message { _ = try RuleStore(folder: f).load() }
        #expect(rules.contains("rules.json") && rules.contains(f.rulesFile.path) && rules.contains("Fix it or move it away"))
        #expect(!rules.contains("DecodingError") && !rules.contains("dataCorrupted"), "\(rules)")
        let side = message { _ = try SidebarStore(folder: f).load() }
        #expect(side.contains("sidebar.json") && side.contains("profiles[0]"), "\(side)")
        #expect(!side.contains("DecodingError") && !side.contains("typeMismatch"))
    }

    /// The window shows `localizedDescription`; the command shows the error itself.
    @Test func theWindowReadsTheSameWords() throws {
        let f = try folder()
        try put("{nope", at: f.rulesFile)
        do { _ = try RuleStore(folder: f).load() } catch { #expect(error.localizedDescription == "\(error)") }
    }

    // MARK: From a newer betterlink

    @Test func aFileFromANewerBetterlinkIsReadButNeverWritten() throws {
        let f = try folder()
        let rules = #"{"version":2,"rules":[],"somethingNew":true}"#
        try put(rules, at: f.rulesFile)
        #expect(try RuleStore(folder: f).load().rules.isEmpty)
        let refused = message { try RuleStore(folder: f).update { $0.showLog = true } }
        #expect(refused.contains("rules.json") && refused.contains("newer betterlink") && refused.contains("Check for Updates") && !refused.contains("updates install"), "\(refused)")
        #expect(!message { try RuleStore(folder: f).save(RuleStore.Contents()) }.isEmpty)
        #expect(try String(contentsOf: f.rulesFile, encoding: .utf8) == rules)

        var lib = SidebarLibrary.starter
        lib.version = 2
        let text = String(decoding: try JSONEncoder().encode(lib), as: UTF8.self)
        try put(text, at: sidebar(f))
        let store = SidebarStore(folder: f)
        #expect(try store.load().profiles.count == 1)
        #expect(message { _ = try store.update { $0.profiles[0].name = "X" } }.contains("newer betterlink"))
        #expect(message { _ = try store.update(recording: nil) { $0.profiles[0].name = "X" } }.contains("newer betterlink"))
        #expect(message { _ = try store.change { $0.profiles[0].name = "X" } }.contains("newer betterlink"))
        #expect(try String(contentsOf: sidebar(f), encoding: .utf8) == text)
    }

    /// A newer file this one can't even read says so, rather than "damaged".
    @Test func aNewerFileThatDoesNotReadSaysItIsNewer() throws {
        let f = try folder()
        try put(#"{"version":3,"rules":"elsewhere"}"#, at: f.rulesFile)
        #expect(message { _ = try RuleStore(folder: f).load() }.contains("newer betterlink"))
    }

    /// While rules.json doesn't load, links go where it last said.
    @Test func theFallbackIsRememberedForWhenRulesJsonBreaks() throws {
        let suite = "bl-last-fallback-\(UUID().uuidString)"
        let d = UserDefaults(suiteName: suite)!
        defer { d.removePersistentDomain(forName: suite) }
        let work = ProfileRef(browser: Browser.brave.bundleId, directory: "Profile 1")
        #expect(LastFallback.remembered(in: d) == nil)
        LastFallback.remember(work, in: d)
        #expect(LastFallback.remembered(in: d) == work)
        #expect(Agent.effectiveFallback(LastFallback.remembered(in: d), installed: [.brave]) == work)
        LastFallback.remember(nil, in: d)
        #expect(LastFallback.remembered(in: d) == nil)
    }

    /// Starting config.ts must not write through a link to somewhere else.
    @Test func configInitLeavesALinkAlone() throws {
        let f = try folder(), target = f.directory.appendingPathComponent("gone.ts")
        try FileManager.default.createSymbolicLink(at: f.configFile, withDestinationURL: target)
        let r = Agent.run("config.init", input: [:], env: AgentEnvironment(folder: f, installed: [.brave]))
        #expect(r.error?.contains("config.ts is a link to") == true)
        #expect(!FileManager.default.fileExists(atPath: target.path))
    }
}
