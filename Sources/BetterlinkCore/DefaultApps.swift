import Foundation

// Default apps: which app macOS opens for a kind of file (.md in Zed) or a
// link scheme (mailto: in Mail). The choices live in rules.json, so the CLI,
// the window and Sync all see the same list. macOS keeps the real setting
// (Launch Services); betterlink puts each choice there, and reads it back to
// tell whether this Mac follows it. Since macOS 26.4, macOS asks the person
// to confirm every change ("Use" or "Keep"), so nothing here changes a
// default without a person in front of the Mac: a choice synced from
// another Mac waits until someone applies it here.

/// What a default app is for: files with an extension, a file type by its
/// identifier, or links with a scheme.
public struct DefaultAppTarget: Hashable, Sendable {
    public enum Kind: String, Codable, Sendable, CaseIterable {
        case fileExtension = "extension"
        case type
        case scheme
    }
    public let kind: Kind
    /// "md", "public.comma-separated-values-text" or "mailto": lowercased
    /// for extensions and schemes, as given for a type.
    public let value: String

    public init(kind: Kind, value: String) { self.kind = kind; self.value = value }

    /// How it is written for a person and in the CLI: ".md", "mailto:", or the type itself.
    public var label: String {
        switch kind {
        case .fileExtension: "." + value
        case .scheme: value + ":"
        case .type: value
        }
    }

    /// Its id in rules.json and in Sync: "extension:md". Two Macs that choose
    /// an app for .md write the same entity, so the later choice wins.
    public var key: String { "\(kind.rawValue):\(value)" }

    public init?(key: String) {
        guard let colon = key.firstIndex(of: ":"), let kind = Kind(rawValue: String(key[..<colon])) else { return nil }
        guard let t = try? DefaultAppTarget.parse(kind, String(key[key.index(after: colon)...])) else { return nil }
        self = t
    }

    /// Schemes that are betterlink's own: it is the default browser.
    static let browserSchemes: Set<String> = ["http", "https"]
    /// Schemes no app opens: macOS handles them itself.
    static let systemSchemes: Set<String> = ["file"]

    /// Checks and tidies what a person or an agent typed: ".MD" is "md",
    /// "mailto:" and "mailto://" are "mailto".
    public static func parse(_ kind: Kind, _ raw: String) throws -> DefaultAppTarget {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        switch kind {
        case .fileExtension:
            while s.hasPrefix(".") { s.removeFirst() }
            s = s.lowercased()
            guard !s.isEmpty else { throw DefaultAppsError("Give an extension, such as md or csv.") }
            guard s.count <= 32, s.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "_+-".contains($0)) }) else {
                throw DefaultAppsError("\"\(raw)\" isn't a file extension. Give the part after the last dot, such as md or tar for .tar.")
            }
            return DefaultAppTarget(kind: .fileExtension, value: s)
        case .type:
            let parts = s.split(separator: ".", omittingEmptySubsequences: false)
            guard parts.count >= 2, parts.allSatisfy({ p in !p.isEmpty && p.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") } }) else {
                throw DefaultAppsError("\"\(raw)\" isn't a file type identifier, such as public.plain-text. For an extension, use extension.")
            }
            guard !s.lowercased().hasPrefix("dyn.") else {
                throw DefaultAppsError("\(s) is a made-up type macOS gives an unknown extension; give the extension instead.")
            }
            return DefaultAppTarget(kind: .type, value: s)
        case .scheme:
            if s.hasSuffix("://") { s.removeLast(3) } else if s.hasSuffix(":") { s.removeLast() }
            s = s.lowercased()
            guard let first = s.first, first.isASCII, first.isLetter,
                  s.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "+.-".contains($0)) }) else {
                throw DefaultAppsError("\"\(raw)\" isn't a link scheme, such as mailto or tel.")
            }
            if browserSchemes.contains(s) {
                throw DefaultAppsError("betterlink opens \(s) links itself and sends each one to the right browser. Make it the default browser with default-browser set, and use Link Rules to pick browsers.")
            }
            if systemSchemes.contains(s) { throw DefaultAppsError("macOS opens \(s): links itself; no app can be chosen for them.") }
            return DefaultAppTarget(kind: .scheme, value: s)
        }
    }

    /// The one target in an agent command's input: `extension`, `type` or `scheme`.
    public static func from(_ input: [String: Any]) throws -> DefaultAppTarget {
        let given = Kind.allCases.compactMap { k -> (Kind, Any)? in
            guard let v = input[k.rawValue], !(v is NSNull) else { return nil }
            return (k, v)
        }
        guard given.count == 1, let (kind, value) = given.first else {
            throw DefaultAppsError(given.isEmpty ? "Give one of extension (md), type (public.plain-text) or scheme (mailto)."
                                                 : "Give only one of extension, type or scheme.")
        }
        guard let s = value as? String else { throw DefaultAppsError("\(kind.rawValue) must be text.") }
        return try parse(kind, s)
    }
}

