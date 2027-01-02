import AppKit
import BetterlinkCore
import os
import SafariServices
import TabSyncCore

/// Safari's Tabs extension, from the app's side: the relay that stands in
/// for betterlink-tabhost (`SafariRelay`), the way commands reach the
/// extension (`SFSafariApplication.dispatchMessage`), and what the Sidebar
/// page says about it. Starts with `TabsModel.start()`.
@MainActor
final class SafariBridge: ObservableObject {
    static let shared = SafariBridge()

    /// The Safari extension's bundle id (browser-extension/safari/Info.plist).
    nonisolated static let extensionId = SafariCopies.extensionId
    private nonisolated static let log = Logger(subsystem: "com.wkoutre.betterlink", category: "safari")

    enum State: Equatable {
        /// Not looked at yet.
        case unknown
        /// This build has no app group (signed ad hoc): its extension can't reach it.
        case unsigned
        /// Safari doesn't know the extension (this copy of betterlink isn't the one it found).
        case notFound
        case off
        case on
    }

    @Published private(set) var state: State = .unknown
    /// Set when another betterlink already answers Safari's extension.
    @Published private(set) var problem: String?

    private var relay: SafariRelay?
    private var tokens: [NSObjectProtocol] = []

    /// The app group this copy is signed into (scripts/sign.sh adds it), read
    /// from its own signature. Nil for a build signed ad hoc, whose
    /// extension can't reach it.
    nonisolated static let appGroup: String? = SafariRelay.claimedAppGroup()

