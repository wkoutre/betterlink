import Foundation

/// The betterlink skill (skills/betterlink/SKILL.md, bundled in the app) and
/// the coding agents it can be installed for. Install Skill on the Agents page,
/// the tour's step and `betterlink agent-skill install` all write it here.
///
/// It writes nothing over a skill that isn't betterlink's: a `betterlink`
/// folder whose SKILL.md names another skill, or has none, is left alone.
public enum AgentSkill {
    /// A coding agent that reads skills from a folder in the home folder.
    public struct CodingAgent: Sendable, Equatable {
        /// The id the command takes, as https://github.com/vercel-labs/skills names it.
        public let id: String
        public let name: String
        /// A folder, relative to the home folder, that exists once the agent has run.
        public let detect: String
        /// Where the agent reads its personal skills, relative to the home folder.
        public let skills: String
    }

    /// The agents betterlink installs for, with the folders vercel-labs/skills
    /// uses for a global install (its agent table, December 2026).
    public static let agents: [CodingAgent] = [
        CodingAgent(id: "claude-code", name: "Claude Code", detect: ".claude", skills: ".claude/skills"),
        CodingAgent(id: "codex", name: "Codex", detect: ".codex", skills: ".agents/skills"),
        CodingAgent(id: "cursor", name: "Cursor", detect: ".cursor", skills: ".cursor/skills"),
        CodingAgent(id: "gemini-cli", name: "Gemini CLI", detect: ".gemini", skills: ".gemini/skills"),
        CodingAgent(id: "github-copilot", name: "GitHub Copilot", detect: ".copilot", skills: ".copilot/skills"),
        CodingAgent(id: "opencode", name: "OpenCode", detect: ".config/opencode", skills: ".config/opencode/skills"),
        CodingAgent(id: "windsurf", name: "Windsurf", detect: ".codeium/windsurf", skills: ".codeium/windsurf/skills"),
        CodingAgent(id: "amp", name: "Amp", detect: ".config/amp", skills: ".config/agents/skills"),
        CodingAgent(id: "goose", name: "Goose", detect: ".config/goose", skills: ".config/goose/skills"),
        CodingAgent(id: "cline", name: "Cline", detect: ".cline", skills: ".agents/skills"),
    ]

    public static let name = "betterlink"

    public enum State: String, Sendable {
        /// This copy of betterlink's skill is there.
        case installed
        /// An older or newer betterlink skill is there; installing replaces it.
        case outdated
        case missing
        /// A `betterlink` folder holding something else, left alone.
        case other
    }

    public struct Problem: Error, LocalizedError, Equatable {
        public let message: String
        public var errorDescription: String? { message }
    }

    /// The skill's name from its front matter (`name: betterlink`), nil without one.
    public static func frontMatterName(_ text: String) -> String? {
        guard text.hasPrefix("---\n"), let end = text.range(of: "\n---", range: text.index(text.startIndex, offsetBy: 4)..<text.endIndex) else { return nil }
        for line in text[text.index(text.startIndex, offsetBy: 4)..<end.lowerBound].split(separator: "\n") {
            let parts = line.split(separator: ":", maxSplits: 1)
            if parts.count == 2, parts[0].trimmingCharacters(in: .whitespaces) == "name" {
                return parts[1].trimmingCharacters(in: .whitespaces)
            }
        }
        return nil
    }

