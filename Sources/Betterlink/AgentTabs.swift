import AppKit
import os
import SafariServices
import BetterlinkCore
import TabSyncCore

/// `betterlink tabs …` and `betterlink sidebar settings …`: the live side of
/// the sidebar for agents. Tab commands talk to the browsers' Tabs hosts over
/// the same sockets the app uses (SyncHub), so they work while betterlink
/// runs or not, as long as a browser with the Tabs extension is open. Tab ids
/// are the browser's own (tabs list).
extension AgentCommand {
    static let tabCommands = [
        "tabs.list", "tabs.open", "tabs.close", "tabs.activate", "tabs.move", "tabs.mute",
        "tabs.duplicate", "tabs.reload", "tabs.navigate", "tabs.new-window", "tabs.close-others", "tabs.close-below", "tabs.clear", "tabs.rename", "tabs.send", "tabs.find", "tabs.copy-link",
        "tabs.save", "sidebar.folders.open", "sidebar.folders.close-tabs",
        "tabs.group", "tabs.ungroup", "tabs.group-set", "tabs.group-close", "tabs.group-save",
        "tabs.extension", "tabs.helper.list", "tabs.helper.set",
        "sidebar.settings.get", "sidebar.settings.set",
        "sidebar.undo", "sidebar.redo", "sidebar.history",
        "bar.search", "bar.show", "bar.run",
    ]

    static func runTabCommand(_ command: String, _ input: [String: Any]) -> Data {
        if command == "sidebar.settings.get" { return AgentResponseJSON.success(sidebarSettings()) }
        if command == "sidebar.settings.set" { return setSidebarSettings(input) }
        if command == "tabs.extension" { return tabsExtension(input) }
        if command == "tabs.helper.list" { return AgentResponseJSON.success(["browsers": tabHelpers()]) }
        if command == "tabs.helper.set" { return setTabHelper(input) }
        if command == "sidebar.history" { return sidebarHistory() }
        if command == "sidebar.undo" || command == "sidebar.redo" { return sidebarTurn(forward: command == "sidebar.redo", skip: input["skip"] as? Bool == true) }
        if command == "bar.show" { return barShow() }
        if command == "bar.search" { return barSearch(input) }
        if command == "bar.run" { return barRun(input) }
        let acks = Acks()
        let hub = SyncHub(onLine: { _, m in if m.type == "ack", let id = m.id { acks.record(id, ok: m.ok == true, error: m.error, tab: m.tabId) } },
                          onChange: { _ in })
        hub.start()
        let sessions = waitForSessions(hub)
        guard !sessions.isEmpty else {
            return AgentResponseJSON.failure("No browser with the betterlink Tabs extension is connected. Open Chrome (or another attached browser) with the extension on.")
        }
        do {
            return AgentResponseJSON.success(try tabCommand(command, input, hub, sessions, acks))
        } catch let e as TabError {
            return AgentResponseJSON.failure(e.message)
        } catch {
            return AgentResponseJSON.failure("\(error)")
        }
    }

    struct TabError: Error { let message: String }

    /// Whether `browser` (a name or bundle id, as given) is this session's;
    /// every one is when none was given.
    static func isBrowser(_ s: BrowserSession, _ browser: String?) -> Bool {
        guard let wanted = browser?.lowercased() else { return true }
        return s.browser.lowercased() == wanted || Browser.known.first(where: { $0.name == s.browser })?.bundleId.lowercased() == wanted
    }

    /// `sessions`, the browser profile you used last first (`FrontFirst`).
    static func frontFirst(_ sessions: [BrowserSession]) -> [BrowserSession] {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        let onScreen = list.compactMap { info -> FrontFirst.OnScreen? in
            guard info[kCGWindowLayer as String] as? Int == 0, let pid = info[kCGWindowOwnerPID as String] as? Int,
                  let b = (info[kCGWindowBounds as String] as? NSDictionary).flatMap({ CGRect(dictionaryRepresentation: $0) }),
                  b.width >= 100, b.height >= 100 else { return nil }
            return .init(pid: pid, bounds: WindowBounds(left: b.minX, top: b.minY, width: b.width, height: b.height))
        }
        return FrontFirst.order(sessions, frontPid: NSWorkspace.shared.frontmostApplication.map { Int($0.processIdentifier) }, onScreen: onScreen)
    }

    /// The browser profile a command that names no window or tab acts in: the
    /// one you used last, of `browser` when given.
    private static func session(_ sessions: [BrowserSession], browser: String?) throws -> BrowserSession {
        if let s = frontFirst(sessions.filter { isBrowser($0, browser) }).first { return s }
        var seen = Set<String>()
        let names = sessions.map(\.browser).filter { seen.insert($0).inserted }.joined(separator: ", ")
        throw TabError(message: "No connected browser is \(browser ?? "open"). Connected now: \(names) (tabs helpers).")
    }

    // MARK: The Command Bar (`CommandBar`)

    /// Tells the running app to open the Command Bar over the browser window in front.
    static let barNotice = Notification.Name("com.wkoutre.betterlink.bar.show")
    /// The app's answer to `barNotice`, with the same object, once the bar shows.
    static let barShownNotice = Notification.Name("com.wkoutre.betterlink.bar.shown")

