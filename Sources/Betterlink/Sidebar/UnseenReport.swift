import AppKit
import TabSyncCore

/// What the pairing saw when a sidebar couldn't see its window's tabs, for
/// a person to send in: ~/Library/Logs/betterlink/sidebar-unseen.json,
/// replaced each time (at most every `UnseenRecovery.again`). It stays on
/// this Mac and holds the windows' and active tabs' titles.
@MainActor
enum UnseenReport {
    static var file: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/betterlink/sidebar-unseen.json")
    }

    static func write(windows: [WindowPairing.Window], stuck: Set<Int>, others: [Int: [WindowBounds]],
                      sessions: [BrowserSession], byFocus: [Int: WindowPairing.Hit]) {
        func frame(_ b: WindowBounds?) -> Any { b.map { [$0.left, $0.top, $0.width, $0.height] } ?? NSNull() }
        let pids = Set(windows.map(\.pid))
        let obj: [String: Any] = [
            "at": ISO8601DateFormatter().string(from: Date()),
            "app": Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?",
            "macOS": ProcessInfo.processInfo.operatingSystemVersionString,
            "windows": windows.map { w in
                ["id": w.id, "pid": w.pid, "app": w.app, "title": w.title, "frame": frame(w.frame), "focused": w.focused,
                 "stuck": stuck.contains(w.id), "byFocus": byFocus[w.id].map { "\($0.windowId)" } ?? NSNull()] as [String: Any]
            },
            "unlisted": others.filter { pids.contains($0.key) }.map { pid, b in ["pid": pid, "frames": b.map(frame)] as [String: Any] },
            "sessions": sessions.filter { s in windows.contains { !WindowPairing.candidates(pid: $0.pid, app: $0.app, in: [s]).isEmpty } }.map { s in
                ["browser": s.browser, "browserPid": s.browserPid, "profile": TabsModel.profileName(of: s) ?? NSNull(),
                 "extension": s.extensionVersion ?? NSNull(), "hasSnapshot": s.store.hasSnapshot,
                 "windows": s.store.orderedWindows.map { e in
                     ["id": e.id, "focused": e.window.focused, "type": e.window.type ?? NSNull(), "frame": frame(e.window.bounds),
                      "tabs": e.tabs.count, "activeTitle": e.tabs.first(where: \.active)?.title ?? NSNull()] as [String: Any]
                 }] as [String: Any]
            },
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys]) else { return }
        let url = file
        DispatchQueue.global(qos: .utility).async {
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: url, options: .atomic)
        }
    }
}