    /// Where the skill goes. A test run (BETTERLINK_HOME set) never touches agents'
    /// real folders: it uses BETTERLINK_SKILL_HOME, or a home inside the test settings folder.
    public static func home(environment env: [String: String], real: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL {
        if let skill = env["BETTERLINK_SKILL_HOME"], !skill.isEmpty { return URL(fileURLWithPath: skill, isDirectory: true) }
        if let test = env["BETTERLINK_HOME"], !test.isEmpty {
            return URL(fileURLWithPath: test, isDirectory: true).appendingPathComponent("agent-home", isDirectory: true)
        }
        return real
    }

    /// Reads and writes the skill in one home folder.
    public struct Installer: Sendable {
        public let home: URL
        /// The bundled SKILL.md.
        public let skill: String

        public init(home: URL, skill: String) {
            self.home = home
            self.skill = skill
        }

        public func folder(_ agent: CodingAgent) -> URL {
            home.appendingPathComponent(agent.skills).appendingPathComponent(AgentSkill.name)
        }

        public func detected(_ agent: CodingAgent) -> Bool {
            FileManager.default.fileExists(atPath: home.appendingPathComponent(agent.detect).path)
        }

        public func state(_ agent: CodingAgent) -> State {
            let dir = folder(agent)
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: dir.path, isDirectory: &isDir) else { return .missing }
            if isDir.boolValue, isEmpty(dir) { return .missing }
            guard isDir.boolValue, let text = try? String(contentsOf: dir.appendingPathComponent("SKILL.md"), encoding: .utf8) else { return .other }
            if text == skill { return .installed }
            return AgentSkill.frontMatterName(text) == AgentSkill.name ? .outdated : .other
        }

        /// Nothing in it, or only the file Finder leaves in folders it showed.
        private func isEmpty(_ dir: URL) -> Bool {
            (try? FileManager.default.contentsOfDirectory(atPath: dir.path))?.allSatisfy { $0 == ".DS_Store" } == true
        }

        /// Where the agent's `betterlink` folder points when it is a link.
        private func linkTarget(_ agent: CodingAgent) -> URL? {
            let dir = folder(agent)
            guard let to = try? FileManager.default.destinationOfSymbolicLink(atPath: dir.path) else { return nil }
            return URL(fileURLWithPath: to, relativeTo: dir.deletingLastPathComponent()).standardizedFileURL
        }

        /// Whether it is a link to a folder that is gone.
        private func isDeadLink(_ agent: CodingAgent) -> Bool {
            linkTarget(agent) != nil && !FileManager.default.fileExists(atPath: folder(agent).path)
        }

        public func install(_ agent: CodingAgent) throws {
            let dir = folder(agent)
            if state(agent) == .other {
                throw Problem(message: "\(dir.path) holds a skill that isn't betterlink's, so it was left alone.")
            }
            if isDeadLink(agent) { try FileManager.default.removeItem(at: dir) }
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try Data(skill.utf8).write(to: dir.appendingPathComponent("SKILL.md"), options: .atomic)
        }

        public func remove(_ agent: CodingAgent) throws { try remove([agent]) }

        /// Removes betterlink's skill for `agents` and answers those that had
        /// it. A `betterlink` folder that is a link (as `npx skills add` makes
        /// for some agents) loses only the link; an agent not named here whose
        /// link leads to a folder that goes gets a copy of its own instead.
        @discardableResult
        public func remove(_ agents: [CodingAgent]) throws -> [CodingAgent] {
            let fm = FileManager.default
            if let other = agents.first(where: { state($0) == .other }) {
                throw Problem(message: "\(folder(other).path) holds a skill that isn't betterlink's, so it was left alone.")
            }
            let had = agents.filter { state($0) != .missing }
            // Links first: once the folder they lead to is gone they look like nothing.
            for a in agents where linkTarget(a) != nil && (had.contains(a) || leadsToAnAgent(a)) { try fm.removeItem(at: folder(a)) }
            for a in agents where linkTarget(a) == nil {
                let dir = folder(a), file = dir.appendingPathComponent("SKILL.md")
                if let text = try? Data(contentsOf: file) {
                    for other in AgentSkill.agents where !agents.contains(other) && linkTarget(other)?.path == dir.standardizedFileURL.path {
                        try fm.removeItem(at: folder(other))
                        try fm.createDirectory(at: folder(other), withIntermediateDirectories: true)
                        try text.write(to: folder(other).appendingPathComponent("SKILL.md"), options: .atomic)
                    }
                    try fm.removeItem(at: file)
                }
                if isEmpty(dir) { try fm.removeItem(at: dir) }
            }
            return had
        }

        /// Whether a link leads to another agent's `betterlink` folder, there or gone.
        private func leadsToAnAgent(_ agent: CodingAgent) -> Bool {
            guard let to = linkTarget(agent)?.path else { return false }
            return AgentSkill.agents.contains { folder($0).standardizedFileURL.path == to }
        }

        /// Replaces every older betterlink skill with this copy's, so an
        /// installed skill follows the app's updates. Returns the agents updated.
        @discardableResult
        public func refreshOutdated() -> [CodingAgent] {
            AgentSkill.agents.filter { state($0) == .outdated && (try? install($0)) != nil }
        }

        /// The agents worth showing: each one found here, and one that hasn't run here
        /// only when the skill sits in a folder no found agent reads (Cline shares
        /// Codex's ~/.agents/skills, so Codex's copy must not make Cline look installed).
        public func listed() -> [CodingAgent] {
            let found = AgentSkill.agents.filter(detected)
            let foundFolders = Set(found.map(\.skills))
            return AgentSkill.agents.filter { agent in
                found.contains(agent) || (state(agent) != .missing && !foundFolders.contains(agent.skills))
            }
        }

        public func describe(_ agent: CodingAgent) -> [String: Any] {
            ["id": agent.id, "name": agent.name, "detected": detected(agent),
             "folder": folder(agent).path, "state": state(agent).rawValue]
        }
    }
}