/// One choice, as rules.json keeps it.
public struct DefaultApp: Codable, Equatable, Sendable {
    public var kind: DefaultAppTarget.Kind
    public var value: String
    /// The app, by bundle id: the same app has the same id on every Mac.
    public var app: String
    /// Its name when it was chosen, for a Mac that doesn't have it.
    public var appName: String?

    public init(_ target: DefaultAppTarget, app: String, appName: String?) {
        kind = target.kind; value = target.value; self.app = app; self.appName = appName
    }

    public var target: DefaultAppTarget { DefaultAppTarget(kind: kind, value: value) }

    /// Extensions first, then types, then schemes; each alphabetically.
    public static func sorted(_ list: [DefaultApp]) -> [DefaultApp] {
        let order = Dictionary(uniqueKeysWithValues: DefaultAppTarget.Kind.allCases.enumerated().map { ($1, $0) })
        return list.sorted { (order[$0.kind]!, $0.value) < (order[$1.kind]!, $1.value) }
    }

    /// The list with this choice in it, replacing any earlier one for the same target.
    public static func setting(_ choice: DefaultApp, in list: [DefaultApp]) -> [DefaultApp] {
        sorted(list.filter { $0.target != choice.target } + [choice])
    }
}

public struct DefaultAppsError: Error, Equatable, CustomStringConvertible {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var description: String { message }
}

/// An app on this Mac.
public struct InstalledApp: Equatable, Hashable, Sendable {
    public let bundleId: String
    public let name: String
    public let path: String
    public init(bundleId: String, name: String, path: String) { self.bundleId = bundleId; self.name = name; self.path = path }

    var json: [String: Any] { ["bundleId": bundleId, "name": name, "path": path] }
}

/// What macOS says about a target: its type's name and identifier, and the
/// other extensions of the same type (choosing for .md also chooses for .markdown).
public struct DefaultAppTypeInfo: Equatable, Sendable {
    public var name: String?
    public var identifier: String?
    public var extensions: [String]
    public init(name: String? = nil, identifier: String? = nil, extensions: [String] = []) {
        self.name = name; self.identifier = identifier; self.extensions = extensions
    }
}

/// How a change went. macOS asks the person first (macOS 26.4 and later).
public enum DefaultAppChange: Equatable, Sendable {
    /// macOS now opens it in the app.
    case changed
    /// macOS still opens it in another app: the person chose Keep, or didn't answer.
    case kept
    case failed(String)
}

extension DefaultAppChange {
    /// How a change went, from what macOS opens the target in afterwards
    /// (`nowSet`) and the error its call returned. Keep in macOS's dialog
    /// comes back as a cancel: on macOS 26.5 that is NSCocoaErrorDomain 256
    /// wrapping userCanceledErr (-128), not NSUserCancelledError, so the whole
    /// chain of underlying errors is checked.
    public static func from(error: (any Error)?, nowSet: Bool) -> DefaultAppChange {
        if nowSet { return .changed }
        guard let error else { return .kept }
        var e: NSError? = error as NSError
        while let ns = e {
            if (ns.domain == NSCocoaErrorDomain && ns.code == NSUserCancelledError)
                || (ns.domain == NSOSStatusErrorDomain && ns.code == -128) { return .kept }
            e = ns.userInfo[NSUnderlyingErrorKey] as? NSError
        }
        return .failed((error as NSError).localizedDescription)
    }

    /// A reason as it goes inside a sentence: without macOS's closing full stop.
    static func clause(_ why: String) -> String {
        var s = why.trimmingCharacters(in: .whitespaces)
        while s.hasSuffix(".") { s.removeLast() }
        return s
    }
}

