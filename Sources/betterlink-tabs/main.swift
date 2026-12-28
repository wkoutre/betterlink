// betterlink-tabs: the app side without a UI. Connects to every running host,
// prints each event with its browser -> app latency, and accepts commands:
//
//   open <url>             open a tab in the first browser's focused window
//   close <tabId> [...]    close a tab, or several at once
//   activate <tabId>       focus a tab
//   move <tabId> <index>   move a tab within its window
//   mute | unmute <tabId>  silence a tab, or let it play again
//   duplicate <tabId>      open the same page in a second tab
//   reload <tabId>         load the page again
//   navigate <tabId> <url> send a tab to another page
//   group <tabId> [...]    put tabs in a new tab group
//   ungroup <tabId> [...]  take tabs out of their groups
//   collapse | expand <groupId>  collapse or expand a tab group
//   list                   print every window and tab
//   reload-extension       ask the extension to restart from its files on disk
//   capture <windowId>     picture the tab in front of a window (tab switcher);
//                          prints each picture that comes, its size and how long
//                          after the ask
//   act <name> [json]      run a Command Bar action, e.g. act zoom {"tabId":5,"by":0.1}
//
// --browser <name> sends commands to that browser's first copy (Safari, Chrome…)
// instead of the first one connected.
// --json prints one JSON object per state change instead (used by the e2e test).
// --locate <instance> <data folder> prints the profile folder whose extension
// storage holds that copy's id (ProfileLocator, as the app finds it) and exits.
import Foundation
import TabSyncCore

setvbuf(stdout, nil, _IOLBF, 0)
if let i = CommandLine.arguments.firstIndex(of: "--locate"), CommandLine.arguments.count > i + 2 {
    let found = ProfileLocator.directory(instance: CommandLine.arguments[i + 1], dataFolder: URL(fileURLWithPath: CommandLine.arguments[i + 2]))
    print(found ?? "")
    exit(found == nil ? 1 : 0)
}
let jsonMode = CommandLine.arguments.contains("--json")
let onlyBrowser: String? = CommandLine.arguments.firstIndex(of: "--browser").flatMap {
    CommandLine.arguments.count > $0 + 1 ? CommandLine.arguments[$0 + 1] : nil
}
/// When each window's last capture was asked, to print how long its picture took.
final class Asked: @unchecked Sendable {
    private let lock = NSLock()
    private var at: [Int: Double] = [:]
    func set(_ w: Int, _ t: Double) { lock.withLock { at[w] = t } }
    func take(_ w: Int) -> Double? { lock.withLock { at.removeValue(forKey: w) } }
}
let asked = Asked()

func emit(_ obj: [String: Any]) {
    if let d = try? JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys]), let s = String(data: d, encoding: .utf8) {
        print(s)
    }
}

func render(_ sessions: [BrowserSession]) -> [[String: Any]] {
    sessions.map { s in
        [
            "browser": s.browser,
            "pid": s.pid,
            "windows": s.store.orderedWindows.map { w in
                ["id": w.window.id, "focused": w.window.focused,
                 "tabs": w.tabs.map { ["id": $0.id, "url": $0.url, "favIconUrl": $0.favIconUrl, "title": $0.title, "active": $0.active, "muted": $0.muted, "groupId": $0.groupId] as [String: Any] },
                 "groups": w.groups.values.sorted { $0.id < $1.id }.map { ["id": $0.id, "title": $0.title, "color": $0.color, "collapsed": $0.collapsed] as [String: Any] }] as [String: Any]
            },
            "ops": s.ops.sorted(),
            "acts": s.acts.sorted(),
            "extension": s.extensionVersion ?? "",
            "instance": s.instance ?? "",
            "hasSnapshot": s.store.hasSnapshot,
            // What a copy that sent no tabs says it waits on the browser for (0.7).
            "waitingOn": s.stall.map { ["step": $0.step, "since": $0.since] as [String: Any] } ?? NSNull(),
        ]
    }
}

