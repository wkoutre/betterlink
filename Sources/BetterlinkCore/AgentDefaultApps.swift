import Foundation

// `betterlink default-apps`: which app opens each file type or link scheme
// (DefaultApps). The window's Default Apps page calls the same DefaultApps.
extension Agent {
    static let defaultAppsCommands: [String] = [
        "default-apps.list", "default-apps.show", "default-apps.set", "default-apps.remove", "default-apps.apply",
    ]

    static let defaultAppsAskNote = "macOS asks you to confirm each change (Use or Keep) on macOS 26.4 and later; the command waits for the answer."

    static func defaultAppsRun(_ command: String, _ input: [String: Any], _ env: AgentEnvironment) throws -> AgentResponse? {
        guard defaultAppsCommands.contains(command) else { return nil }
        guard let system = env.defaultApps else { throw fail("Default apps need betterlink's app (Launch Services); run this through the betterlink command.") }
        let apps = DefaultApps(folder: env.folder, system: system)
        do {
            switch command {
            case "default-apps.list":
                return .success(try apps.entries().map(describe))
            case "default-apps.show":
                let t = try DefaultAppTarget.from(input)
                let info = system.describe(t)
                var out = describe(t, info)
                out["current"] = orNull(system.current(t)?.json)
                out["apps"] = system.candidates(t).map(\.json)
                out["chosen"] = orNull(try apps.choices().first { $0.target == t }.map { describe(apps.entry($0)) })
                return .success(out)
            case "default-apps.set":
                let t = try DefaultAppTarget.from(input)
                guard let query = try string(input, "app") else { throw fail("Give app: its name (Zed), bundle id (dev.zed.Zed) or path.") }
                let r = try apps.set(t, app: query)
                var out = describe(r.entry)
                out["note"] = r.alreadySet ? "macOS already opened \(t.label) in \(r.entry.appName); saved, so Sync takes it to your other Macs."
                                           : "Saved, and macOS now opens \(t.label) in \(r.entry.appName). Other Macs apply it from their Default Apps page (default-apps apply)."
                return .success(out)
            case "default-apps.remove":
                let t = try DefaultAppTarget.from(input)
                let restore = try bool(input, "restore") ?? false
                let r = try apps.remove(t, restore: restore)
                var out: [String: Any] = ["removed": t.label, "restored": orNull(r.restored?.json)]
                if let p = r.restoreProblem { out["note"] = p + " betterlink no longer keeps an app for \(t.label)." }
                else if let back = r.restored { out["note"] = "\(t.label) opens in \(back.name) again, and betterlink no longer keeps an app for it." }
                else { out["note"] = "betterlink no longer keeps an app for \(t.label); macOS keeps opening it in \(system.current(t)?.name ?? "the app it has now"). Give restore to put back the app it had before." }
                return .success(out)
            case "default-apps.apply":
                var only: DefaultAppTarget?
                if Kind.allCases.contains(where: { input[$0.rawValue] != nil }) { only = try DefaultAppTarget.from(input) }
                let results = try apps.apply(only: only)
                return .success(["results": results.map { r -> [String: Any] in
                    var d = describe(r.entry)
                    d["outcome"] = r.outcome.rawValue
                    if let p = r.problem { d["problem"] = p }
                    return d
                }, "note": defaultAppsAskNote])
            default:
                return nil
            }
        } catch let e as DefaultAppsError {
            throw fail(e.message)
        }
    }

    private typealias Kind = DefaultAppTarget.Kind

    private static func orNull(_ v: Any?) -> Any { v ?? NSNull() }

    private static func describe(_ t: DefaultAppTarget, _ info: DefaultAppTypeInfo) -> [String: Any] {
        [t.kind.rawValue: t.value, "label": t.label, "typeName": orNull(info.name), "typeId": orNull(info.identifier),
         // Choosing an app for .md also chooses it for these: they are the same type.
         "sameType": info.extensions.filter { $0 != t.value }.map { "." + $0 }]
    }

    private static func describe(_ e: DefaultApps.Entry) -> [String: Any] {
        var out = describe(e.choice.target, e.info)
        out["app"] = e.choice.app
        out["appName"] = e.appName
        out["status"] = e.status.rawValue
        out["current"] = orNull(e.current?.json)
        out["previous"] = orNull(e.previous?.json)
        return out
    }
}
