import AppKit
import TabSyncCore

/// What the pairing saw when a sidebar couldn't see its window's tabs, or
/// lost the browser window it was showing, for a person to send in:
/// ~/Library/Logs/betterlink/sidebar-unseen.json, replaced each time (at most
/// every `UnseenReporting.again`). It stays on this Mac and holds the windows'
/// and active tabs' titles.
@MainActor
enum UnseenReport {
    static var file: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/betterlink/sidebar-unseen.json")
    }

    /// `reason`: "unseen" (stuck on can't see) or "lost" (a shown sidebar's
    /// pairing let go). `lost`: what each such window was paired with.
    static func write(reason: String, windows: [WindowPairing.Window], stuck: Set<Int>, lost: [Int: WindowPairing.Hit] = [:],
                      others: [Int: [WindowBounds]], sessions: [BrowserSession], byFocus: [Int: WindowPairing.Hit]) {
        func frame(_ b: WindowBounds?) -> Any { b.map { [$0.left, $0.top, $0.width, $0.height] } ?? NSNull() }
        let pids = Set(windows.map(\.pid))
        // For a window that lost its pairing: whether its title and frame
        // still say it is the browser window it was showing.
        func was(_ w: WindowPairing.Window) -> Any {
            guard let hit = lost[w.id] else { return NSNull() }
            let e = sessions.first { $0.id == hit.session }?.store.entry(hit.windowId)
            let active = e?.tabs.first(where: \.active)?.title ?? ""
            var titled: Any = NSNull(), distance: Any = NSNull()
            if !w.title.isEmpty, !active.isEmpty { titled = WindowPairing.titled(w.title, by: active) }
            if let f = w.frame, let b = e?.window.bounds { distance = b.distance(to: f) }
            return ["session": hit.session, "windowId": hit.windowId, "listed": e != nil, "titled": titled, "distance": distance]
                as [String: Any]
        }
        let obj: [String: Any] = [
            "reason": reason,
            "at": ISO8601DateFormatter().string(from: Date()),
            "app": Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?",
            "macOS": ProcessInfo.processInfo.operatingSystemVersionString,
            "windows": windows.map { w in
                ["id": w.id, "pid": w.pid, "app": w.app, "title": w.title, "frame": frame(w.frame), "focused": w.focused,
                 "stuck": stuck.contains(w.id), "was": was(w), "byFocus": byFocus[w.id].map { "\($0.windowId)" } ?? NSNull()] as [String: Any]
            },
            "unlisted": others.filter { pids.contains($0.key) }.map { pid, b in ["pid": pid, "frames": b.map(frame)] as [String: Any] },
            "sessions": sessions.filter { s in windows.contains { !WindowPairing.candidates(pid: $0.pid, app: $0.app, in: [s]).isEmpty } }.map { s in
                ["browser": s.browser, "browserPid": s.browserPid, "profile": TabsModel.profileName(of: s) ?? NSNull(),
                 "extension": s.extensionVersion ?? NSNull(), "hasSnapshot": s.store.hasSnapshot,
                 "waitingOn": s.stall.map { ["step": $0.step, "since": $0.since] as [String: Any] } ?? NSNull(),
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