let hub = SyncHub(onLine: { path, m in
    // An answer that names a tab: the one an open or a duplicate made.
    if jsonMode, m.type == "ack", let tab = m.tabId { emit(["ack": ["ok": m.ok ?? false, "tabId": tab]]) }
    if m.type == "preview" {
        let bytes = m.image?.utf8.count ?? 0
        let after = m.windowId.flatMap { asked.take($0) }.map { nowMs() - $0 }
        if jsonMode {
            var p: [String: Any] = ["tabId": m.tabId ?? -1, "windowId": m.windowId ?? -1, "bytes": bytes, "jpeg": m.image?.hasPrefix("data:image/jpeg;base64,") == true]
            if let after { p["afterAskMs"] = after }
            emit(["preview": p])
        } else {
            print("[preview] tab \(m.tabId ?? -1) window \(m.windowId ?? -1) \(bytes / 1024) KB" + (after.map { String(format: ", %.0f ms after the ask", $0) } ?? ""))
        }
        return
    }
    if !jsonMode, m.type == "ack", m.result != nil || m.error != nil {
        let result = m.result.flatMap { try? JSONEncoder().encode($0) }.flatMap { String(data: $0, encoding: .utf8) } ?? ""
        print("[ack] ok \(m.ok ?? false) \(m.error ?? "") \(result)")
    }
    guard !jsonMode, m.type == "event" else { return }
    let ms = m.t.map { String(format: "%.1f ms", nowMs() - $0) } ?? "?"
    let what = m.tab.map { "\($0.id) \($0.url)" } ?? m.tabId.map(String.init) ?? m.windowId.map { "window \($0)" } ?? ""
    print("[\(ms)] \(m.kind ?? "?") \(what)")
}, onChange: { sessions in
    guard jsonMode else { return }
    var out: [String: Any] = ["sessions": render(sessions), "t": nowMs()]
    if let s = sessions.first {
        if let l = s.lastEventLatencyMs { out["eventLatencyMs"] = l }
        if let k = s.lastEventKind { out["lastEvent"] = k }
        if let r = s.lastCommandRoundTripMs { out["commandRoundTripMs"] = r }
    }
    emit(out)
})
hub.start()
if !jsonMode { print("watching \(SocketDirectory.path)") }

func listAll() {
    for s in hub.current {
        print("\(s.browser) (pid \(s.pid))")
        for w in s.store.orderedWindows {
            print("  window \(w.window.id)\(w.window.focused ? " *" : "")")
            for t in w.tabs { print("    \(t.active ? ">" : " ") \(t.id)  \(t.title.prefix(50))  \(t.url)") }
        }
    }
}

while let line = readLine() {
    let parts = line.split(separator: " ", maxSplits: 1).map(String.init)
    guard let verb = parts.first,
          let target = hub.current.first(where: { onlyBrowser == nil || $0.browser.caseInsensitiveCompare(onlyBrowser!) == .orderedSame }) else { continue }
    let arg = parts.count > 1 ? parts[1] : ""
    switch verb {
    case "open": hub.send(.open(arg), to: target.socketPath)
    case "close":
        let ids = arg.split(separator: " ").compactMap { Int($0) }
        if ids.count == 1 { hub.send(.close(ids[0]), to: target.socketPath) } else if ids.count > 1 { hub.send(.close(ids), to: target.socketPath) }
    case "activate": if let id = Int(arg) { hub.send(.activate(id), to: target.socketPath) }
    case "move":
        let n = arg.split(separator: " ").compactMap { Int($0) }
        if n.count == 2 { hub.send(.move(n[0], to: n[1]), to: target.socketPath) }
    case "mute": if let id = Int(arg) { hub.send(.mute(id, true), to: target.socketPath) }
    case "unmute": if let id = Int(arg) { hub.send(.mute(id, false), to: target.socketPath) }
    case "duplicate": if let id = Int(arg) { hub.send(.duplicate(id), to: target.socketPath) }
    case "reload": if let id = Int(arg) { hub.send(.reload(id), to: target.socketPath) }
    case "navigate":
        let p = arg.split(separator: " ", maxSplits: 1).map(String.init)
        if p.count == 2, let id = Int(p[0]) { hub.send(.navigate(id, to: p[1]), to: target.socketPath) }
    case "group":
        let ids = arg.split(separator: " ").compactMap { Int($0) }
        if !ids.isEmpty { hub.send(.group(ids), to: target.socketPath) }
    case "ungroup":
        let ids = arg.split(separator: " ").compactMap { Int($0) }
        if !ids.isEmpty { hub.send(.ungroup(ids), to: target.socketPath) }
    case "collapse", "expand": if let id = Int(arg) { hub.send(.updateGroup(id, collapsed: verb == "collapse"), to: target.socketPath) }
    case "list": listAll()
    case "reload-extension": hub.send(.reloadSelf(), to: target.socketPath)
    case "capture":
        if let w = Int(arg) { asked.set(w, nowMs()); hub.send(.capture(windowId: w), to: target.socketPath) }
    case "act":
        let p = arg.split(separator: " ", maxSplits: 1).map(String.init)
        guard let name = p.first else { break }
        var args: [String: JSONValue] = [:]
        if p.count == 2, let data = p[1].data(using: .utf8),
           case .object(let o)? = try? JSONDecoder().decode(JSONValue.self, from: data) { args = o }
        hub.send(.act(name, args), to: target.socketPath)
    // Every connection: whether its copy runs and what it waits on.
    case "ping": for s in hub.current { hub.send(.ping(), to: s.socketPath) }
    default: print("commands: open <url> | close <tabId> [...] | activate | move <tabId> <index> | mute | unmute | duplicate | reload | navigate <tabId> <url> | group | ungroup | collapse | expand | list | reload-extension | capture <windowId> | act <name> [json]")
    }
}
// stdin closed: keep streaming until killed
dispatchMain()