    /// `bar show`: the Command Bar, as its shortcut opens it.
    static func barShow() -> Data {
        // Only the running app answers (`barShownNotice`); a process that merely
        // shares its bundle id, such as another betterlink command, never does.
        let center = DistributedNotificationCenter.default()
        let token = UUID().uuidString
        let answered = OSAllocatedUnfairLock(initialState: false)
        let observer = center.addObserver(forName: barShownNotice, object: token, queue: nil) { _ in answered.withLock { $0 = true } }
        defer { center.removeObserver(observer) }
        center.postNotificationName(barNotice, object: token, userInfo: nil, deliverImmediately: true)
        let deadline = Date().addingTimeInterval(2)
        while !answered.withLock({ $0 }) && Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.05)) }
        guard answered.withLock({ $0 }) else { return AgentResponseJSON.failure("betterlink isn't running; open it first (open -a betterlink).") }
        return AgentResponseJSON.success(["shown": true])
    }

    /// `bar search`: what the Command Bar finds for the words given, with the
    /// command that does the same for each. Tabs in every connected browser,
    /// every Sidebar Profile's saved links, the browsers' own pages and
    /// betterlink's pages. Actions on the tab in front are the bar's only.
    static func barSearch(_ input: [String: Any]) -> Data {
        guard let query = input["query"] as? String, !query.trimmingCharacters(in: .whitespaces).isEmpty else {
            return AgentResponseJSON.failure("Give query: words to look for.")
        }
        let acks = Acks()
        let hub = SyncHub(onLine: { _, m in
            if m.type == "ack", let i = m.id { acks.record(i, ok: m.ok == true, error: m.error, result: m.result) }
        }, onChange: { _ in })
        hub.start()
        let sessions = waitForSessions(hub)
        /// Asks the browser in front for what only it knows (closed tabs, bookmarks, history), as the bar does.
        func ask(_ s: BrowserSession, _ cmd: Command) -> JSONValue? {
            hub.send(cmd, to: s.socketPath)
            guard acks.wait(cmd.id, seconds: 3)?.ok == true else { return nil }
            return acks.result(cmd.id)
        }
        var entries: [CommandBar.Entry] = []
        var tabCLI: [String: String] = [:]
        for s in sessions {
            for w in s.store.orderedWindows {
                for t in w.tabs {
                    let id = s.socketPath + "|" + String(t.id)
                    entries.append(.init(id: id, kind: .tab, title: t.title.isEmpty ? TabSearch.shown(t.url) : t.title, detail: TabSearch.shown(t.url), url: t.url))
                    tabCLI[id] = "betterlink tabs activate --tab \(t.id)" + (sessions.count > 1 ? " --browser \(shellQuoted(s.browser))" : "")
                }
            }
        }
        var links: [String: String] = [:]
        var favorites: [String: Int] = [:]
        if let lib = try? SidebarStore(folder: SettingsFolder.resolve()).load() {
            for p in lib.profiles {
                favorites.merge(CommandBar.favoritePositions(p)) { a, _ in a }
                for l in p.allLinks where links["saved:" + l.id.uuidString] == nil {
                    entries.append(.init(id: "saved:" + l.id.uuidString, kind: .saved, title: l.title, detail: TabSearch.shown(l.url),
                                         keywords: p.name))
                    links["saved:" + l.id.uuidString] = l.url
                }
            }
        }
        entries += BetterlinkPages.entries
        // The actions the browser in front can run on its tab in front, and
        // what only it knows: recently closed tabs, the Reading List, bookmarks and history.
        if let front = barFront(sessions, browser: input["browser"] as? String) {
            entries += CommandBar.actions(barContext(front)).filter { !appOnly.contains($0.id) }
            let s = front.session
            if s.can(act: "recent"), let r = ask(s, .act("recent")) { entries += CommandBarPanel.recentEntries(r) }
            if s.can(act: "find"), let r = ask(s, .act("find", ["text": .string(query)])) { entries += CommandBarPanel.foundEntries(r) }
        }
        if let chromium = sessions.first(where: { s in Browser.known.first { $0.name == s.browser }?.family == .chromium }) {
            entries += CommandBar.browserPages(.chromium)
            if let search = CommandBar.settingsSearch(query, browser: CommandBar.shortName(chromium.browser)) { entries.append(search) }
        }
        let limit = (input["limit"] as? Int).map { max(1, min($0, 100)) } ?? 20
        let results = CommandBar.rank(query, entries, canSearch: !sessions.isEmpty, limit: limit)
        // The keys that do the same, as the bar's rows show them: from the
        // sidebar's settings as saved (only the app knows which macOS refused).
        let d = MenuBarIcon.defaults()
        let settings = SidebarSettings.load(d)
        let keys = CommandBar.Keys.working(enabled: settings.enabled, toggle: settings.shortcut, find: settings.findShortcut,
                                           favorites: settings.favoriteShortcuts, picked: settings.picked, pro: ProLicense.current().isPro)
        return AgentResponseJSON.success(["results": results.map { r -> [String: Any] in
            let e = r.entry
            var out: [String: Any] = ["kind": e.kind.rawValue, "title": e.title, "detail": e.detail]
            if let s = CommandBar.shortcut(for: e, keys, favorites: favorites) { out["shortcut"] = s.display }
            switch e.kind {
            case .tab: out["cli"] = tabCLI[e.id] ?? NSNull()
            case .saved: out["url"] = links[e.id] ?? ""; out["cli"] = openLine(links[e.id] ?? "")
            case .browserPage, .open, .search:
                let url = e.id == "page:settings-search" ? e.detail : TabsModel.normalize(e.detail)
                out["cli"] = openLine(url)
            case .closed, .bookmark, .reading, .history:
                out["url"] = e.url; out["cli"] = openLine(e.url)
            case .setting: out["page"] = String(e.id.dropFirst("setting:".count)); out["cli"] = NSNull()
            case .action:
                out["id"] = e.id
                if appOnly.contains(e.id) || e.id.hasPrefix("tab.send.") { out["cli"] = NSNull() } else { out["cli"] = "betterlink bar run " + shellQuoted(e.id) }
            }
            return out
        }])
    }

    /// The `tabs open` line for an address, or null for one it refuses (a
    /// bookmarked script).
    static func openLine(_ url: String) -> Any {
        CommandBar.openable(url).map { "betterlink tabs open " + shellQuoted($0) } ?? NSNull()
    }

    /// Actions only the app's own Command Bar runs (they need the sidebar or its window).
    static let appOnly: Set<String> = ["tab.favorite", "sidebar.show", "sidebar.hide", "bar.shortcut",
                                       "sidebar.undo", "sidebar.redo", "tab.recentBack", "tab.recentForward", "tab.above", "tab.below"]

    /// What the bar's actions need to know about where they act.
    static func barContext(_ p: CommandBarActions.Place) -> CommandBar.Context {
        var c = CommandBar.Context()
        c.ops = p.session.ops; c.acts = p.session.acts; c.hasWindow = p.windowId != nil
        if Browser.known.first(where: { $0.name == p.session.browser })?.family == .chromium { c.newTabPage = "chrome://newtab/" }
        if let t = p.tab {
            c.hasTab = !t.url.isEmpty; c.muted = t.muted; c.audible = t.audible; c.pinned = t.pinned; c.grouped = t.groupId != TabGroup.none
        }
        return c
    }

    /// The browser window in front (of `browser` when given) and its tab in front.
    static func barFront(_ sessions: [BrowserSession], browser: String?) -> CommandBarActions.Place? {
        let pool = sessions.filter { isBrowser($0, browser) }
        return CommandBarActions.front(frontFirst(pool), frontPid: NSWorkspace.shared.frontmostApplication.map { Int($0.processIdentifier) })
    }

    /// `bar run`: what picking a Command Bar action does, on the tab given or
    /// the one in front. An action that opens a page (Clear Browsing Data,
    /// Manage Extensions) answers with its choices; running a choice that
    /// deletes or changes a setting (`do:` ids) needs confirm, as the bar's
    /// own confirm row does.
    static func barRun(_ input: [String: Any]) -> Data {
        guard let id = input["id"] as? String, !id.trimmingCharacters(in: .whitespaces).isEmpty else {
            return AgentResponseJSON.failure("Give id: an action's id (bar search lists them with their ids).")
        }
        if id == "sidebar.undo" || id == "sidebar.redo" {
            return AgentResponseJSON.failure("\(id) runs only in the Command Bar itself; betterlink sidebar \(id == "sidebar.undo" ? "undo" : "redo") does the same.")
        }
        if id.hasPrefix("tab.send.") {
            return AgentResponseJSON.failure("\(id) runs only in the Command Bar itself (bar show); tabs send moves a tab to another browser.")
        }
        if appOnly.contains(id) {
            return AgentResponseJSON.failure("\(id) runs only in the Command Bar itself (bar show).")
        }
        if id == "bar.clearLearned" || id == "do:bar.clearLearned" {
            guard input["confirm"] as? Bool == true else { return AgentResponseJSON.failure("This forgets which results you pick for what you type. Add confirm to do it.") }
            MenuBarIcon.defaults().removeObject(forKey: "bar.learned")
            return AgentResponseJSON.success(["done": id, "says": "Learned ranking cleared"])
        }
        let acks = Acks()
        let hub = SyncHub(onLine: { _, m in
            if m.type == "ack", let i = m.id { acks.record(i, ok: m.ok == true, error: m.error, tab: m.tabId, result: m.result) }
        }, onChange: { _ in })
        hub.start()
        let sessions = waitForSessions(hub)
        guard !sessions.isEmpty else {
            return AgentResponseJSON.failure("No browser with the betterlink Tabs extension is connected. Open Chrome (or another attached browser) with the extension on.")
        }
        var place: CommandBarActions.Place
        if let n = input["tab"] as? NSNumber, let tabId = Int(exactly: n) {
            do {
                let (s, w) = try find(tabId, in: sessions, browser: input["browser"] as? String)
                place = .init(session: s, windowId: w, tab: s.store.entry(w)?.tabs.first { $0.id == tabId })
            } catch let e as TabError { return AgentResponseJSON.failure(e.message) } catch { return AgentResponseJSON.failure("\(error)") }
        } else {
            guard let front = barFront(sessions, browser: input["browser"] as? String) else {
                return AgentResponseJSON.failure("No connected browser is \(input["browser"] as? String ?? "open").")
            }
            place = front
        }
        // What this browser's extension can't do is refused here, saying how
        // to get it, instead of the browser's own "unknown op".
        let version = place.session.extensionVersion ?? "old"
        let update = "This browser's Tabs extension (\(version)) can't do that; \(updateAdvice(place.session))"
        if let need = CommandBarActions.requiredAct(id) {
            if !place.session.can(act: need) { return AgentResponseJSON.failure(update) }
        } else if !CommandBarActions.opensPage(id), !id.hasPrefix("do:"), !id.hasPrefix("group.to/"), id != "group.new",
                  !barOffers(barContext(place)).contains(id) {
            guard barOffers(barFullContext).contains(id) else { return AgentResponseJSON.failure("No Command Bar action \(id) (bar search lists them).") }
            if place.tab == nil { return AgentResponseJSON.failure("No tab in front; give tab (tabs list).") }
            // Offered with every action the extension can run: only its version stands in the way.
            var newer = barContext(place)
            newer.acts = barFullContext.acts; newer.ops = barFullContext.ops
            return AgentResponseJSON.failure(barOffers(newer).contains(id) ? update : "\(id) can't run on this tab.")
        }
        if id.hasPrefix("do:"), input["confirm"] as? Bool != true {
            return AgentResponseJSON.failure("\(id) deletes something or changes a setting. Add confirm to do it.")
        }
        let driver = CommandBarActions.Driver(send: { cmd in
            hub.send(cmd, to: place.session.socketPath)
            guard let a = acks.wait(cmd.id, seconds: 8) else { return .noAnswer }
            return .init(ok: a.ok, error: a.error, result: acks.result(cmd.id))
        }, copy: { text in
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
        })
        let opens = CommandBarActions.opensPage(id)
        let p = place
        let box = BarRunBox()
        let done = DispatchSemaphore(value: 0)
        Task.detached {
            if opens {
                do { box.page = try await CommandBarActions.page(id, at: p, driver) } catch { box.failure = "\(error)" }
            } else {
                box.outcome = await CommandBarActions.run(id, at: p, driver)
            }
            done.signal()
        }
        done.wait()
        if let page = box.page {
            return AgentResponseJSON.success(["page": page.title, "choices": page.entries.map { e -> [String: Any] in
                var out: [String: Any] = ["id": e.id, "title": e.title]
                if !e.detail.isEmpty { out["detail"] = e.detail }
                if e.danger || e.id.hasPrefix("do:") { out["confirm"] = true }
                return out
            }])
        }
        if let why = box.failure { return AgentResponseJSON.failure(why) }
        switch box.outcome ?? .notHere {
        case .close: return AgentResponseJSON.success(["done": id])
        case .keep(let says): return AgentResponseJSON.success(["done": id, "says": says])
        case .pop(let says), .reset(let says): return AgentResponseJSON.success(["done": id, "says": says.map { $0 as Any } ?? NSNull()])
        case .failed(let why): return AgentResponseJSON.failure(why)
        case .notHere: return AgentResponseJSON.failure("No Command Bar action \(id) (bar search lists them).")
        }
    }

    /// The actions a context offers, both ways round for the ones that
    /// toggle (Pin/Unpin, Mute/Unmute): `bar run tab.pin` on a pinned tab just does nothing.
    static func barOffers(_ c: CommandBar.Context) -> Set<String> {
        var flipped = c
        flipped.pinned.toggle(); flipped.muted.toggle()
        return Set((CommandBar.actions(c) + CommandBar.actions(flipped)).map(\.id))
    }

    /// Every action the bar has, for telling an unknown id from one this browser can't run.
    static var barFullContext: CommandBar.Context {
        var c = CommandBar.Context()
        c.hasTab = true; c.hasWindow = true; c.grouped = true; c.muted = true; c.pinned = true
        c.ops = Set(Command.Op.allCases.map(\.rawValue))
        c.acts = Set(["pin", "hardReload", "back", "forward", "zoom", "discardBackground", "bookmark", "readLater", "restoreClosed",
                      "newWindow", "windowState", "closeWindow", "downloads", "deleteData", "extensions", "privacy", "site"])
        c.newTabPage = "chrome://newtab/"
        return c
    }

    final class BarRunBox: @unchecked Sendable {
        var page: CommandBarActions.Page?
        var outcome: CommandBarActions.Outcome?
        var failure: String?
    }

    /// `text` as one shell word.
    static func shellQuoted(_ text: String) -> String {
        text.allSatisfy { $0.isLetter || $0.isNumber || "-_./:".contains($0) } ? text : "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    // MARK: Undo and Redo (`SidebarHistory`)

    /// `sidebar history`: what Undo and Redo would do, the next one first.
    static func sidebarHistory() -> Data {
        let h = SidebarStore(folder: SettingsFolder.resolve()).history()
        func describe(_ s: SidebarHistory.Step) -> [String: Any] {
            ["label": s.label, "at": ISO8601DateFormatter().string(from: s.at), "kind": s.tabs == nil ? "saved" : "tabs"]
        }
        return AgentResponseJSON.success(["undo": h.undo.reversed().map(describe), "redo": h.redo.reversed().map(describe)])
    }

    /// `sidebar undo` and `sidebar redo`: what ⌘Z and ⇧⌘Z do in the sidebar.
    /// Saved rows change in sidebar.json (the app shows it at once); closed
    /// tabs open again, or close again, through their browser's Tabs extension.
    /// `skip` passes over closed tabs that can't be opened again.
    static func sidebarTurn(forward: Bool, skip: Bool = false) -> Data {
        let store = SidebarStore(folder: SettingsFolder.resolve())
        if skip {
            let h = store.history()
            guard let step = forward ? h.redo.last : h.undo.last, step.tabs != nil else {
                return AgentResponseJSON.failure("Only closed tabs can be passed over, and the next step isn't that. Run it without --skip.")
            }
            do { try store.turned(step.id, forward: forward) } catch { return AgentResponseJSON.failure(error.localizedDescription) }
            return AgentResponseJSON.success(["skipped": step.label])
        }
        let access = ProLicense.current()
        do {
            switch try store.turn(forward: forward, allowed: { before, after in
                if let refusal = ProLicense.editProblem(before: before, after: after, access: access) { throw TabError(message: refusal) }
            }) {
            case .none:
                return AgentResponseJSON.success([forward ? "redone" : "undone": NSNull(), "message": forward ? "Nothing to redo." : "Nothing to undo."])
            case .library(let step, _, _):
                return AgentResponseJSON.success([forward ? "redone" : "undone": step.label])
            case .tabs(let step):
                let note = try turnTabs(step, forward: forward, store: store)
                var out: [String: Any] = [forward ? "redone" : "undone": step.label]
                if let note { out["note"] = note }
                return AgentResponseJSON.success(out)
            }
        } catch let e as TabError {
            return AgentResponseJSON.failure(e.message)
        } catch {
            return AgentResponseJSON.failure(error.localizedDescription)
        }
    }

    /// Opens again (or closes again) the tabs of a step, as the app's
    /// `TabsModel.turn` does, over the extension's socket. The step counts as
    /// undone once a tab is open again: until then `sidebar undo` can be run
    /// again. Returns what to add when some didn't open.
    private static func turnTabs(_ step: SidebarHistory.Step, forward: Bool, store: SidebarStore) throws -> String? {
        guard let closed = step.tabs else { return nil }
        let acks = Acks()
        let hub = SyncHub(onLine: { _, m in if m.type == "ack", let id = m.id { acks.record(id, ok: m.ok == true, error: m.error, tab: m.tabId) } },
                          onChange: { _ in })
        hub.start()
        // The browser profile: its extension's id, which stays the same across restarts (SidebarHoldsModel.key).
        guard let s = waitForSessions(hub).first(where: { ($0.instance.flatMap { $0.isEmpty ? nil : $0 } ?? $0.id) == closed.browser }) else {
            throw TabError(message: "The browser those tabs were in isn't open with the Tabs extension. Open it, then run this again, or add --skip to pass over them.")
        }
        if forward {
            let ids = Set(closed.reopened ?? [])
            let open = s.store.orderedWindows.flatMap(\.tabs).map(\.id).filter { ids.contains($0) }
            // Nothing left to close: done all the same, or it would block the redo after it.
            try store.turned(step.id, forward: true)
            guard !open.isEmpty else { throw TabError(message: "The tabs Undo opened are closed already.") }
            if s.can(.closeMany) { hub.send(.close(open), to: s.socketPath) } else { for id in open { hub.send(.close(id), to: s.socketPath) } }
            Thread.sleep(forTimeInterval: 0.3)
            return nil
        }
        let window = closed.windowId.flatMap { s.store.entry($0) == nil ? nil : $0 }
        var made: [Int] = [], silent = false
        for t in closed.tabs.sorted(by: { $0.index < $1.index }) {
            let cmd = Command.openInBackground(t.url, windowId: window)
            hub.send(cmd, to: s.socketPath)
            guard let answer = acks.wait(cmd.id, seconds: 3) else { silent = true; continue }
            guard answer.ok, let tab = acks.tab(cmd.id) else { continue }
            made.append(tab)
            if window != nil, s.can(.move) { hub.send(.move(tab, to: t.index), to: s.socketPath) }
        }
        guard !made.isEmpty else {
            if silent { throw TabError(message: "The browser didn't answer. The tabs are still the next to undo: run betterlink sidebar undo again, or add --skip to pass over them.") }
            // Refused, as it would be every time: not in the way of the steps before it.
            try store.turned(step.id, forward: false)
            throw TabError(message: "The browser refuses to open those pages again, so this step is passed over. The next betterlink sidebar undo undoes the one before it.")
        }
        try store.turned(step.id, forward: false)
        try store.reopened(made, in: step.id)
        Thread.sleep(forTimeInterval: 0.3)
        return made.count < closed.tabs.count ? "\(closed.tabs.count - made.count) of the \(closed.tabs.count) tabs didn't open again." : nil
    }

    /// The browsers' answers to this run's commands, by command id.
    final class Acks: @unchecked Sendable {
        private let lock = NSLock()
        private var answers: [String: (ok: Bool, error: String?)] = [:]
        private var tabs: [String: Int] = [:]
        private var results: [String: JSONValue] = [:]
        func record(_ id: String, ok: Bool, error: String?, tab: Int? = nil, result: JSONValue? = nil) {
            lock.withLock { answers[id] = (ok, error); if let tab { tabs[id] = tab }; if let result { results[id] = result } }
        }
        /// What a command found (an `act`'s result), once its answer came.
        func result(_ id: String) -> JSONValue? { lock.withLock { results[id] } }
        /// The tab a command made, once its answer came.
        func tab(_ id: String) -> Int? { lock.withLock { tabs[id] } }
        /// Waits for `id`'s answer, at most `seconds`.
        func wait(_ id: String, seconds: Double) -> (ok: Bool, error: String?)? {
            let deadline = Date().addingTimeInterval(seconds)
            while Date() < deadline {
                if let a = lock.withLock({ answers[id] }) { return a }
                Thread.sleep(forTimeInterval: 0.05)
            }
            return nil
        }
    }

    /// What `tabs list` and `tabs send` call each connected browser profile,
    /// by session id: the sidebar's names, numbered the same way when two read
    /// the same (see `TabTransfer.labels`).
    static func profileLabels(_ sessions: [BrowserSession]) -> [String: String] {
        TabTransfer.labels(sessions.map { s in
            guard let name = TabsModel.profileName(of: s), !name.isEmpty else { return (id: s.id, base: s.browser) }
            return (id: s.id, base: "\(name) (\(s.browser))")
        })
    }

    /// Where browsers load the Tabs extension from on this Mac, after making
    /// sure this app's copy is there (the Sidebar page's Show in Finder).
    /// With `open` (a browser), also opens the extension's page in the Chrome
    /// Web Store there, or in Firefox and Zen the add-on to install: the
    /// setup guide's Open Chrome Web Store (Install Add-on).
    static func tabsExtension(_ input: [String: Any] = [:]) -> Data {
        var openIn: Browser?
        if let v = input["open"] {
            guard let wanted = v as? String, !wanted.isEmpty else { return AgentResponseJSON.failure("open must be a browser's name or bundle id (tabs helpers).") }
            guard let b = Browser.known.first(where: { $0.bundleId.lowercased() == wanted.lowercased() || $0.name.lowercased() == wanted.lowercased() }) else {
                return AgentResponseJSON.failure("No browser \"\(wanted)\" betterlink knows (browsers list).")
            }
            guard b.hostsSidebar else { return AgentResponseJSON.failure("The sidebar can't attach to \(b.name): it works with Chromium browsers, Firefox, Zen and Safari.") }
            guard b.hostFolder != nil else {
                return AgentResponseJSON.failure("\(b.name)'s Tabs extension comes with betterlink, so there is nothing to load: tabs setup --browser \"\(b.name)\" opens Safari Settings, where you turn it on.")
            }
            openIn = b
        }
        let folder = ExtensionCopy.folder
        var folderProblem: String?
        if let bundled = ExtensionCopy.bundled() {
            do { try ExtensionCopy.refresh(from: bundled, to: folder) }
            catch { folderProblem = "Couldn't put the Tabs extension in its folder: \(error.localizedDescription)" }
        }
        let version = ExtensionCopy.version(of: folder)
        if folderProblem == nil, version == nil {
            folderProblem = "This build of betterlink has no Tabs extension in it. Load browser-extension from the source folder."
        }
        // Opening the store's page or the add-on needs no folder.
        if let folderProblem, openIn == nil { return AgentResponseJSON.failure(folderProblem) }
        var out: [String: Any] = [
            "id": HostRegistration.extensionId,
            "store": HostRegistration.storePage.absoluteString,
            "install": "Once per browser profile: open the store page and click Add. The browser then updates it. To switch a profile that loaded it from the folder (tabs helpers: fromStore false), click Remove on that page, then Add; names given to open tabs and Allow in Incognito are lost.",
            "load": "For development, or a browser that can't use the store: open chrome://extensions, turn on Developer mode, click Load unpacked and choose this folder. Leave Developer mode on. That copy updates with betterlink.",
        ]
        if let folderProblem { out["folderProblem"] = folderProblem } else { out["path"] = folder.path; out["version"] = version }
        // Firefox and Zen install an add-on file instead (tabs extension --open Firefox).
        if let xpi = TabsModel.addOnFile {
            out["firefox"] = ["path": xpi.path, "id": HostRegistration.geckoId, "signed": TabsModel.isSigned(addOn: xpi)] as [String: Any]
        }
        if let b = openIn {
            // The agent runs on the main thread; the open waits on its run loop.
            let problem: String?? = MainActor.assumeIsolated {
                var answer: String??
                TabsModel.openInstallPage(in: b) { answer = .some($0) }
                let deadline = Date().addingTimeInterval(10)
                while answer == nil && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
                return answer
            }
            guard let problem else { return AgentResponseJSON.failure("\(b.name) didn't come forward in time.") }
            if let problem { return AgentResponseJSON.failure(problem) }
            if let show = TabsModel.fileToShow(for: b) { NSWorkspace.shared.activateFileViewerSelecting([show]) }
            out["opened"] = b.name
        }
        return AgentResponseJSON.success(out)
    }

    // MARK: The tab helper (the Sidebar page's Set Up)

    private static func helperState(_ b: Browser) -> String {
        // Safari's extension rides in the app: nothing to set up but turning it on.
        if b.tabRoute == .safariExtension { return safariState() }
        guard let folder = b.hostFolder else { return "notSetUp" }
        switch HostRegistration.state(dataFolder: folder, hostPath: TabsModel.hostPath) {
        case .installed: return "setUp"
        case .notInstalled: return "notSetUp"
        case .stale: return "pointsElsewhere"
        }
    }

    /// Each installed browser the sidebar can attach to, whether its tab
    /// helper is set up for this betterlink, and which of its profiles have
    /// the Tabs extension connected (the Sidebar page's line under each row).
    static func tabHelpers() -> [[String: Any]] {
        let browsers = Browser.known.filter { $0.hostsSidebar && NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0.bundleId) != nil }
        let running = browsers.contains { !NSRunningApplication.runningApplications(withBundleIdentifier: $0.bundleId).isEmpty }
        // Only a browser that is open can have a connection to ask about.
        var sessions: [BrowserSession] = []
        if running {
            let hub = SyncHub(onChange: { _ in })
            hub.start()
            sessions = waitForSessions(hub)
            sessions = askSilent(hub, sessions)
        }
        let folderVersion = ExtensionCopy.version(of: ExtensionCopy.folder)
        return browsers.map { b in
            let mine = sessions.filter { NSRunningApplication(processIdentifier: pid_t($0.browserPid))?.bundleIdentifier == b.bundleId }
            let c = ExtensionConnections(
                running: !NSRunningApplication.runningApplications(withBundleIdentifier: b.bundleId).isEmpty,
                sessions: mine.map { (name: profileName($0, b), version: $0.extensionVersion) },
                folderVersion: folderVersion, waiting: mine.map(Self.waiting), fromStore: mine.map { fromStore($0, b) },
                storeServes: b.family == .chromium)
            let helper = helperState(b)
            var row: [String: Any] = [
                "browser": b.name, "bundleId": b.bundleId, "helper": helper,
                "extension": c.state.rawValue,
                "profiles": c.profiles.map { p -> [String: Any] in
                    var row: [String: Any] = ["profile": p.name ?? NSNull(), "version": p.version ?? NSNull(), "outdated": p.needsReload,
                                              "tabs": p.waiting == nil]
                    if let store = p.fromStore { row["fromStore"] = store }
                    // Said hello and sent no tabs: what it waits on the browser for.
                    if case .browser(let call)? = p.waiting { row["waitingOn"] = ["step": call.step, "since": ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: call.since / 1000))] }
                    if case .noAnswer? = p.waiting { row["answers"] = false }
                    return row
                },
            ]
            if b.tabRoute == .safariExtension {
                // Other copies of the extension registered: Safari may take the
                // identifier to one of them (SafariCopies), and this copy's
                // betterlink takes it back when it opens.
                let others = SafariBridge.ownExtensionPath.map { own in
                    SafariCopies.others(SafariCopies.paths(inPluginkitOutput: SafariBridge.pluginkit(SafariCopies.listArguments) ?? ""), own: own)
                } ?? []
                if !others.isEmpty { row["otherCopies"] = others }
                row["status"] = safariStatus(helper, connected: c.profiles.count, otherCopies: others.count)
            } else if let line = c.line(browser: b.name, helperSetUp: helper == "setUp", addOn: b.family == .firefox) { row["status"] = line }
            return row
        }
    }

    /// Whether Safari has the extension that ships in this app turned on:
    /// "on", "off", "notFound" (Safari doesn't list it), or "unsigned" (an
    /// ad-hoc build, which Safari's extension can't reach).
    static func safariState() -> String {
        guard SafariBridge.appGroup != nil else { return "unsigned" }
        let done = DispatchSemaphore(value: 0)
        let result = OSAllocatedUnfairLock(initialState: "notFound")
        SFSafariExtensionManager.getStateOfSafariExtension(withIdentifier: SafariBridge.extensionId) { state, error in
            if error == nil, let state { result.withLock { $0 = state.isEnabled ? "on" : "off" } }
            done.signal()
        }
        _ = done.wait(timeout: .now() + 2)
        return result.withLock { $0 }
    }

    /// The name of the browser profile a connection runs in, as the app finds
    /// it (TabsModel.lookUpProfiles), or nil.
    private static func profileName(_ s: BrowserSession, _ b: Browser) -> String? {
        guard let instance = s.instance, let root = profilesRoot(b) else { return nil }
        return TabsModel.readProfile(instance: instance, browserPid: s.browserPid, b, root)?.1
    }

    /// Whether a session's copy came from the Chrome Web Store (`Profile.fromStore`).
    private static func fromStore(_ s: BrowserSession, _ b: Browser) -> Bool? {
        guard let instance = s.instance, let root = profilesRoot(b),
              let ref = TabsModel.readProfile(instance: instance, browserPid: s.browserPid, b, root)?.0 else { return nil }
        return TabsModel.isStoreCopy(s, in: ref, b, root)
    }

    /// How a copy too old for a command gets newer, which only the browser can
    /// do for the Chrome Web Store's.
    private static func updateAdvice(_ s: BrowserSession) -> String {
        if let b = Browser.known.first(where: { $0.name == s.browser }), b.family == .chromium, fromStore(s, b) == true {
            return "it came from the Chrome Web Store, and the browser updates it once the store has the newer version."
        }
        return "betterlink updates it, or reload it on its extensions page (tabs extension)."
    }

    private static func profilesRoot(_ b: Browser) -> URL? {
        b.hostFolder.map {
            FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Application Support").appendingPathComponent($0)
        }
    }

    /// Writes (or removes) the one file that lets a browser start betterlink's
    /// tab helper, exactly as the Sidebar page's Set Up and Uninstall do.
    static func setTabHelper(_ input: [String: Any]) -> Data {
        guard let wanted = input["browser"] as? String, !wanted.isEmpty else {
            return AgentResponseJSON.failure("Give browser: a name or bundle id (tabs helpers).")
        }
        guard let browser = Browser.known.first(where: { $0.bundleId.lowercased() == wanted.lowercased() || $0.name.lowercased() == wanted.lowercased() }) else {
            return AgentResponseJSON.failure("No browser \"\(wanted)\" betterlink knows (browsers list).")
        }
        guard browser.hostsSidebar else {
            return AgentResponseJSON.failure("The sidebar can't attach to \(browser.name): it works with Chromium browsers, Firefox, Zen and Safari.")
        }
        guard let folder = browser.hostFolder else { return setUpSafari(input) }
        // The file goes into the browser's own folder, which a temporary
        // settings folder doesn't move: a test or a dev build would repoint
        // the installed betterlink's helper at itself.
        if !(ProcessInfo.processInfo.environment["BETTERLINK_HOME"] ?? "").isEmpty {
            return AgentResponseJSON.failure("BETTERLINK_HOME is set, and this writes into the folder \(browser.name) reads (~/Library/Application Support/\(HostRegistration.readFolder(dataFolder: folder))), which BETTERLINK_HOME doesn't move. Run it without BETTERLINK_HOME to set up the installed betterlink.")
        }
        var remove = false
        if let v = input["remove"] {
            guard let n = v as? NSNumber, CFGetTypeID(n) == CFBooleanGetTypeID() else { return AgentResponseJSON.failure("remove must be true or false.") }
            remove = n.boolValue
        }
        var kept: String?
        do {
            if remove {
                if case .keptFor(let others) = try HostRegistration.uninstall(dataFolder: folder, sharers: TabsModel.sharers) {
                    kept = TabsModel.keptNote(browser, others)
                }
            } else { try HostRegistration.install(dataFolder: folder, hostPath: TabsModel.hostPath) }
        } catch {
            return AgentResponseJSON.failure(remove ? "Couldn't remove \(browser.name)'s tab helper file: \(error.localizedDescription)"
                                                    : HostRegistration.failureText(browser: browser.name, error))
        }
        return AgentResponseJSON.success([
            "browser": browser.name, "bundleId": browser.bundleId, "helper": helperState(browser),
            "next": remove ? (kept ?? "Removed. The Tabs extension in \(browser.name) can no longer reach betterlink.")
                           : "Add the Tabs extension in \(browser.name), once per browser profile (tabs extension says how), then restart the extension or the browser.",
        ])
    }

    /// What `tabs helpers` says under Safari.
    private static func safariStatus(_ state: String, connected: Int, otherCopies: Int = 0) -> String {
        if otherCopies > 0, state != "unsigned" {
            let copies = otherCopies == 1 ? "another copy" : "\(otherCopies) other copies"
            return "Safari also has \(copies) of betterlink's extension registered (otherCopies), and may reach one of those instead of this one. Open this betterlink: it takes the extension back."
        }
        switch state {
        case "unsigned": return "This betterlink is signed ad hoc, so Safari's extension can't reach it. Safari needs a signed betterlink."
        case "notFound": return "Safari doesn't list betterlink Tabs yet. Open betterlink from Applications once, then run tabs setup --browser Safari."
        case "off": return "Turn on betterlink Tabs in Safari Settings, Extensions (tabs setup --browser Safari opens it), and set it to Always Allow on Every Website."
        default:
            return connected == 0 ? "On in Safari. It connects while betterlink and Safari are open, once it is allowed on every website."
                                  : "Connected in \(connected) Safari profile\(connected == 1 ? "" : "s")."
        }
    }

    /// `tabs setup --browser Safari`: there is no file to write, and only a
    /// person can turn an extension on in Safari, so this opens Safari
    /// Settings at the extension and says what to do there.
    private static func setUpSafari(_ input: [String: Any]) -> Data {
        var remove = false
        if let v = input["remove"] {
            guard let n = v as? NSNumber, CFGetTypeID(n) == CFBooleanGetTypeID() else { return AgentResponseJSON.failure("remove must be true or false.") }
            remove = n.boolValue
        }
        let state = safariState()
        if state == "unsigned" {
            return AgentResponseJSON.failure("This betterlink is signed ad hoc, so Safari's extension can't reach it. Safari needs a signed betterlink.")
        }
        let done = DispatchSemaphore(value: 0)
        let failure = OSAllocatedUnfairLock<String?>(initialState: nil)
        SFSafariApplication.showPreferencesForExtension(withIdentifier: SafariBridge.extensionId) { error in
            if let error { failure.withLock { $0 = error.localizedDescription } }
            done.signal()
        }
        _ = done.wait(timeout: .now() + 10)
        if let why = failure.withLock({ $0 }) {
            return AgentResponseJSON.failure("Couldn't open Safari Settings at betterlink Tabs: \(why). Open betterlink from Applications once, then try again.")
        }
        return AgentResponseJSON.success([
            "browser": "Safari", "bundleId": Browser.safariBundleId, "helper": state,
            "next": remove
                ? "Safari Settings is open at Extensions. Turn off betterlink Tabs there: only you can, betterlink can't do it for you."
                : "Safari Settings is open at Extensions. Turn on betterlink Tabs, then set it to Always Allow on Every Website. Only you can turn it on: betterlink can't do it for you.",
        ])
    }

    /// Copies that said hello and sent no tabs are asked what they wait on
    /// (`Command.ping`, extension 0.7): their answer comes at once, ahead of
    /// the snapshot the browser hasn't answered. A second at most.
    static func askSilent(_ hub: SyncHub, _ sessions: [BrowserSession]) -> [BrowserSession] {
        let silent = sessions.filter { !$0.store.hasSnapshot && $0.can(.ping) }
        guard !silent.isEmpty else { return sessions }
        for s in silent { hub.send(.ping(), to: s.socketPath) }
        let ids = Set(silent.map(\.id))
        let deadline = Date().addingTimeInterval(1)
        while Date() < deadline {
            if hub.current.filter({ ids.contains($0.id) }).allSatisfy({ $0.lastCommandRoundTripMs != nil || $0.store.hasSnapshot }) { break }
            Thread.sleep(forTimeInterval: 0.05)
        }
        return hub.current
    }

    /// What a copy that sent no tabs is waiting for, or nil when it sent them.
    static func waiting(_ s: BrowserSession) -> ExtensionConnections.Waiting? {
        guard !s.store.hasSnapshot else { return nil }
        if let call = s.stall { return .browser(call) }
        // Asked (a ping) and no answer: the copy isn't running.
        if s.can(.ping), s.lastCommandRoundTripMs == nil { return .noAnswer }
        return .tabs
    }

    /// Waits until every connected host has said hello and sent its windows,
    /// at most 2 s.
    static func waitForSessions(_ hub: SyncHub) -> [BrowserSession] {
        let deadline = Date().addingTimeInterval(2)
        var last: [BrowserSession] = []
        while Date() < deadline {
            last = hub.current
            if !last.isEmpty, last.allSatisfy({ $0.extensionVersion != nil && !$0.store.orderedWindows.isEmpty }) {
                // One more beat for the rest of the snapshot.
                Thread.sleep(forTimeInterval: 0.15)
                return hub.current
            }
            Thread.sleep(forTimeInterval: 0.05)
        }
        return last
    }

    static func describe(_ s: BrowserSession, label: String) -> [String: Any] {
        let names = TabNamesModel.read(MenuBarIcon.defaults()), place = TabNamesModel.place(s)
        return [
            "browser": s.browser,
            "label": label,
            "profile": TabsModel.profileName(of: s) ?? NSNull(),
            "extension": s.extensionVersion ?? NSNull(),
            "windows": s.store.orderedWindows.map { w in
                [
                    "id": w.window.id, "focused": w.window.focused, "incognito": w.window.incognito ?? false,
                    "tabs": w.tabs.enumerated().map { i, t in
                        ["id": t.id, "position": i + 1, "title": t.title,
                         // What the sidebar calls it: the name you gave it (tabs rename), else nothing.
                         "name": names.name(t.id, profile: place.profile, pid: place.pid) ?? NSNull(), "url": t.url, "active": t.active, "audible": t.audible, "muted": t.muted,
                         "group": t.groupId == TabGroup.none ? NSNull() : t.groupId as Any] as [String: Any]
                    },
                    // Chrome's tab groups (extension 0.4 and later), in tab-strip order.
                    "groups": TabGroupRuns.rows(w.tabs, groups: w.groups).compactMap { row -> [String: Any]? in
                        guard case .group(let g, let tabs) = row else { return nil }
                        return ["id": g.id, "title": g.title, "color": g.color, "collapsed": g.collapsed, "tabs": tabs.map(\.id)]
                    },
                ] as [String: Any]
            },
        ]
    }

    private static func int(_ input: [String: Any], _ key: String) throws -> Int? {
        guard let v = input[key], !(v is NSNull) else { return nil }
        guard let n = v as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(), !CFNumberIsFloatType(n), let i = Int(exactly: n) else {
            throw TabError(message: "\(key) must be a whole number.")
        }
        return i
    }

    private static func webURL(_ input: [String: Any]) throws -> String {
        guard let s = (input["url"] as? String)?.trimmingCharacters(in: .whitespaces), let u = URL(string: s),
              ["http", "https"].contains(u.scheme?.lowercased() ?? ""), u.host != nil else {
            throw TabError(message: "Give url: a full http or https address.")
        }
        return s
    }

    /// tabs open: what the Command Bar opens (`CommandBar.openable`).
    private static func openableURL(_ input: [String: Any]) throws -> String {
        guard let s = (input["url"] as? String).flatMap(CommandBar.openable) else {
            throw TabError(message: "Give url: a full http or https address, a file:// address, or a browser page such as chrome://settings.")
        }
        return s
    }

    /// The session and window holding tab `id`. Two browsers can each have a
    /// tab with the same id: then `browser` (a name or bundle id) says which.
    private static func find(_ id: Int, in sessions: [BrowserSession], browser: String? = nil) throws -> (BrowserSession, Int) {
        var hits: [(BrowserSession, Int)] = []
        for s in sessions {
            guard isBrowser(s, browser) else { continue }
            for w in s.store.orderedWindows where w.tabs.contains(where: { $0.id == id }) { hits.append((s, w.window.id)) }
        }
        if hits.count == 1 { return hits[0] }
        if hits.isEmpty { throw TabError(message: "No open tab \(id)\(browser.map { " in \($0)" } ?? "") (tabs list).") }
        throw TabError(message: "Tab \(id) is open in more than one browser (\(hits.map(\.0.browser).joined(separator: ", "))); give browser.")
    }

    private static func need(_ s: BrowserSession, _ op: Command.Op) throws {
        guard s.can(op) else {
            throw TabError(message: "This browser's Tabs extension (\(s.extensionVersion ?? "old")) can't \(op.rawValue); \(updateAdvice(s))")
        }
    }

    /// The tabs Close Other Tabs / Below leave open in `tabs`: saved links'
    /// tabs and held tabs (Agent.sparedTabs).
    private static func spared(_ tabs: [BrowserTab]) throws -> Set<Int> {
        // Unreadable, it can't say which tabs are saved links': close nothing.
        let lib: SidebarLibrary
        do { lib = try SidebarStore(folder: SettingsFolder.resolve()).load() } catch {
            throw TabError(message: "Can't read sidebar.json (\(error)), so this can't tell which tabs saved links hold; nothing was closed.")
        }
        let remembered = MenuBarIcon.defaults().dictionary(forKey: "sidebar.heldTabs") as? [String: [String: [String]]] ?? [:]
        return Agent.sparedTabs(tabs.map { (id: $0.id, url: $0.url) }, library: lib, remembered: remembered)
    }

    private static func tabCommand(_ command: String, _ input: [String: Any], _ hub: SyncHub, _ sessions: [BrowserSession],
                                   _ acks: Acks) throws -> [String: Any] {
        if let b = input["browser"], !(b is NSNull), !(b is String) { throw TabError(message: "browser must be text: a name or bundle id.") }
        func tab() throws -> (Int, BrowserSession, Int) {
            guard let id = try int(input, "tab") else { throw TabError(message: "Give tab: a tab id (tabs list).") }
            let (s, w) = try find(id, in: sessions, browser: input["browser"] as? String)
            return (id, s, w)
        }
        // Several tabs at once (`tabs`: a list of ids) and/or one (`tab`):
        // what the sidebar does for several picked rows.
        func tabIDs() throws -> [Int] {
            var ids: [Int] = []
            if let list = input["tabs"], !(list is NSNull) {
                guard let items = list as? [Any] else { throw TabError(message: "tabs must be a list of tab ids.") }
                for item in items {
                    guard let n = item as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(), !CFNumberIsFloatType(n), let i = Int(exactly: n) else {
                        throw TabError(message: "tabs must be whole-number tab ids (tabs list).")
                    }
                    ids.append(i)
                }
            }
            if let one = try int(input, "tab") { ids.append(one) }
            guard !ids.isEmpty else { throw TabError(message: "Give tab (one id) or tabs (a list of ids).") }
            // A tab named twice is one tab.
            var seen = Set<Int>()
            return ids.filter { seen.insert($0).inserted }
        }
        func several() throws -> [(Int, BrowserSession)] {
            try tabIDs().map { id in (id, try find(id, in: sessions, browser: input["browser"] as? String).0) }
        }
        // A tab group, by id (tabs list), with the tabs in it in tab-strip order.
        func group(_ id: Int) throws -> (BrowserSession, [BrowserTab]) {
            let browser = input["browser"] as? String
            let hits = sessions.filter { $0.store.groups[id] != nil && isBrowser($0, browser) }
            if hits.count > 1 { throw TabError(message: "Group \(id) is open in more than one browser; give browser.") }
            guard let s = hits.first else { throw TabError(message: "No tab group \(id) (tabs list).") }
            return (s, s.store.orderedWindows.flatMap(\.tabs).filter { $0.groupId == id })
        }
        func groupColor() throws -> String? {
            guard let c = input["color"] as? String else { return nil }
            guard TabGroup.colors.contains(c) else { throw TabError(message: "color must be one of \(TabGroup.colors.joined(separator: ", ")).") }
            return c
        }
        // Sends these and waits for the browsers: what is reported as done is
        // what they said they did.
        func ask(_ steps: [CommandAnswers.Step]) throws {
            if let problem = CommandAnswers.run(steps, send: { hub.send($0, to: $1) }, wait: { acks.wait($0, seconds: $1) }) {
                throw TabError(message: problem)
            }
        }
        func closing(_ ids: [Int], in s: BrowserSession) -> [CommandAnswers.Step] {
            guard !ids.isEmpty else { return [] }
            if s.can(.closeMany) {
                return [.init(.close(ids), s, ids.count == 1 ? "close tab \(ids[0])" : "close tabs \(ids.map(String.init).joined(separator: ", "))")]
            }
            return ids.map { .init(.close($0), s, "close tab \($0)") }
        }
        func bySession(_ tabs: [(Int, BrowserSession)]) -> [(BrowserSession, [Int])] {
            var order: [BrowserSession] = [], ids: [String: [Int]] = [:]
            for (id, s) in tabs {
                if ids[s.id] == nil { order.append(s) }
                ids[s.id, default: []].append(id)
            }
            return order.map { ($0, ids[$0.id] ?? []) }
        }
        switch command {
        case "tabs.list":
            let labels = profileLabels(sessions)
            return ["browsers": sessions.map { describe($0, label: labels[$0.id] ?? $0.browser) }]
        case "tabs.open":
            let url = try openableURL(input)
            let windowId = try int(input, "window")
            let browser = input["browser"] as? String
            let s = try windowId.map { w in
                let hits = sessions.filter { $0.store.windows[w] != nil && isBrowser($0, browser) }
                if hits.count > 1 { throw TabError(message: "Window \(w) is open in more than one browser; give browser.") }
                guard let s = hits.first else { throw TabError(message: "No open window \(w) (tabs list).") }
                return s
            } ?? session(sessions, browser: browser)
            let background = input["background"] as? Bool ?? false
            try ask([.init(background ? .openInBackground(url, windowId: windowId) : .open(url, windowId: windowId), s, "open \(url)")])
            return ["opened": url, "browser": s.browser]
        case "tabs.close":
            let ids = try tabIDs()
            try ask(bySession(several()).flatMap { closing($0.1, in: $0.0) })
            return ["closed": ids]
        case "tabs.copy-link":
            // The tab given, or the one in front in the focused window: its
            // address without tracking parameters (`CleanLink`), on the
            // clipboard unless print is true.
            let url: String
            if input["tab"] != nil, !(input["tab"] is NSNull) {
                let (id, s, _) = try tab()
                guard let t = s.store.orderedWindows.flatMap(\.tabs).first(where: { $0.id == id }) else {
                    throw TabError(message: "No open tab \(id) (tabs list).")
                }
                url = t.url
            } else {
                guard let w = sessions.lazy.flatMap(\.store.orderedWindows).first(where: \.window.focused),
                      let t = w.tabs.first(where: \.active) else {
                    throw TabError(message: "No browser window is in front; give tab (tabs list).")
                }
                url = t.url
            }
            guard !url.isEmpty else { throw TabError(message: "That tab has no address yet.") }
            let clean = CleanLink.clean(url)
            let printOnly = input["print"] as? Bool ?? false
            if !printOnly {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(clean.url, forType: .string)
            }
            return ["url": clean.url, "removed": clean.removed, "copied": !printOnly]
        case "tabs.activate":
            let (id, s, _) = try tab()
            try ask([.init(.activate(id), s, "switch to tab \(id)")])
            return ["activated": id]
        case "tabs.move":
            let (id, s, from) = try tab()
            try need(s, .move)
            guard let pos = try int(input, "position"), pos >= 1 else { throw TabError(message: "Give position: where in the window, from 1.") }
            let windowId = try int(input, "window")
            if let windowId, s.store.windows[windowId] == nil {
                throw TabError(message: "No open window \(windowId) in \(s.browser) (tabs list). A tab moves only within its browser profile; tabs send opens it in another.")
            }
            try ask([.init(.move(id, to: pos - 1, windowId: windowId == from ? nil : windowId), s, "move tab \(id)")])
            return ["moved": id, "position": pos]
        case "tabs.mute":
            let tabs = try several()
            for (_, s) in tabs { try need(s, .mute) }
            guard let n = input["muted"] as? NSNumber, CFGetTypeID(n) == CFBooleanGetTypeID() else { throw TabError(message: "Give muted: true or false.") }
            try ask(tabs.map { .init(.mute($0.0, n.boolValue), $0.1, "\(n.boolValue ? "mute" : "unmute") tab \($0.0)") })
            if tabs.count == 1 { return ["tab": tabs[0].0, "muted": n.boolValue] }
            return ["tabs": tabs.map(\.0), "muted": n.boolValue]
        case "tabs.duplicate":
            let (id, s, _) = try tab()
            try need(s, .duplicate)
            try ask([.init(.duplicate(id), s, "duplicate tab \(id)")])
            return ["duplicated": id]
        case "tabs.reload":
            let tabs = try several()
            for (_, s) in tabs { try need(s, .reload) }
            try ask(tabs.map { .init(.reload($0.0), $0.1, "reload tab \($0.0)") })
            if tabs.count == 1 { return ["reloaded": tabs[0].0] }
            return ["reloaded": tabs.map(\.0)]
        case "tabs.save":
            // The sidebar's Add to Favorites, Save to Folder and New Folder
            // with Selection for the picked tabs: their pages are saved as
            // links (Agent.saveTabs). Nothing is sent to the browser.
            let picked = try several()
            let links = try picked.map { id, s -> SavedLink in
                guard let t = s.store.orderedWindows.flatMap(\.tabs).first(where: { $0.id == id }), !t.url.isEmpty else {
                    throw TabError(message: "Tab \(id) has no page to save.")
                }
                return SavedLink(title: t.title.isEmpty ? t.url : t.title, url: t.url, icon: t.favIconUrl.hasPrefix("data:") ? t.favIconUrl : nil)
            }
            let folder = SettingsFolder.resolve()
            var input = input
            // With no Sidebar Profile named, the one these tabs' sidebar
            // shows, as saving from the sidebar does.
            if (input["profile"] as? String ?? "").trimmingCharacters(in: .whitespaces).isEmpty,
               let lib = try? SidebarStore(folder: folder).load(), lib.profiles.count > 1 {
                var asked = Set<String>()
                // A browser profile that can't be told shows what it does on screen, here too.
                let refs = picked.map(\.1).filter { asked.insert($0.socketPath).inserted }.map { s -> ProfileRef? in
                    if let plain = TabsModel.plainProfile(of: s) { return plain.0 }
                    guard let instance = s.instance, let place = TabsModel.profileFolder(of: s) else { return nil }
                    return TabsModel.readProfile(instance: instance, browserPid: s.browserPid, place.browser, place.root)?.0
                }
                if let id = lib.shownProfile(for: refs) { input["profile"] = id.uuidString }
            }
            let installed = Browser.known.filter { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0.bundleId) != nil }
            let r = Agent.saveTabs(links, input, AgentEnvironment(folder: folder, installed: installed))
            guard r.ok, let out = r.data as? [String: Any] else { throw TabError(message: r.error ?? "Couldn't save the tabs.") }
            return out
        case "tabs.navigate":
            let (id, s, _) = try tab()
            try need(s, .navigate)
            let url = try webURL(input)
            try ask([.init(.navigate(id, to: url), s, "open \(url) in tab \(id)")])
            return ["tab": id, "url": url]
        case "tabs.new-window":
            let (id, s, _) = try tab()
            try need(s, .newWindow)
            try ask([.init(.newWindow(with: id), s, "move tab \(id) to a new window")])
            return ["movedToNewWindow": id]
        case "tabs.find":
            // The Find Tab panel: every open tab in every connected browser and
            // profile whose title or address has every word typed.
            guard let query = input["query"] as? String, !query.trimmingCharacters(in: .whitespaces).isEmpty else {
                throw TabError(message: "Give query: words from a tab's title or address.")
            }
            let labels = profileLabels(sessions)
            let browsers = Dictionary(sessions.map { ($0.socketPath, $0.browser) }, uniquingKeysWith: { a, _ in a })
            let found = TabSearch.find(query, in: TabSearch.items(sessions))
            return ["tabs": found.map { item in
                ["id": item.tab.id, "window": item.tab.windowId, "title": item.tab.title, "url": item.tab.url,
                 "active": item.tab.active, "audible": item.tab.audible, "muted": item.tab.muted, "browser": browsers[item.socketPath] ?? "", "label": labels[item.socketPath] ?? ""] as [String: Any]
            }]
        case "tabs.send":
            // The sidebar's Send to Another Profile: open the page in the other
            // profile, and close the tab here only once that browser says it opened.
            let (id, s, w) = try tab()
            guard let to = input["to"] as? String, !to.isEmpty else {
                throw TabError(message: "Give to: the browser profile to send it to, as tabs list names it (\"Work (Google Chrome)\"), or a profile or browser name.")
            }
            let incognito = s.store.orderedWindows.first { $0.window.id == w }?.window.incognito ?? false
            guard !incognito else { throw TabError(message: "Tab \(id) is in a private window; betterlink never sends a private page to another profile.") }
            guard let page = s.store.orderedWindows.flatMap(\.tabs).first(where: { $0.id == id }), TabTransfer.canSend(page.url) else {
                throw TabError(message: "Tab \(id) shows a browser page or nothing; only web pages and files can be sent.")
            }
            let others = sessions.filter { TabTransfer.canSend(from: s.id, to: $0.id, incognito: false) }
            let named = profileLabels(sessions)
            let labels = others.map { ($0, named[$0.id] ?? $0.browser) }
            let wanted = to.lowercased()
            var hits = labels.filter { $0.1.lowercased() == wanted }
            if hits.isEmpty {
                hits = labels.filter { hit in
                    let other = hit.0
                    return TabsModel.profileName(of: other)?.lowercased() == wanted || other.browser.lowercased() == wanted
                        || Browser.known.first(where: { $0.name == other.browser })?.bundleId.lowercased() == wanted
                }
            }
            let names = labels.map(\.1).joined(separator: ", ")
            guard !hits.isEmpty else {
                throw TabError(message: others.isEmpty ? "No other browser profile is open with the Tabs extension."
                                                       : "No open browser profile \"\(to)\". Open now: \(names).")
            }
            guard hits.count == 1, let hit = hits.first else {
                throw TabError(message: "\"\(to)\" names more than one open profile: \(hits.map(\.1).joined(separator: ", ")). Give the whole name.")
            }
            let (target, label) = hit
            let open = Command.open(page.url)
            hub.send(open, to: target.socketPath)
            guard let answer = acks.wait(open.id, seconds: 5) else {
                throw TabError(message: "\(label) didn't answer, so tab \(id) stays open here.")
            }
            guard answer.ok else {
                throw TabError(message: "\(label) couldn't open the page (\(answer.error ?? "no reason given")), so tab \(id) stays open here.")
            }
            NSRunningApplication(processIdentifier: pid_t(target.browserPid))?.activate()
            if let problem = CommandAnswers.run([.init(.close(id), s, "close tab \(id)")], send: { hub.send($0, to: $1) }, wait: { acks.wait($0, seconds: $1) }) {
                throw TabError(message: "\(label) opened the page, but the tab here may still be open. \(problem)")
            }
            return ["sent": id, "url": page.url, "to": label]
        case "sidebar.folders.open":
            // The folder menu's Open All (#41): each link not already open in
            // the browser gets a tab, in the focused window.
            let (links, problem) = Agent.folderLinks(input, folder: SettingsFolder.resolve())
            if let problem { throw TabError(message: problem) }
            let s = try session(sessions, browser: nil)
            let open = s.store.orderedWindows.flatMap(\.tabs)
            let closed = links.filter { l in !open.contains { SavedLink.same($0.url, l.url) } }
            try ask(closed.map { .init(.open($0.url), s, "open \($0.url)") })
            return ["opened": closed.map(\.url), "alreadyOpen": links.count - closed.count, "browser": s.browser]
        case "sidebar.folders.close-tabs":
            // The folder menu's Close All Tabs (#41): the tabs at the folder's
            // links' addresses close; the links stay saved.
            let (links, problem) = Agent.folderLinks(input, folder: SettingsFolder.resolve())
            if let problem { throw TabError(message: problem) }
            let found = sessions.map { s in
                (s, s.store.orderedWindows.flatMap(\.tabs).filter { t in links.contains { SavedLink.same(t.url, $0.url) } }.map(\.id))
            }
            try ask(found.flatMap { closing($0.1, in: $0.0) })
            return ["closed": found.flatMap(\.1)]
        case "tabs.group":
            // The tab menu's Add to Group: into `group`, or a new group
            // (named `title`, in `color`, when given).
            let tabs = try several()
            guard let s = tabs.first?.1, tabs.allSatisfy({ $0.1.socketPath == s.socketPath }) else {
                throw TabError(message: "Give tabs from one browser profile: a group is in one window.")
            }
            try need(s, .group)
            let into = try int(input, "group")
            if let into { _ = try group(into) }
            let title = input["title"] as? String
            let color = try groupColor()
            if into != nil, title != nil || color != nil { throw TabError(message: "title and color name a new group; use tabs group-set to change one.") }
            let cmd = Command.group(tabs.map(\.0), into: into, title: title, color: color)
            try ask([.init(cmd, s, "group them")])
            var out: [String: Any] = ["grouped": tabs.map(\.0)]
            if let into { out["group"] = into }
            return out
        case "tabs.ungroup":
            let tabs = try several()
            for (_, s) in tabs { try need(s, .ungroup) }
            try ask(bySession(tabs).map { .init(.ungroup($0.1), $0.0, "take them out of their group") })
            return ["ungrouped": tabs.map(\.0)]
        case "tabs.group-set":
            // The group header's Rename Group, Color and Collapse/Expand Group.
            guard let id = try int(input, "group") else { throw TabError(message: "Give group: a group id (tabs list).") }
            let (s, _) = try group(id)
            try need(s, .updateGroup)
            let title = input["title"] as? String
            let color = try groupColor()
            var collapsed: Bool?
            if let n = input["collapsed"] as? NSNumber, CFGetTypeID(n) == CFBooleanGetTypeID() { collapsed = n.boolValue }
            guard title != nil || color != nil || collapsed != nil else { throw TabError(message: "Give title, color or collapsed.") }
            try ask([.init(.updateGroup(id, title: title?.trimmingCharacters(in: .whitespacesAndNewlines), color: color, collapsed: collapsed), s, "change group \(id)")])
            var out: [String: Any] = ["group": id]
            if let title { out["title"] = title }
            if let color { out["color"] = color }
            if let collapsed { out["collapsed"] = collapsed }
            return out
        case "tabs.group-close":
            guard let id = try int(input, "group") else { throw TabError(message: "Give group: a group id (tabs list).") }
            let (s, tabs) = try group(id)
            let ids = tabs.map(\.id)
            try ask(closing(ids, in: s))
            return ["closed": ids]
        case "tabs.group-save":
            // The group header's Save Group as Folder: tabs save, with the
            // group's tabs and a folder named after it.
            guard let id = try int(input, "group") else { throw TabError(message: "Give group: a group id (tabs list).") }
            let (s, tabs) = try group(id)
            var forward = input
            forward["tabs"] = tabs.map(\.id)
            forward["tab"] = nil
            forward["group"] = nil
            forward["browser"] = s.browser
            if forward["to"] == nil { forward["to"] = "top" }
            forward["folder"] = TabGroupRuns.label(s.store.groups[id] ?? TabGroup(id: id, windowId: -1), count: tabs.count)
            return try tabCommand("tabs.save", forward, hub, sessions, acks)
        case "tabs.close-others", "tabs.close-below":
            let (id, s, w) = try tab()
            guard let window = s.store.orderedWindows.first(where: { $0.window.id == w }) else { return ["closed": []] }
            let tabs = window.tabs
            let held = try spared(tabs)
            let index = tabs.firstIndex { $0.id == id } ?? 0
            let candidates = command == "tabs.close-below" ? Array(tabs.dropFirst(index + 1)) : tabs.filter { $0.id != id }
            let close = candidates.map(\.id).filter { !held.contains($0) }
            try ask(closing(close, in: s))
            return ["closed": close, "keptHeldBySavedLinks": candidates.map(\.id).filter { held.contains($0) }]
        case "tabs.rename":
            // A name the sidebar shows in place of the page's title until the
            // tab closes. Empty takes it away. The browser never hears of it.
            let (id, s, w) = try tab()
            guard let n = input["name"] as? String else { throw TabError(message: "Give name: text, or \"\" to show the page's title again.") }
            if s.store.windows[w]?.incognito == true { throw TabError(message: "Tabs in private windows can't be renamed.") }
            let d = MenuBarIcon.defaults(), place = TabNamesModel.place(s)
            var names = TabNamesModel.read(d)
            if names.set(n, tab: id, profile: place.profile, pid: place.pid) { d.set(names.stored, forKey: TabNamesModel.defaultsKey) }
            return ["tab": id, "name": names.name(id, profile: place.profile, pid: place.pid) ?? NSNull()]
        case "tabs.clear":
            // The sidebar's Clear: every tab of the window but the one you are on,
            // pinned tabs and saved links' tabs.
            let (_, s, w) = try tab()
            guard let window = s.store.orderedWindows.first(where: { $0.window.id == w }) else { return ["closed": []] }
            let close = TabClear.closing(window.tabs, claimed: try spared(window.tabs)).map(\.id)
            try ask(closing(close, in: s))
            return ["closed": close]
        default:
            throw TabError(message: "Unknown command \(command).")
        }
    }

    // MARK: Sidebar settings

    /// The Sidebar page's settings, from the same keys SidebarController uses.
    /// `shown` and `width` are what a window gets when nothing was chosen for
    /// it: a window hidden with the shortcut, or with its edge dragged, has
    /// its own, which only the app knows.
    static func sidebarSettings() -> [String: Any] {
        let d = MenuBarIcon.defaults()
        let w = d.double(forKey: "sidebar.width")
        return [
            "enabled": d.bool(forKey: "sidebar.enabled"),
            "shown": !d.bool(forKey: "sidebar.collapsed"),
            "side": (SidebarSide(rawValue: d.string(forKey: "sidebar.side") ?? "") ?? .right).rawValue,
            "width": SidebarGeometry.allows(w) ? w : 280,
            "takeOverTabs": d.object(forKey: "sidebar.takeOverTabs") as? Bool ?? true,
            // A hidden or full-screen window's sidebar comes over the page at the screen's edge.
            "peekOnEdge": d.object(forKey: "sidebar.peek") as? Bool ?? true,
            // A new tab (⌘T, the browser's +, the New Tab field) moves under the pinned tabs.
            "newTabsFirst": d.bool(forKey: "sidebar.newTabsFirst"),
            // A routed link whose page is open in its profile switches to that tab.
            "switchToOpenTab": RoutedTab.isOn(in: d),
            "shortcut": (Shortcut.load(d, key: "sidebar.shortcut") ?? .sidebarDefault).display,
            "findShortcut": (Shortcut.load(d, key: "sidebar.findShortcut") ?? .findTabDefault).display,
            // The first to the ninth Favorite's, "none" for one without.
            "favoriteShortcuts": FavoriteShortcuts.load(d).displays,
            // None until picked: Add Tab to Favorites, Previous Tab, Next Tab.
            "saveTabShortcut": PickedShortcut.saveTab.load(d)?.display ?? "none",
            "recentBackShortcut": PickedShortcut.recentBack.load(d)?.display ?? "none",
            "recentForwardShortcut": PickedShortcut.recentForward.load(d)?.display ?? "none",
            // Previous Tab and Next Tab show the window's tabs as cards with page pictures while held (on by default).
            "tabPreviews": SidebarSettings.tabPreviews(in: d),
            // The open tab above or below in the sidebar's order: none until picked.
            "tabAboveShortcut": PickedShortcut.tabAbove.load(d)?.display ?? "none",
            "tabBelowShortcut": PickedShortcut.tabBelow.load(d)?.display ?? "none",
            // Undo and Redo in the sidebar with the browser in front: ⌃⌥Z and ⌃⌥⇧Z until changed.
            "undoShortcut": PickedShortcut.undo.load(d)?.display ?? "none",
            "redoShortcut": PickedShortcut.redo.load(d)?.display ?? "none",
            // Copy Clean Link: the tab's address without tracking parameters. None until picked.
            "copyCleanLinkShortcut": PickedShortcut.copyCleanLink.load(d)?.display ?? "none",
            // The note a sidebar shows when one of its shortcuts worked: on, where, and the kinds turned off.
            "shortcutToasts": ShortcutToasts.load(d).on,
            "shortcutToastsPosition": ShortcutToasts.load(d).position.rawValue,
            "shortcutToastsOff": ShortcutToasts.load(d).off.sorted(),
            // False: this macOS no longer says which browser window is which, and no window gets a sidebar.
            "canTellWindowsApart": AXWindow.numbersWindows,
            // False: betterlink can't read a window's corner radius on this Mac (its macOS wasn't checked,
            // or lacks the call), and every sidebar is cut for a 20 pt corner (SidebarSeam.fallbackRadius).
            "readsWindowCorners": WindowServer.readsCorners,
            "browsers": (d.array(forKey: "sidebar.browsers") as? [String]).map { Browser.sidebarHosts($0).sorted() }
                // Until changed, every installed browser the sidebar can attach to (SidebarController.defaultBrowsers).
                ?? Browser.known.filter { $0.attachesByDefault
                    && NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0.bundleId) != nil }.map(\.bundleId).sorted(),
        ]
    }

    static func setSidebarSettings(_ input: [String: Any]) -> Data {
        let d = MenuBarIcon.defaults()
        func bool(_ k: String) -> Bool?? {
            guard let v = input[k] else { return .some(nil) }
            guard let n = v as? NSNumber, CFGetTypeID(n) == CFBooleanGetTypeID() else { return nil }
            return .some(n.boolValue)
        }
        guard let enabled = bool("enabled"), let shown = bool("shown"), let take = bool("takeOverTabs"),
              let peek = bool("peekOnEdge"), let first = bool("newTabsFirst"), let reuse = bool("switchToOpenTab"),
              let toastsOn = bool("shortcutToasts"), let previews = bool("tabPreviews") else {
            return AgentResponseJSON.failure("enabled, shown, takeOverTabs, peekOnEdge, newTabsFirst, switchToOpenTab, tabPreviews and shortcutToasts must be true or false.")
        }
        var toasts = ShortcutToasts.load(d)
        var toastsGiven = false
        if let toastsOn { toasts.on = toastsOn; toastsGiven = true }
        if let v = input["shortcutToastsPosition"] {
            guard let t = v as? String, let p = ShortcutToasts.Position(rawValue: t) else {
                return AgentResponseJSON.failure("shortcutToastsPosition must be top or bottom.")
            }
            toasts.position = p; toastsGiven = true
        }
        if let v = input["shortcutToastsOff"] {
            guard let t = v as? String, let off = ShortcutToasts.parseOff(t) else {
                return AgentResponseJSON.failure("shortcutToastsOff must be none or comma-separated names from \(ShortcutToasts.kinds.map(\.name).joined(separator: ", ")).")
            }
            toasts.off = off; toastsGiven = true
        }
        var side: String?
        if let s = input["side"] {
            guard let s = s as? String, SidebarSide(rawValue: s) != nil else {
                return AgentResponseJSON.failure("side must be \(SidebarSide.allCases.map(\.rawValue).joined(separator: " or ")).")
            }
            side = s
        }
        var width: Double?
        if let v = input["width"] {
            guard let n = v as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(), SidebarGeometry.allows(n.doubleValue) else {
                return AgentResponseJSON.failure("width must be \(Int(SidebarGeometry.compactWidth)) (icons only) or a number of points from 200 to 440.")
            }
            width = n.doubleValue == Double(SidebarGeometry.compactWidth) ? n.doubleValue : (n.doubleValue / 10).rounded() * 10
        }
        var browsers: [String]?
        if let v = input["browsers"] {
            guard let list = v as? [String] else { return AgentResponseJSON.failure("browsers must be a list of bundle ids or names.") }
            var ids: [String] = []
            for b in list {
                guard let known = Browser.known.first(where: { $0.bundleId.lowercased() == b.lowercased() || $0.name.lowercased() == b.lowercased() }) else {
                    return AgentResponseJSON.failure("No browser \"\(b)\" betterlink knows (browsers list).")
                }
                guard known.hostsSidebar else {
                    return AgentResponseJSON.failure("The sidebar can't attach to \(known.name): it works with Chromium browsers, Firefox, Zen and Safari.")
                }
                ids.append(known.bundleId)
            }
            browsers = Array(Set(ids)).sorted()
        }
        // .some(nil) when not given; nil when given and unreadable.
        func shortcut(_ k: String) -> Shortcut?? {
            guard let v = input[k] else { return .some(nil) }
            guard let text = v as? String, let s = Shortcut.parse(text) else { return nil }
            return .some(s)
        }
        guard let toggle = shortcut("shortcut"), let find = shortcut("findShortcut") else {
            return AgentResponseJSON.failure("shortcut and findShortcut must be Command, Control or Option with a letter, digit, Space or arrow, and Shift if you like (\"ctrl+opt+f\", \"cmd+k\" or \"⌃⌥F\").")
        }
        let finalToggle = toggle ?? Shortcut.load(d, key: "sidebar.shortcut") ?? .sidebarDefault
        let finalFind = find ?? Shortcut.load(d, key: "sidebar.findShortcut") ?? .findTabDefault
        if (toggle != nil || find != nil), finalToggle == finalFind {
            return AgentResponseJSON.failure("shortcut and findShortcut can't be the same keys (\(finalToggle.display)).")
        }
        var favorites: FavoriteShortcuts?
        if let v = input["favoriteShortcuts"] {
            guard let text = v as? String, let f = FavoriteShortcuts.parse(text) else {
                return AgentResponseJSON.failure("favoriteShortcuts must be off, the keys to hold with the digits 1 to 9 (\"cmd\", \"ctrl+opt\"), or up to nine comma-separated shortcuts with Command, Control or Option, each once (\"cmd+1,none,ctrl+opt+k\").")
            }
            favorites = f
        }
        if toggle != nil || find != nil || favorites != nil,
           let problem = (favorites ?? FavoriteShortcuts.load(d)).problem(toggle: finalToggle, find: finalFind) {
            return AgentResponseJSON.failure(problem)
        }
        // Pro features: turning them on needs Pro; turning them off never does.
        if !ProLicense.current().isPro {
            if reuse == true { return AgentResponseJSON.failure(ProLicense.refusal(.switchToOpenTab)) }
            if let favorites, !favorites.isOff { return AgentResponseJSON.failure(ProLicense.refusal(.favoriteShortcuts)) }
        }
        var picked = PickedShortcut.loadAll(d)
        var pickedGiven = false
        for p in PickedShortcut.all {
            guard let v = input[p.name] else { continue }
            guard let text = v as? String, let s = PickedShortcut.parse(text) else {
                return AgentResponseJSON.failure("\(p.name) must be none, or Command, Control or Option with a letter, digit, Space, Tab or arrow (\"cmd+d\", \"ctrl+tab\" or \"⌃⌥D\").")
            }
            picked[p] = s
            pickedGiven = true
        }
        if pickedGiven || toggle != nil || find != nil || favorites != nil {
            for p in PickedShortcut.all {
                if let problem = p.problem(picked[p], toggle: finalToggle, find: finalFind,
                                           favorites: favorites ?? FavoriteShortcuts.load(d), picked: picked) {
                    return AgentResponseJSON.failure("\(p.name): \(problem)")
                }
            }
        }
        if enabled == nil, shown == nil, take == nil, peek == nil, first == nil, reuse == nil, side == nil, width == nil, browsers == nil, toggle == nil, find == nil, favorites == nil,
           previews == nil, !pickedGiven, !toastsGiven {
            return AgentResponseJSON.failure("Give any of enabled, shown, side, width, takeOverTabs, peekOnEdge, newTabsFirst, switchToOpenTab, browsers, shortcut, findShortcut, favoriteShortcuts, saveTabShortcut, recentBackShortcut, recentForwardShortcut, tabPreviews, tabAboveShortcut, tabBelowShortcut, undoShortcut, redoShortcut, copyCleanLinkShortcut, shortcutToasts, shortcutToastsPosition, shortcutToastsOff.")
        }
        if toastsGiven { toasts.save(d) }
        toggle?.save(d, key: "sidebar.shortcut")
        find?.save(d, key: "sidebar.findShortcut")
        favorites?.save(d)
        if pickedGiven { for p in PickedShortcut.all { p.save(picked[p], d) } }
        if let enabled { d.set(enabled, forKey: "sidebar.enabled") }
        // For every window, also one hidden or shown on its own: the running
        // app (or the next launch) takes the marks as "apply to all".
        if let shown { d.set(!shown, forKey: "sidebar.collapsed"); d.set(true, forKey: "sidebar.shownForAll") }
        if let take { d.set(take, forKey: "sidebar.takeOverTabs") }
        if let peek { d.set(peek, forKey: "sidebar.peek") }
        if let first { d.set(first, forKey: "sidebar.newTabsFirst") }
        if let previews { d.set(previews, forKey: SidebarSettings.tabPreviewsKey) }
        if let reuse { d.set(reuse, forKey: RoutedTab.defaultsKey) }
        if let side { d.set(side, forKey: "sidebar.side") }
        if let width { d.set(width, forKey: "sidebar.width"); d.set(true, forKey: "sidebar.widthForAll") }
        if let browsers { d.set(browsers, forKey: "sidebar.browsers") }
        d.synchronize()  // the running app reads it as soon as it is notified
        var out = sidebarSettings()
        out["note"] = "This Mac only. Turning the sidebar on needs Accessibility for betterlink (the Sidebar page asks for it)."
        // Keys just set that the browser or every app also uses: they work, and this says what they replace there.
        var takes: [String: String] = [:]
        if let toggle, let n = toggle.takeover(does: "Show or Hide the Sidebar") { takes["shortcut"] = n }
        if let find, let n = find.takeover(does: "Command Bar") { takes["findShortcut"] = n }
        if let favorites {
            // The digits are the point of these keys, so only other keys get a note.
            let notes = favorites.slots.enumerated().map { n, s in
                s.flatMap { FavoriteShortcuts.digitCodes.contains($0.keyCode) ? nil : $0.takeover(does: "Favorite \(n + 1)") }
            }
            if notes.contains(where: { $0 != nil }) { takes["favoriteShortcuts"] = notes.map { $0 ?? "" }.joined(separator: " ").trimmingCharacters(in: .whitespaces) }
        }
        for p in PickedShortcut.all where input[p.name] != nil {
            if let s = picked[p], let n = s.takeover(does: p.does) { takes[p.name] = n }
        }
        if !takes.isEmpty { out["takesOver"] = takes }
        return AgentResponseJSON.success(out)
    }
}