/// `betterlink agent-skill status|install|remove`.
public enum SkillAgent {
    public static let commands = ["agent-skill.status", "agent-skill.install", "agent-skill.remove"]

    public struct Refusal: Error, Equatable {
        public let message: String
    }

    public static func run(_ command: String, input: [String: Any], installer: AgentSkill.Installer?) -> Result<[String: Any], Refusal> {
        guard let installer else {
            return .failure(Refusal(message: "This copy of betterlink was built without its skill (Contents/Resources/skills/betterlink/SKILL.md)."))
        }
        let named: [AgentSkill.CodingAgent]?
        switch agents(input) {
        case .success(let a): named = a
        case .failure(let r): return .failure(r)
        }
        func report(_ extra: [String: Any] = [:]) -> [String: Any] {
            var out: [String: Any] = ["skill": AgentSkill.name, "agents": installer.listed().map(installer.describe),
                                      "known": AgentSkill.agents.map(\.id)]
            for (k, v) in extra { out[k] = v }
            return out
        }
        switch command {
        case "agent-skill.status":
            return .success(report())
        case "agent-skill.install":
            let targets = named ?? AgentSkill.agents.filter(installer.detected)
            guard !targets.isEmpty else {
                return .failure(Refusal(message: "No coding agent was found in your home folder. Name one with --agents, such as --agents claude-code. Agents: \(ids)."))
            }
            // A folder holding another skill is refused when named, and skipped (and said so) otherwise.
            if named != nil, let taken = targets.first(where: { installer.state($0) == .other }) {
                return .failure(Refusal(message: "\(installer.folder(taken).path) holds a skill that isn't betterlink's, so it was left alone."))
            }
            var installed: [String] = [], skipped: [[String: Any]] = []
            for a in targets {
                if installer.state(a) == .other {
                    skipped.append(["id": a.id, "reason": "\(installer.folder(a).path) holds a skill that isn't betterlink's."])
                    continue
                }
                do { try installer.install(a); installed.append(a.id) } catch { return .failure(Refusal(message: error.localizedDescription)) }
            }
            return .success(report(["installed": installed, "skipped": skipped]))
        case "agent-skill.remove":
            // With no agent named, every one: the ones listed are those that had it.
            let shown = named ?? installer.listed()
            do {
                let had = try installer.remove(named ?? AgentSkill.agents.filter { installer.state($0) != .other })
                return .success(report(["removed": had.filter(shown.contains).map(\.id)]))
            } catch { return .failure(Refusal(message: error.localizedDescription)) }
        default:
            return .failure(Refusal(message: "Unknown command \(command)."))
        }
    }

    static var ids: String { AgentSkill.agents.map(\.id).joined(separator: ", ") }

    /// `agents`, as "claude-code,codex"; nil when not given.
    static func agents(_ input: [String: Any]) -> Result<[AgentSkill.CodingAgent]?, Refusal> {
        guard let v = input["agents"], !(v is NSNull) else { return .success(nil) }
        guard let s = v as? String else { return .failure(Refusal(message: "agents must be text, such as claude-code,codex.")) }
        var out: [AgentSkill.CodingAgent] = []
        for word in s.split(separator: ",").map({ $0.trimmingCharacters(in: .whitespaces) }) where !word.isEmpty {
            guard let a = AgentSkill.agents.first(where: { $0.id == word }) else {
                return .failure(Refusal(message: "There is no agent \(word). Agents: \(ids)."))
            }
            if !out.contains(a) { out.append(a) }
        }
        guard !out.isEmpty else { return .failure(Refusal(message: "Name at least one agent. Agents: \(ids).")) }
        return .success(out)
    }
}
