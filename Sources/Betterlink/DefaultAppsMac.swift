import AppKit
import BetterlinkCore
import UniformTypeIdentifiers

/// Launch Services through NSWorkspace: what DefaultApps reads and changes.
///
/// Since macOS 26.4, macOS shows its own dialog ("Use" or "Keep") before
/// any default app changes, so `set` waits for that answer and then reads
/// the default back: the read, not the call's error, says what happened.
///
/// With BETTERLINK_HOME set (development and tests), changes are refused
/// unless BETTERLINK_DEFAULT_APPS=live says this Mac's real defaults may be
/// changed: they belong to the whole Mac, not to the test folder.
struct DefaultAppsMac: DefaultAppSystem {
    static let previousKey = "defaultApps.previous"

    private var workspace: NSWorkspace { .shared }

    private func type(_ t: DefaultAppTarget) -> UTType? {
        switch t.kind {
        case .fileExtension: UTType(filenameExtension: t.value)
        case .type: UTType(t.value)
        case .scheme: nil
        }
    }

    private func probe(_ t: DefaultAppTarget) -> URL? { t.kind == .scheme ? URL(string: "\(t.value):") : nil }

    func describe(_ t: DefaultAppTarget) -> DefaultAppTypeInfo {
        guard let ut = type(t) else { return DefaultAppTypeInfo() }
        return DefaultAppTypeInfo(name: ut.localizedDescription, identifier: ut.isDynamic ? nil : ut.identifier,
                                  extensions: ut.tags[.filenameExtension] ?? [])
    }

    func current(_ t: DefaultAppTarget) -> InstalledApp? {
        if let url = probe(t) { return workspace.urlForApplication(toOpen: url).flatMap(Self.app(at:)) }
        return type(t).flatMap { workspace.urlForApplication(toOpen: $0) }.flatMap(Self.app(at:))
    }

    func candidates(_ t: DefaultAppTarget) -> [InstalledApp] {
        let urls: [URL]
        if let url = probe(t) { urls = workspace.urlsForApplications(toOpen: url) }
        else if let ut = type(t) { urls = workspace.urlsForApplications(toOpen: ut) }
        else { urls = [] }
        // One row per app, the copy Launch Services lists first; betterlink never.
        var seen = Set<String>()
        return urls.compactMap(Self.app(at:))
            .filter { $0.bundleId != DefaultApps.selfBundleId && seen.insert($0.bundleId).inserted }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    func installed(_ bundleId: String) -> InstalledApp? {
        workspace.urlForApplication(withBundleIdentifier: bundleId).flatMap(Self.app(at:))
    }

    func find(_ query: String) -> InstalledApp? {
        let q = (query as NSString).expandingTildeInPath
        if q.hasSuffix(".app"), q.contains("/") { return Self.app(at: URL(fileURLWithPath: q)) }
        if q.contains("."), !q.contains(" "), let byId = installed(q) { return byId }
        // By name, where apps live.
        let name = q.hasSuffix(".app") ? q : q + ".app"
        let fm = FileManager.default
        let folders = ["/Applications", "/Applications/Utilities", "/System/Applications", "/System/Applications/Utilities",
                       (NSHomeDirectory() as NSString).appendingPathComponent("Applications")]
        for folder in folders {
            guard let items = try? fm.contentsOfDirectory(atPath: folder) else { continue }
            if let hit = items.first(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) {
                return Self.app(at: URL(fileURLWithPath: folder).appendingPathComponent(hit))
            }
        }
        return nil
    }

    func set(_ bundleId: String, for t: DefaultAppTarget) -> DefaultAppChange {
        let env = ProcessInfo.processInfo.environment
        if !(env["BETTERLINK_HOME"] ?? "").isEmpty && env["BETTERLINK_DEFAULT_APPS"] != "live" {
            return .failed("BETTERLINK_HOME is set, so this Mac's real default apps are left alone (set BETTERLINK_DEFAULT_APPS=live to change them)")
        }
        guard let app = workspace.urlForApplication(withBundleIdentifier: bundleId) else { return .failed("\(bundleId) isn't on this Mac") }
        let error: (any Error)?
        if let url = probe(t) {
            error = Self.wait { done in workspace.setDefaultApplication(at: app, toOpenURLsWithScheme: url.scheme ?? t.value, completion: done) }
        } else if let ut = type(t) {
            error = Self.wait { done in workspace.setDefaultApplication(at: app, toOpen: ut, completion: done) }
        } else {
            return .failed("macOS doesn't know the type \(t.value)")
        }
        if current(t)?.bundleId == bundleId { return .changed }
        // Keep in macOS's dialog comes back as a cancel: not a failure.
        if let ns = error as NSError?, !(ns.domain == NSCocoaErrorDomain && ns.code == NSUserCancelledError) {
            return .failed(ns.localizedDescription)
        }
        return .kept
    }

    func previous(_ t: DefaultAppTarget) -> String? {
        (MenuBarIcon.defaults().dictionary(forKey: Self.previousKey) as? [String: String])?[t.key]
    }

    func setPrevious(_ bundleId: String?, for t: DefaultAppTarget) {
        let d = MenuBarIcon.defaults()
        var all = (d.dictionary(forKey: Self.previousKey) as? [String: String]) ?? [:]
        all[t.key] = bundleId
        if all.isEmpty { d.removeObject(forKey: Self.previousKey) } else { d.set(all, forKey: Self.previousKey) }
    }

    static func app(at url: URL) -> InstalledApp? {
        guard let bundle = Bundle(url: url), let id = bundle.bundleIdentifier else { return nil }
        let name = FileManager.default.displayName(atPath: url.path)
        return InstalledApp(bundleId: id, name: name.hasSuffix(".app") ? String(name.dropLast(4)) : name, path: url.path)
    }

    /// Runs one NSWorkspace change and waits for its completion, which comes
    /// once the person has answered macOS's dialog. On the main thread the
    /// run loop keeps turning (the CLI's process), elsewhere it simply blocks
    /// (the window calls this off the main thread). At most two minutes.
    static func wait(_ start: (@escaping @Sendable ((any Error)?) -> Void) -> Void) -> (any Error)? {
        final class Box: @unchecked Sendable { var done = false; var error: (any Error)? }
        let box = Box(), lock = NSLock(), sem = DispatchSemaphore(value: 0)
        start { e in
            lock.lock(); box.error = e; box.done = true; lock.unlock()
            sem.signal()
        }
        let deadline = Date().addingTimeInterval(120)
        if Thread.isMainThread {
            while Date() < deadline {
                lock.lock(); let done = box.done; lock.unlock()
                if done { break }
                RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.1))
            }
        } else {
            _ = sem.wait(timeout: .now() + 120)
        }
        lock.lock(); defer { lock.unlock() }
        return box.error
    }
}