/// Launch Services, as betterlink uses it. The app passes the real one
/// (DefaultAppsMac); tests pass a stand-in.
public protocol DefaultAppSystem: Sendable {
    func describe(_ target: DefaultAppTarget) -> DefaultAppTypeInfo
    /// The app macOS opens it in now.
    func current(_ target: DefaultAppTarget) -> InstalledApp?
    /// The apps that say they can open it.
    func candidates(_ target: DefaultAppTarget) -> [InstalledApp]
    /// An installed app by bundle id.
    func installed(_ bundleId: String) -> InstalledApp?
    /// An installed app by bundle id, path or name.
    func find(_ query: String) -> InstalledApp?
    /// Asks macOS to open the target in the app. Waits until macOS answers
    /// (the person may be asked first).
    func set(_ bundleId: String, for target: DefaultAppTarget) -> DefaultAppChange
    /// The app it opened in before betterlink first changed it on this Mac
    /// (per Mac: another Mac's is different).
    func previous(_ target: DefaultAppTarget) -> String?
    func setPrevious(_ bundleId: String?, for target: DefaultAppTarget)
}

/// The choices, how this Mac follows them, and the commands that change them.
/// The window and `betterlink default-apps` both go through here.
public struct DefaultApps: Sendable {
    public let folder: SettingsFolder
    public let system: DefaultAppSystem

    /// betterlink itself opens no files and no other links.
    public static let selfBundleId = "com.wkoutre.betterlink"

    public init(folder: SettingsFolder, system: DefaultAppSystem) { self.folder = folder; self.system = system }

    public enum Status: String, Sendable {
        /// macOS opens it in the chosen app.
        case applied
        /// macOS opens it in another app: apply it here (macOS asks first).
        case notApplied
        /// The chosen app isn't on this Mac, so macOS keeps what it had.
        case appMissing
    }

    public struct Entry: Equatable, Sendable, Identifiable {
        public let choice: DefaultApp
        public let info: DefaultAppTypeInfo
        public let status: Status
        public let current: InstalledApp?
        public let chosen: InstalledApp?
        /// What it opened in before betterlink changed it here.
        public let previous: InstalledApp?
        public var id: String { choice.target.key }
        /// The chosen app's name: from this Mac, else as saved.
        public var appName: String { chosen?.name ?? choice.appName ?? choice.app }
    }

    public func choices() throws -> [DefaultApp] { try RuleStore(folder: folder).load().defaultApps ?? [] }

    public func entries() throws -> [Entry] { try choices().map(entry) }

    public func entry(_ c: DefaultApp) -> Entry {
        let t = c.target, current = system.current(t), chosen = system.installed(c.app)
        let status: Status = chosen == nil ? .appMissing : current?.bundleId == c.app ? .applied : .notApplied
        return Entry(choice: c, info: system.describe(t), status: status, current: current, chosen: chosen,
                     previous: system.previous(t).flatMap(system.installed))
    }

    /// The app a person or an agent named, checked: installed, and not betterlink.
    public func app(_ query: String, for target: DefaultAppTarget) throws -> InstalledApp {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { throw DefaultAppsError("Give app: its name (Zed), bundle id (dev.zed.Zed) or path.") }
        let named = system.candidates(target).first { $0.bundleId.caseInsensitiveCompare(q) == .orderedSame || Self.sameName($0.name, q) }
        guard let found = named ?? system.find(q) else {
            let some = system.candidates(target).prefix(6).map(\.name).joined(separator: ", ")
            throw DefaultAppsError("No app \"\(q)\" on this Mac." + (some.isEmpty ? "" : " Apps that open \(target.label): \(some) (default-apps show)."))
        }
        guard found.bundleId != Self.selfBundleId else { throw DefaultAppsError("betterlink can't open \(target.label); choose another app.") }
        return found
    }

    static func sameName(_ a: String, _ b: String) -> Bool {
        func bare(_ s: String) -> String { s.hasSuffix(".app") ? String(s.dropLast(4)) : s }
        return bare(a).caseInsensitiveCompare(bare(b)) == .orderedSame
    }

    public struct SetResult: Sendable {
        public let entry: Entry
        /// Already the app before: macOS wasn't asked.
        public let alreadySet: Bool
    }

