import Foundation
import Testing
@testable import BetterlinkCore

/// Install Skill's file logic, run in a temporary home folder (never the real ~).
@Suite final class AgentSkillTests {
    let home: URL
    let fm = FileManager.default
    let skill = "---\nname: betterlink\ndescription: Use betterlink.\n---\n\n# betterlink, this version\n"
    var installer: AgentSkill.Installer { AgentSkill.Installer(home: home, skill: skill) }

    init() throws {
        home = fm.temporaryDirectory.appendingPathComponent("bl-skill-\(UUID().uuidString)")
        try fm.createDirectory(at: home, withIntermediateDirectories: true)
    }

    deinit { try? FileManager.default.removeItem(at: home) }

    func agent(_ id: String) -> AgentSkill.CodingAgent { AgentSkill.agents.first { $0.id == id }! }

    func write(_ text: String, at relative: String) throws {
        let u = home.appendingPathComponent(relative)
        try fm.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: u)
    }

    func data(_ r: Result<[String: Any], SkillAgent.Refusal>) throws -> [String: Any] {
        switch r {
        case .success(let d): return d
        case .failure(let f): Issue.record("refused: \(f.message)"); return [:]
        }
    }

    func states(_ d: [String: Any]) -> [String: String] {
        Dictionary(uniqueKeysWithValues: (d["agents"] as? [[String: Any]] ?? []).map { ($0["id"] as! String, $0["state"] as! String) })
    }

    @Test func theRepositorysSkillIsNamedBetterlink() throws {
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let text = try String(contentsOf: repo.appendingPathComponent("skills/betterlink/SKILL.md"), encoding: .utf8)
        #expect(AgentSkill.frontMatterName(text) == "betterlink")
    }

    @Test func agentIdsAreUnique() {
        #expect(Set(AgentSkill.agents.map(\.id)).count == AgentSkill.agents.count)
    }

    @Test func installWritesTheSkillWhereTheAgentReadsIt() throws {
        let claude = agent("claude-code")
        #expect(installer.state(claude) == .missing)
        try installer.install(claude)
        #expect(installer.state(claude) == .installed)
        let text = try String(contentsOf: home.appendingPathComponent(".claude/skills/betterlink/SKILL.md"), encoding: .utf8)
        #expect(text == skill)
    }

    @Test func anOlderBetterlinkSkillIsOutdatedAndReplaced() throws {
        try write("---\nname: betterlink\n---\nold\n", at: ".cursor/skills/betterlink/SKILL.md")
        let cursor = agent("cursor")
        #expect(installer.state(cursor) == .outdated)
        #expect(installer.refreshOutdated().map(\.id) == ["cursor"])
        #expect(installer.state(cursor) == .installed)
    }

    @Test func anotherSkillInTheFolderIsLeftAlone() throws {
        try write("---\nname: something-else\n---\n", at: ".claude/skills/betterlink/SKILL.md")
        let claude = agent("claude-code")
        #expect(installer.state(claude) == .other)
        #expect(throws: AgentSkill.Problem.self) { try installer.install(claude) }
        #expect(throws: AgentSkill.Problem.self) { try installer.remove(claude) }
        #expect(installer.refreshOutdated().isEmpty)
        let text = try String(contentsOf: home.appendingPathComponent(".claude/skills/betterlink/SKILL.md"), encoding: .utf8)
        #expect(text.contains("something-else"))
    }

    @Test func removeTakesTheFolderAwayAndKeepsOtherFiles() throws {
        let claude = agent("claude-code")
        try installer.install(claude)
        try installer.remove(claude)
        #expect(installer.state(claude) == .missing)
        try installer.install(claude)
        try write("mine", at: ".claude/skills/betterlink/notes.txt")
        try installer.remove(claude)
        #expect(fm.fileExists(atPath: home.appendingPathComponent(".claude/skills/betterlink/notes.txt").path))
    }

    @Test func removingALinkedSkillRemovesOnlyTheLink() throws {
        // npx skills add puts the skill in ~/.agents/skills and links Claude Code's folder to it.
        try write(skill, at: ".agents/skills/betterlink/SKILL.md")
        try fm.createDirectory(at: home.appendingPathComponent(".claude/skills"), withIntermediateDirectories: true)
        try fm.createSymbolicLink(atPath: home.appendingPathComponent(".claude/skills/betterlink").path,
                                  withDestinationPath: "../../.agents/skills/betterlink")
        #expect(installer.state(agent("claude-code")) == .installed)
        try installer.remove(agent("claude-code"))
        #expect(installer.state(agent("claude-code")) == .missing)
        #expect(installer.state(agent("codex")) == .installed)
    }

    /// What npx skills add makes: the skill in ~/.agents/skills, and `agents`' folders linked to it.
    func linked(_ folders: String...) throws {
        try write(skill, at: ".agents/skills/betterlink/SKILL.md")
        for f in folders {
            try fm.createDirectory(at: home.appendingPathComponent(f), withIntermediateDirectories: true)
            try fm.createSymbolicLink(atPath: home.appendingPathComponent(f + "/betterlink").path, withDestinationPath: "../../.agents/skills/betterlink")
        }
    }

    func isThere(_ relative: String) -> Bool { (try? fm.attributesOfItem(atPath: home.appendingPathComponent(relative).path)) != nil }

    /// Codex's folder went first, and the links to it stayed behind, dead.
    @Test func removingEveryCopyLeavesNoDeadLink() throws {
        for d in [".claude", ".codex", ".cursor"] { try fm.createDirectory(at: home.appendingPathComponent(d), withIntermediateDirectories: true) }
        try linked(".claude/skills", ".cursor/skills")
        let d = try data(SkillAgent.run("agent-skill.remove", input: [:], installer: installer))
        // Cline reads Codex's folder and hasn't run here: nothing of its own was removed.
        #expect(d["removed"] as? [String] == ["claude-code", "codex", "cursor"])
        for f in [".agents/skills/betterlink", ".claude/skills/betterlink", ".cursor/skills/betterlink"] { #expect(!isThere(f), "\(f)") }
    }

    /// The agents that only linked to the folder keep the skill.
    @Test func removingTheLinkedCopyKeepsTheSkillForTheOthers() throws {
        try linked(".claude/skills", ".cursor/skills")
        let d = try data(SkillAgent.run("agent-skill.remove", input: ["agents": "codex,cursor"], installer: installer))
        #expect(d["removed"] as? [String] == ["codex", "cursor"])
        #expect(installer.state(agent("claude-code")) == .installed)
        #expect((try? fm.destinationOfSymbolicLink(atPath: home.appendingPathComponent(".claude/skills/betterlink").path)) == nil)
        #expect(!isThere(".agents/skills/betterlink"))
        #expect(!isThere(".cursor/skills/betterlink"))
    }

    /// The dead links an earlier remove left behind.
    @Test func aDeadLinkIsClearedAndInstalledOver() throws {
        try linked(".claude/skills", ".cursor/skills")
        try fm.removeItem(at: home.appendingPathComponent(".agents/skills/betterlink"))
        #expect(installer.state(agent("cursor")) == .missing)
        try installer.install(agent("cursor"))
        #expect(installer.state(agent("cursor")) == .installed)
        #expect(!isThere(".agents/skills/betterlink"), "written in Cursor's own folder")
        let d = try data(SkillAgent.run("agent-skill.remove", input: [:], installer: installer))
        #expect(d["removed"] as? [String] == ["cursor"])
        #expect(!isThere(".claude/skills/betterlink"))
    }

    @Test func removeNamesOnlyTheAgentsThatHadIt() throws {
        try installer.install(agent("claude-code"))
        let d = try data(SkillAgent.run("agent-skill.remove", input: ["agents": "claude-code,gemini-cli"], installer: installer))
        #expect(d["removed"] as? [String] == ["claude-code"])
    }

    /// Finder leaves a .DS_Store in any folder it showed.
    @Test func anEmptyFolderOrFindersFileIsNoOnesSkill() throws {
        let claude = agent("claude-code")
        try write("x", at: ".claude/skills/betterlink/.DS_Store")
        #expect(installer.state(claude) == .missing)
        try installer.install(claude)
        #expect(installer.state(claude) == .installed)
        try installer.remove(claude)
        #expect(!isThere(".claude/skills/betterlink"))
        try fm.createDirectory(at: home.appendingPathComponent(".claude/skills/betterlink"), withIntermediateDirectories: true)
        #expect(installer.state(claude) == .missing)
    }

    @Test func installWithoutAgentsUsesTheDetectedOnes() throws {
        try fm.createDirectory(at: home.appendingPathComponent(".claude"), withIntermediateDirectories: true)
        try fm.createDirectory(at: home.appendingPathComponent(".codex"), withIntermediateDirectories: true)
        let d = try data(SkillAgent.run("agent-skill.install", input: [:], installer: installer))
        #expect(d["installed"] as? [String] == ["claude-code", "codex"])
        let s = states(d)
        // Only the agents found are listed; Cline reads Codex's folder but hasn't run here.
        #expect(s == ["claude-code": "installed", "codex": "installed"])
    }

    @Test func installWithNoAgentFoundAsksForOne() {
        guard case .failure(let r) = SkillAgent.run("agent-skill.install", input: [:], installer: installer) else {
            Issue.record("installed with no agent"); return
        }
        #expect(r.message.contains("--agents"))
    }

    @Test func namedAgentsAreChecked() throws {
        let d = try data(SkillAgent.run("agent-skill.install", input: ["agents": "gemini-cli, gemini-cli"], installer: installer))
        #expect(d["installed"] as? [String] == ["gemini-cli"])
        guard case .failure(let r) = SkillAgent.run("agent-skill.install", input: ["agents": "notepad"], installer: installer) else {
            Issue.record("took an unknown agent"); return
        }
        #expect(r.message.contains("no agent notepad"))
        guard case .failure = SkillAgent.run("agent-skill.install", input: ["agents": 3], installer: installer) else {
            Issue.record("took a number"); return
        }
    }

    @Test func removeWithoutAgentsRemovesEveryBetterlinkSkill() throws {
        _ = try data(SkillAgent.run("agent-skill.install", input: ["agents": "claude-code,cursor"], installer: installer))
        let d = try data(SkillAgent.run("agent-skill.remove", input: [:], installer: installer))
        #expect(d["removed"] as? [String] == ["claude-code", "cursor"])
        #expect(states(d).values.allSatisfy { $0 == "missing" })
    }

    @Test func aBuildWithoutTheSkillSaysSo() {
        guard case .failure(let r) = SkillAgent.run("agent-skill.status", input: [:], installer: nil) else {
            Issue.record("answered without a skill"); return
        }
        #expect(r.message.contains("without its skill"))
    }

    @Test func aTestRunNeverWritesTheRealHome() {
        let real = URL(fileURLWithPath: "/Users/someone")
        #expect(AgentSkill.home(environment: [:], real: real) == real)
        #expect(AgentSkill.home(environment: ["BETTERLINK_HOME": "/tmp/t"], real: real).path == "/tmp/t/agent-home")
        #expect(AgentSkill.home(environment: ["BETTERLINK_HOME": "/tmp/t", "BETTERLINK_SKILL_HOME": "/tmp/h"], real: real).path == "/tmp/h")
        #expect(AgentSkill.home(environment: ["BETTERLINK_HOME": ""], real: real) == real)
    }

    @Test func installWithoutAgentsSkipsAFolderHoldingAnotherSkill() throws {
        for d in [".claude", ".gemini"] { try fm.createDirectory(at: home.appendingPathComponent(d), withIntermediateDirectories: true) }
        try write("---\nname: other\n---\n", at: ".gemini/skills/betterlink/SKILL.md")
        let d = try data(SkillAgent.run("agent-skill.install", input: [:], installer: installer))
        #expect(d["installed"] as? [String] == ["claude-code"])
        #expect((d["skipped"] as? [[String: Any]])?.map { $0["id"] as? String } == ["gemini-cli"])
        #expect(states(d)["gemini-cli"] == "other")
        // Named, it is refused before anything is written.
        guard case .failure = SkillAgent.run("agent-skill.install", input: ["agents": "cursor,gemini-cli"], installer: installer) else {
            Issue.record("wrote over another skill"); return
        }
        #expect(installer.state(agent("cursor")) == .missing)
    }

    @Test func anAgentSharingAFoundAgentsFolderIsNotListed() throws {
        try fm.createDirectory(at: home.appendingPathComponent(".codex"), withIntermediateDirectories: true)
        try installer.install(agent("codex"))
        #expect(installer.state(agent("cline")) == .installed)  // same ~/.agents/skills folder
        #expect(installer.listed().map(\.id) == ["codex"])
        let d = try data(SkillAgent.run("agent-skill.status", input: [:], installer: installer))
        #expect(states(d).keys.sorted() == ["codex"])
        #expect((d["known"] as? [String])?.count == AgentSkill.agents.count)
        // Without a found agent there, a copy in that folder still shows.
        try fm.removeItem(at: home.appendingPathComponent(".codex"))
        #expect(installer.listed().map(\.id) == ["codex", "cline"])
    }
}