    nonisolated static var safariRunning: Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: Browser.safariBundleId).isEmpty
    }

    private var running = false
    /// Raised by `stop()`, so a relay that finishes starting after it is closed again.
    private var generation = 0

    /// Starts the relay. Returns at once: finding the group container and
    /// listening in it happen off the main thread, because both go through
    /// macOS (containermanagerd, the container's protection), and the main
    /// thread must never wait on macOS's answer. The relay is in place, and
    /// `problem` set, when that finishes.
    func start() {
        guard !running else { return }
        running = true
        guard let group = Self.appGroup else {
            state = .unsigned
            return
        }
        let generation = self.generation
        DispatchQueue.global(qos: .utility).async {
            // Found the one way macOS lets a signed app into its group's
            // container without asking (`SafariRelay.groupSocketPath`).
            guard let dir = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group) else {
                DispatchQueue.main.async { SafariBridge.shared.started(nil, .failed("macOS has no container for app group \(group)"), generation) }
                return
            }
            let relay = SafariRelay(
                groupSocketPath: SafariRelay.groupSocketPath(container: dir),
                safariPid: { Int(NSRunningApplication.runningApplications(withBundleIdentifier: Browser.safariBundleId).first?.processIdentifier ?? 0) },
                onCommand: { instance, line in
                    DispatchQueue.main.async { SafariBridge.shared.dispatch(instance: instance, command: line) }
                })
            let result = relay.start()
            DispatchQueue.main.async { SafariBridge.shared.started(relay, result, generation) }
        }
        if tokens.isEmpty {
            let center = NSWorkspace.shared.notificationCenter
            tokens.append(center.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { note in
                guard (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier == Browser.safariBundleId else { return }
                // Safari's copies went with it: their sessions end in every hub.
                MainActor.assumeIsolated { SafariBridge.shared.relay?.closeHosts() }
            })
            tokens.append(center.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { note in
                guard (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier == Browser.safariBundleId else { return }
                // Someone may have just turned the extension on or off in Safari Settings.
                MainActor.assumeIsolated { SafariBridge.shared.refreshState() }
            })
        }
        refreshState()
    }

    /// The relay finished starting (on the main thread).
    private func started(_ relay: SafariRelay?, _ result: SafariRelay.Start, _ generation: Int) {
        guard running, generation == self.generation else {
            relay?.stop()
            return
        }
        switch result {
        case .listening: problem = nil
        case .taken: problem = "Another copy of betterlink is connected to Safari's extension. Quit it to connect this one."
        case .failed(let why):
            problem = "Couldn't listen for Safari's extension: \(why)"
            Self.log.error("relay: \(why, privacy: .public)")
        }
        self.relay = relay
        guard problem == nil else { return }
        // This copy holds the group socket, so it is the one Safari's
        // extension reaches: it takes the extension back from any other copy
        // registered (SafariCopies says why), then says it is here.
        claimExtension { _ in
            // An extension already running waits out its backoff otherwise. Only
            // while Safari is open: a message to its extension would open Safari.
            if Self.safariRunning { SafariBridge.shared.send(name: "host", userInfo: ["id": UUID().uuidString]) }
        }
    }

    /// This copy's Safari extension, inside the app.
    nonisolated static var ownExtensionPath: String? {
        guard let url = Bundle.main.builtInPlugInsURL?.appendingPathComponent("betterlink-tabs.appex"),
              FileManager.default.fileExists(atPath: url.path) else { return nil }
        return url.path
    }

    private var claiming = false
    private var afterClaim: [(Bool) -> Void] = []

    /// Takes every other registered copy of the extension out of PlugInKit's
    /// registry, off the main thread (pluginkit asks pkd), then refreshes the
    /// state and calls `then(removedAny)` on the main thread. A test or dev
    /// build run with BETTERLINK_HOME leaves the registry alone, so it never
    /// takes Safari from the installed betterlink.
    private func claimExtension(then: @escaping (Bool) -> Void) {
        afterClaim.append(then)
        guard !claiming else { return }
        claiming = true
        let devHome = !(ProcessInfo.processInfo.environment["BETTERLINK_HOME"] ?? "").isEmpty
        let own = Self.ownExtensionPath
        DispatchQueue.global(qos: .utility).async {
            var removed: [String] = []
            if !devHome, let own {
                removed = SafariCopies.claim(own: own, pluginkit: Self.pluginkit)
                for path in removed { Self.log.notice("took Safari's extension back from \(path, privacy: .public)") }
            }
            DispatchQueue.main.async {
                let bridge = SafariBridge.shared
                bridge.claiming = false
                let waiting = bridge.afterClaim
                bridge.afterClaim = []
                bridge.refreshState(claimIfLost: false)
                for f in waiting { f(!removed.isEmpty) }
            }
        }
    }

    /// Runs /usr/bin/pluginkit and returns what it printed, or nil.
    nonisolated static func pluginkit(_ args: [String]) -> String? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/pluginkit")
        p.arguments = args
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return nil }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return p.terminationStatus == 0 ? String(decoding: data, as: UTF8.self) : nil
    }

    /// Safari answered "no extension found": the identifier led it to another copy.
    nonisolated static func noExtensionFound(_ error: Error?) -> Bool {
        guard let error = error as NSError? else { return false }
        return error.domain == SFErrorDomain && error.code == SFErrorCode.noExtensionFound.rawValue
    }

    /// Closes the relay and its sockets (the app is quitting).
    func stop() {
        running = false
        generation += 1
        relay?.stop()
        relay = nil
    }

    /// Asks Safari whether the extension is on. When Safari answers that it
    /// found no extension and `claimIfLost`, another copy was registered since
    /// (it was opened), so this copy takes the extension back and asks again.
    func refreshState(claimIfLost: Bool = true) {
        guard Self.appGroup != nil else { state = .unsigned; return }
        SFSafariExtensionManager.getStateOfSafariExtension(withIdentifier: Self.extensionId) { s, error in
            let next: State = error != nil || s == nil ? .notFound : (s!.isEnabled ? .on : .off)
            let lost = Self.noExtensionFound(error)
            DispatchQueue.main.async {
                let bridge = SafariBridge.shared
                if bridge.state != next { bridge.state = next }
                // Another copy registered since (it was opened): take the extension back.
                if lost, claimIfLost, bridge.relay != nil, bridge.problem == nil, !bridge.claiming { bridge.claimExtension { _ in } }
            }
        }
    }

    /// Opens Safari Settings at the extension, where a person turns it on.
    func openSettings() {
        SFSafariApplication.showPreferencesForExtension(withIdentifier: Self.extensionId) { error in
            if let error { Self.log.error("settings: \(error.localizedDescription, privacy: .public)") }
        }
    }

    /// Hands one command to the copy of the extension it is for.
    private func dispatch(instance: String, command: Data) {
        guard Self.safariRunning, let text = String(data: command, encoding: .utf8) else { return }
        send(name: "cmd", userInfo: ["instance": instance, "cmd": text])
    }

    private func send(name: String, userInfo: [String: Any], again: Bool = true) {
        let box = UncheckedBox(userInfo)
        SFSafariApplication.dispatchMessage(withName: name, toExtensionWithIdentifier: Self.extensionId, userInfo: userInfo) { error in
            guard let error else { return }
            Self.log.error("dispatch \(name, privacy: .public): \(error.localizedDescription, privacy: .public)")
            // Safari took the identifier to another copy of betterlink. Take
            // the extension back, and send it once more only if a copy went.
            guard again, Self.noExtensionFound(error) else { return }
            DispatchQueue.main.async {
                SafariBridge.shared.claimExtension { removedAny in
                    if removedAny { SafariBridge.shared.send(name: name, userInfo: box.value, again: false) }
                }
            }
        }
    }

    /// Carries a [String: Any] across to the main thread.
    private struct UncheckedBox: @unchecked Sendable { let value: [String: Any]; init(_ v: [String: Any]) { value = v } }

    /// The line under Safari's row on the Sidebar page.
    func line(connected: Int, version: String?) -> String {
        switch state {
        case .unsigned:
            return "Safari needs a signed copy of betterlink: this one is signed ad hoc, so Safari's extension can't reach it."
        case .notFound:
            return "Safari doesn't list betterlink Tabs yet. Open betterlink from Applications once, then open Safari Settings."
        case .off, .unknown:
            return "Turn on betterlink Tabs in Safari Settings, Extensions, and set it to Always Allow on Every Website."
        case .on:
            if connected == 0 {
                return Self.safariRunning
                    ? "On in Safari. It connects once it is allowed on every website (Safari Settings, Extensions)."
                    : "On in Safari. It connects when Safari opens."
            }
            let v = version.map { " (\($0))" } ?? ""
            return connected == 1 ? "Connected\(v)." : "Connected in \(connected) Safari profiles\(v)."
        }
    }
}