    /// Opens the target in the app on this Mac, then saves the choice so the
    /// window, the CLI and Sync have it. macOS asks the person first; if they
    /// keep the old app, nothing is saved.
    public func set(_ target: DefaultAppTarget, app query: String) throws -> SetResult {
        let app = try app(query, for: target)
        let before = system.current(target)
        var alreadySet = before?.bundleId == app.bundleId
        if !alreadySet {
            switch system.set(app.bundleId, for: target) {
            case .changed:
                // Remember what it opened in before betterlink first changed it, for Restore.
                if system.previous(target) == nil, let before { system.setPrevious(before.bundleId, for: target) }
            case .kept:
                if system.current(target)?.bundleId == app.bundleId { alreadySet = true; break }
                throw DefaultAppsError("macOS still opens \(target.label) in \(before?.name ?? "another app"): it asks before a change, and the answer was Keep (or no answer came). Nothing was saved.")
            case .failed(let why):
                throw DefaultAppsError("macOS didn't make \(app.name) the app for \(target.label): \(DefaultAppChange.clause(why)). Nothing was saved.")
            }
        }
        let choice = DefaultApp(target, app: app.bundleId, appName: app.name)
        let saved = try RuleStore(folder: folder).update { c in
            let list = DefaultApp.setting(choice, in: c.defaultApps ?? [])
            c.defaultApps = list
        }
        let c = saved.defaultApps?.first { $0.target == target } ?? choice
        return SetResult(entry: entry(c), alreadySet: alreadySet)
    }

    public struct RemoveResult: Sendable {
        public let removed: DefaultApp
        /// The app it opens in now, after a restore.
        public let restored: InstalledApp?
        /// Why the earlier app wasn't put back, when restore was asked for.
        public let restoreProblem: String?
    }

    /// Stops keeping the target's app. With `restore`, also asks macOS to open
    /// it in the app it opened in before betterlink changed it on this Mac.
    public func remove(_ target: DefaultAppTarget, restore: Bool) throws -> RemoveResult {
        guard let old = try choices().first(where: { $0.target == target }) else {
            throw DefaultAppsError("betterlink keeps no app for \(target.label) (default-apps list).")
        }
        var restored: InstalledApp?, problem: String?
        if restore {
            if let prev = system.previous(target).flatMap(system.installed) {
                if system.current(target)?.bundleId == prev.bundleId {
                    restored = prev
                } else {
                    switch system.set(prev.bundleId, for: target) {
                    case .changed: restored = prev
                    case .kept: problem = "macOS asked, and the answer was Keep (or no answer came), so \(target.label) still opens in \(system.current(target)?.name ?? "the same app")."
                    case .failed(let why): problem = "macOS didn't put \(prev.name) back: \(DefaultAppChange.clause(why))."
                    }
                }
            } else if let p = system.previous(target) {
                problem = "It opened in \(p) before, which isn't on this Mac any more."
            } else {
                problem = "betterlink didn't change \(target.label) on this Mac, so there is nothing to put back."
            }
        }
        // Removed whether or not the restore went through: the person asked to stop keeping it.
        try RuleStore(folder: folder).update { c in
            let rest = (c.defaultApps ?? []).filter { $0.target != target }
            c.defaultApps = rest.isEmpty ? nil : rest
        }
        if restored != nil { system.setPrevious(nil, for: target) }
        return RemoveResult(removed: old, restored: restored, restoreProblem: problem)
    }

    public struct ApplyResult: Sendable {
        public let entry: Entry
        public let outcome: Outcome
        public enum Outcome: String, Sendable { case changed, alreadySet, kept, failed, appMissing }
        public let problem: String?
    }

    /// Makes this Mac follow the saved choices: each one macOS doesn't follow
    /// yet, or only `only`. macOS asks the person about each change.
    public func apply(only: DefaultAppTarget? = nil) throws -> [ApplyResult] {
        var list = try choices()
        if let only {
            list = list.filter { $0.target == only }
            guard !list.isEmpty else { throw DefaultAppsError("betterlink keeps no app for \(only.label) (default-apps list).") }
        }
        return list.map { c in
            let e = entry(c)
            switch e.status {
            case .applied: return ApplyResult(entry: e, outcome: .alreadySet, problem: nil)
            case .appMissing:
                return ApplyResult(entry: e, outcome: .appMissing, problem: "\(e.appName) isn't on this Mac; \(c.target.label) keeps opening in \(e.current?.name ?? "the app it has").")
            case .notApplied:
                let before = e.current
                switch system.set(c.app, for: c.target) {
                case .changed:
                    if system.previous(c.target) == nil, let before { system.setPrevious(before.bundleId, for: c.target) }
                    return ApplyResult(entry: entry(c), outcome: .changed, problem: nil)
                case .kept:
                    return ApplyResult(entry: entry(c), outcome: .kept, problem: "macOS asked, and the answer was Keep (or no answer came).")
                case .failed(let why):
                    return ApplyResult(entry: entry(c), outcome: .failed, problem: DefaultAppChange.clause(why) + ".")
                }
            }
        }
    }
}
