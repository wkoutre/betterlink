import Foundation
import TabSyncCore

/// Does what the Command Bar's actions stand for, and builds the pages of
/// choices some open (Delete Browsing Data, Manage Extensions…). The panel
/// and `betterlink bar run` both come here, so the window and the CLI do
/// exactly the same: one source of truth. What only the app can do (add a
/// Favorite, the sidebar, send a tab to another profile, betterlink's pages)
/// stays in the panel; `run` answers `.notHere` for it.
///
/// Every action that deletes data, closes many tabs or changes a setting
/// opens a page that ends in an explicit choice (`confirm`), never runs
/// straight from the first page. `guarded` lists them; tests hold it.
public enum CommandBarActions {
    /// What the browser answered.
    public struct Ack: Equatable, Sendable {
        public var ok: Bool
        public var error: String?
        public var result: JSONValue?
        public init(ok: Bool, error: String? = nil, result: JSONValue? = nil) { self.ok = ok; self.error = error; self.result = result }
        public static let noAnswer = Ack(ok: false, error: "The browser didn't answer")
    }

    /// How the bar reaches the browser and the Mac.
    public struct Driver: Sendable {
        /// Sends a command to the place's browser and waits for its answer.
        public var send: @Sendable (Command) async -> Ack
        /// Puts text on the clipboard.
        public var copy: @Sendable (String) -> Void
        public init(send: @escaping @Sendable (Command) async -> Ack, copy: @escaping @Sendable (String) -> Void) {
            self.send = send; self.copy = copy
        }
    }

    /// Where the bar acts: a browser profile, the window it opened over and its tab in front.
    public struct Place: Sendable {
        public var session: BrowserSession
        public var windowId: Int?
        public var tab: Tab?
        public init(session: BrowserSession, windowId: Int? = nil, tab: Tab? = nil) {
            self.session = session; self.windowId = windowId; self.tab = tab
        }
        var window: TabStore.WindowEntry? { windowId.flatMap { session.store.entry($0) } }
    }

    /// Where the bar acts when no sidebar says: the browser app in front
    /// (`frontPid`) first, in the window its extension calls focused. When no
    /// window is (Dia at times reports every window unfocused while it is in
    /// front, MAC-MINI-16 2026-12-16), its one normal window, if that is the
    /// only one it has. With several and none focused there is no window:
    /// tab actions aren't offered rather than run on a guessed window.
    public static func front(_ sessions: [BrowserSession], frontPid: Int?) -> Place? {
        func at(_ s: BrowserSession, _ w: TabStore.WindowEntry) -> Place { Place(session: s, windowId: w.window.id, tab: w.tabs.first(where: \.active)) }
        let inFront = sessions.filter { frontPid != nil && $0.browserPid == frontPid }
        func focused(_ pool: [BrowserSession]) -> Place? {
            for s in pool {
                if let w = s.store.orderedWindows.first(where: \.window.focused) { return at(s, w) }
            }
            return nil
        }
        if let p = focused(inFront) { return p }
        if !inFront.isEmpty {
            let normal = inFront.map { s in (s, s.store.orderedWindows.filter(\.window.isNormal)) }.filter { !$0.1.isEmpty }
            if normal.count == 1, normal[0].1.count == 1 { return at(normal[0].0, normal[0].1[0]) }
            return Place(session: inFront[0])
        }
        if let p = focused(sessions) { return p }
        return sessions.first.map { Place(session: $0) }
    }

    /// What happens to the bar after an action.
    public enum Outcome: Equatable, Sendable {
        /// Done: the bar closes.
        case close
        /// Done, and the bar stays open with a word on what happened.
        case keep(String)
        /// Back one page (a choice was made), with a word.
        case pop(String?)
        /// Back to the first page, with a word.
        case reset(String?)
        /// It didn't work: why. The bar stays where it is.
        case failed(String)
        /// Not an action this runs: the app's own (`CommandBarPanel`).
        case notHere
    }

    /// A page of choices.
    public struct Page: Equatable, Sendable {
        public var title: String
        public var entries: [CommandBar.Entry]
        public init(title: String, entries: [CommandBar.Entry]) { self.title = title; self.entries = entries }
    }

    /// The actions that open a page ending in a choice. None of them runs straight away.
    public static let guarded = ["tabs.closeOthers", "tabs.closeRight", "tabs.closeDuplicates", "win.close", "dl.clear",
                                 "data.clear", "ext.manage", "privacy.toggles", "site.permissions", "bar.clearLearned"]

    // MARK: - Pages

    static func action(_ id: String, _ title: String, _ detail: String = "", opens: Bool = false, danger: Bool = false) -> CommandBar.Entry {
        CommandBar.Entry(id: id, kind: .action, title: title, detail: detail, opens: opens, danger: danger)
    }

    static let cancel = action("cancel", "Cancel")

    /// The last step of every destructive command: the whole sentence, verb first, then Cancel.
    public static func confirm(_ id: String, _ title: String, _ detail: String = "") -> [CommandBar.Entry] {
        [action("do:" + id, title, detail, danger: true), cancel]
    }

    /// What Delete Browsing Data can delete (browser-extension/acts.js DATA_TYPES).
    public static let dataTypes: [(key: String, title: String)] = [
        ("cache", "Cached images and files"),
        ("cookies", "Cookies and site data"),
        ("history", "Browsing history"),
        ("downloads", "Download history"),
        ("formData", "Autofill form data"),
    ]

    /// How far back, in seconds; nil is all time.
    public static let ranges: [(title: String, seconds: Int?)] = [
        ("Last hour", 3600), ("Last 24 hours", 86400), ("Last 7 days", 7 * 86400), ("Last 4 weeks", 28 * 86400), ("All time", nil),
    ]

    /// The ranges `key` can be deleted for in this browser. Firefox deletes a
    /// site's storage only all at once.
    static func ranges(for key: String, in s: BrowserSession) -> [(title: String, seconds: Int?)] {
        key == "cookies" && isFirefox(s) ? ranges.filter { $0.seconds == nil } : ranges
    }

    /// Firefox or a browser built on it (Zen).
    static func isFirefox(_ s: BrowserSession) -> Bool {
        Browser.known.first { $0.name == s.browser }?.family == .firefox
    }

    /// Privacy switch titles (browser-extension/acts.js PRIVACY_SETTINGS), by key.
    public static let privacyTitles: [String: String] = [
        "doNotTrackEnabled": "Send \u{201C}Do Not Track\u{201D} requests",
        "hyperlinkAuditingEnabled": "Hyperlink auditing pings",
        "referrersEnabled": "Send referrer headers",
        "topicsEnabled": "Ad topics",
        "fledgeEnabled": "Site-suggested ads",
        "adMeasurementEnabled": "Ad measurement",
        "relatedWebsiteSetsEnabled": "Related website sets",
        "safeBrowsingEnabled": "Safe Browsing",
        "passwordSavingEnabled": "Offer to save passwords",
        "autofillAddressEnabled": "Autofill addresses",
        "autofillCreditCardEnabled": "Autofill payment methods",
        "searchSuggestEnabled": "Search suggestions",
        "spellingServiceEnabled": "Enhanced spell check",
        "translationServiceEnabled": "Offer to translate pages",
        "alternateErrorPagesEnabled": "Suggestions for navigation errors",
        "networkPredictionEnabled": "Preload pages",
    ]

    /// Site permission titles (acts.js SITE_SETTINGS), by key, and what each value says.
    public static let siteTitles: [String: String] = [
        "javascript": "JavaScript", "images": "Images", "cookies": "Cookies", "popups": "Pop-ups and redirects",
        "notifications": "Notifications", "location": "Location", "camera": "Camera", "microphone": "Microphone",
        "automaticDownloads": "Automatic downloads", "clipboard": "Clipboard",
    ]
    public static let valueTitles = ["allow": "Allow", "block": "Block", "ask": "Ask", "session_only": "Clear on exit"]

    static func plural(_ n: Int, _ one: String, _ many: String? = nil) -> String { "\(n) \(n == 1 ? one : many ?? one + "s")" }

    /// The tabs Close Other Tabs closes: every other unpinned tab of the window.
    public static func others(of tab: Tab, in window: [Tab]) -> [Int] {
        window.filter { $0.id != tab.id && !$0.pinned }.map(\.id)
    }

    /// The tabs to the right of `tab` in its window.
    public static func right(of tab: Tab, in window: [Tab]) -> [Int] {
        window.filter { $0.index > tab.index }.map(\.id)
    }

    /// Every copy of an address open more than once, in all windows, so one
    /// tab per address stays: the one in front, else a pinned one, else the first.
    public static func duplicates(in windows: [[Tab]]) -> [Int] {
        // One tab stays per address: the one in front when it is a copy,
        // else a pinned one, else the first. Pinned copies are never closed.
        var order: [String] = [], copies: [String: [Tab]] = [:]
        for t in windows.joined() {
            if copies[t.url] == nil { order.append(t.url) }
            copies[t.url, default: []].append(t)
        }
        return order.flatMap { url -> [Int] in
            let list = copies[url]!
            guard list.count > 1 else { return [] }
            let keep = (list.first(where: \.active) ?? list.first(where: \.pinned) ?? list[0]).id
            return list.filter { $0.id != keep && !$0.pinned }.map(\.id)
        }
    }

    /// Tabs to group by site: each site with two or more ungrouped, unpinned
    /// tabs in the window, in the order its first tab sits.
    public static func bySite(_ window: [Tab]) -> [(site: String, tabs: [Int])] {
        var order: [String] = [], tabs: [String: [Int]] = [:]
        for t in window where !t.pinned && t.groupId == TabGroup.none {
            guard let host = URL(string: t.url)?.host?.lowercased(), !host.isEmpty else { continue }
            let site = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
            if tabs[site] == nil { order.append(site) }
            tabs[site, default: []].append(t.id)
        }
        return order.compactMap { tabs[$0]!.count >= 2 ? ($0, tabs[$0]!) : nil }
    }

    /// The pages `page` opens, by id: a pick of one of these shows choices
    /// instead of acting (the bar's nested pages, `betterlink bar run` without `--confirm`).
    public static let pages = guarded + ["group.add"]

    /// The extension action (`act`) a page or a choice on it needs, so a
    /// browser whose extension lacks it is told so before anything is asked.
    public static func requiredAct(_ id: String) -> String? {
        let base = id.hasPrefix("do:") ? String(id.dropFirst(3)) : id
        let table = [("data.clear", "deleteData"), ("ext.set", "setExtension"), ("ext", "extensions"),
                     ("privacy.flip", "flipPrivacy"), ("privacy", "privacy"), ("site.set", "setSite"),
                     ("site.reset", "resetSite"), ("site", "site"), ("dl.", "downloads"), ("win.close", "closeWindow")]
        return table.first { base.hasPrefix($0.0) }?.1
    }

    /// Whether `id` opens a page of choices rather than doing something.
    public static func opensPage(_ id: String) -> Bool {
        if pages.contains(id) { return true }
        if id.hasPrefix("data.clear/") { return id.split(separator: "/").count <= 3 }
        return id.hasPrefix("ext:") || id.hasPrefix("privacy:") || id.hasPrefix("site:")
    }

    /// The page `id` opens.
    public static func page(_ id: String, at p: Place, _ d: Driver) async throws -> Page {
        let tabs = p.window?.tabs ?? []
        switch id {
        case "tabs.closeOthers":
            let ids = p.tab.map { others(of: $0, in: tabs) } ?? []
            return Page(title: "Close Other Tabs", entries: confirm("tabs.closeOthers", "Close \(plural(ids.count, "other tab"))", "Pinned tabs stay open"))
        case "tabs.closeRight":
            let ids = p.tab.map { right(of: $0, in: tabs) } ?? []
            return Page(title: "Close Tabs to the Right", entries: confirm("tabs.closeRight", "Close \(plural(ids.count, "tab")) to the right"))
        case "tabs.closeDuplicates":
            let ids = duplicates(in: p.session.store.orderedWindows.map(\.tabs))
            return Page(title: "Close Duplicate Tabs", entries: confirm("tabs.closeDuplicates", "Close \(plural(ids.count, "duplicate tab"))", "Tabs in front and pinned tabs stay open"))
        case "win.close":
            return Page(title: "Close Window", entries: confirm("win.close", "Close this window and its \(plural(tabs.count, "tab"))"))
        case "dl.clear":
            return Page(title: "Clear Downloads List", entries: confirm("dl.clear", "Clear the downloads list", "Files on disk are kept"))
        case "bar.clearLearned":
            return Page(title: "Clear Learned Ranking", entries: confirm("bar.clearLearned", "Clear learned ranking", "Results go back to plain text order"))
        case "data.clear":
            return Page(title: "Delete Browsing Data", entries: dataTypes.map { action("data.clear/" + $0.key, $0.title, opens: true) })
        case "group.add":
            let groups = p.session.store.groups.values.filter { $0.windowId == p.windowId }.sorted { $0.id < $1.id }
            return Page(title: "Add Tab to a Group", entries: [action("group.new", "New Group")] + groups.map { g in
                action("group.to/\(g.id)", g.title.isEmpty ? "Untitled \(g.color) group" : g.title, g.color)
            })
        case "ext.manage":
            let r = try await read(d, "extensions")
            let rows = r["extensions"]?.array ?? []
            if rows.isEmpty { return Page(title: "Manage Extensions", entries: [action("cancel", "No other extensions")]) }
            return Page(title: "Manage Extensions", entries: rows.compactMap { e in
                guard let eid = e["id"]?.string, let name = e["name"]?.string else { return nil }
                return CommandBar.Entry(id: "ext:" + eid, kind: .action, title: name, detail: e["enabled"]?.bool == true ? "On" : "Off",
                                        keywords: e["enabled"]?.bool == true ? "on enabled" : "off disabled", opens: true)
            })
        case "privacy.toggles":
            let r = try await read(d, "privacy")
            return Page(title: "Privacy Switches", entries: (r["switches"]?.array ?? []).compactMap { s in
                guard let ns = s["ns"]?.string, let key = s["key"]?.string, let on = s["value"]?.bool else { return nil }
                let control = s["control"]?.string ?? "locked"
                let note = control == "locked" ? " \u{00B7} managed elsewhere" : control == "this" ? " \u{00B7} set by betterlink" : ""
                return CommandBar.Entry(id: "privacy:\(ns)/\(key)/\(on ? 1 : 0)/\(control)", kind: .action, title: privacyTitles[key] ?? key,
                                        detail: (on ? "On" : "Off") + note, keywords: on ? "on" : "off", opens: true)
            })
        case "site.permissions":
            guard let url = p.tab?.url else { throw Failure("No tab in front") }
            let r = try await read(d, "site", ["url": .string(url)])
            guard let site = r["site"]?.string else {
                return Page(title: "Site Permissions", entries: [action("cancel", "This page is not a website")])
            }
            return Page(title: "Site Permissions for \(site)", entries: (r["settings"]?.array ?? []).compactMap { s in
                guard let key = s["key"]?.string, let current = s["current"]?.string else { return nil }
                let values = s["values"]?.array.compactMap(\.string) ?? []
                let held = s["held"]?.bool == true
                return CommandBar.Entry(id: "site:\(key)/\(current)/\(held ? 1 : 0)/" + values.joined(separator: ","), kind: .action,
                                        title: siteTitles[key] ?? key,
                                        detail: "\(valueTitles[current] ?? current) on \(site)" + (held ? " \u{00B7} set by betterlink" : ""),
                                        keywords: current, opens: true)
            })
        default:
            break
        }
        let parts = id.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        if parts[0] == "data.clear", parts.count == 2, let t = dataTypes.first(where: { $0.key == parts[1] }) {
            return Page(title: t.title, entries: ranges(for: t.key, in: p.session).map { action("data.clear/\(t.key)/\($0.seconds ?? 0)", $0.title, opens: true) })
        }
        if parts[0] == "data.clear", parts.count == 3, let t = dataTypes.first(where: { $0.key == parts[1] }),
           let r = ranges.first(where: { ($0.seconds ?? 0) == Int(parts[2]) }) {
            return Page(title: t.title, entries: confirm(id, "Delete \(t.title.lowercased()), \(r.title.lowercased())", "This can't be undone"))
        }
        if id.hasPrefix("ext:") {
            let eid = String(id.dropFirst(4))
            let r = try await read(d, "extensions")
            guard let e = r["extensions"]?.array.first(where: { $0["id"]?.string == eid }), let name = e["name"]?.string else {
                throw Failure("That extension is gone")
            }
            let on = e["enabled"]?.bool == true
            var rows: [CommandBar.Entry] = []
            // Firefox lets no extension turn another off or open the page that can.
            let firefox = isFirefox(p.session)
            if !firefox, e["mayDisable"]?.bool != false {
                rows.append(action("do:ext.set/\(eid)/\(on ? 0 : 1)", on ? "Turn off \(name)" : "Turn on \(name)", danger: on))
            }
            if on, let o = e["optionsUrl"]?.string, !o.isEmpty { rows.append(action("ext.options/" + eid, "Open its options")) }
            if firefox {
                return Page(title: name, entries: rows + [action("cancel", "Turn it \(on ? "off" : "on") on \(p.session.browser)'s Add-ons page (about:addons)")])
            }
            rows.append(action("ext.details/" + eid, "Open its details page"))
            return Page(title: name, entries: rows + [cancel])
        }
        if id.hasPrefix("privacy:"), parts.count == 4 {
            let ns = String(parts[0].dropFirst("privacy:".count)), key = parts[1], on = parts[2] == "1", control = parts[3]
            let title = privacyTitles[key] ?? key
            if control == "locked" {
                return Page(title: title, entries: [action("cancel", "This switch is controlled by policy or another extension")])
            }
            return Page(title: title, entries: confirm("privacy.flip/\(ns)/\(key)", "Turn \(on ? "off" : "on"): \(title)"))
        }
        if id.hasPrefix("site:"), parts.count == 4, let url = p.tab?.url, let host = URL(string: url)?.host {
            let key = String(parts[0].dropFirst("site:".count)), current = parts[1], held = parts[2] == "1"
            let title = siteTitles[key] ?? key
            var rows = parts[3].split(separator: ",").map(String.init).filter { $0 != current }.map { v in
                action("do:site.set/\(key)/\(v)", "\(valueTitles[v] ?? v) \(title.lowercased()) on \(host)", danger: v == "allow")
            }
            if held { rows.append(action("do:site.reset/\(key)", "Reset \(title.lowercased()) on \(host) to the browser's setting")) }
            return Page(title: title, entries: rows + [cancel])
        }
        throw Failure("Nothing to open")
    }

    public struct Failure: Error, Equatable, CustomStringConvertible {
        public var description: String
        public init(_ d: String) { description = d }
    }

    /// Runs a browser action and hands back what it read, or throws why not.
    static func read(_ d: Driver, _ action: String, _ args: [String: JSONValue] = [:]) async throws -> JSONValue {
        let a = await d.send(.act(action, args))
        guard a.ok else { throw Failure(a.error ?? "The browser didn't answer") }
        return a.result ?? .null
    }

    // MARK: - Running

    static func with(_ a: [String: JSONValue], _ b: [String: JSONValue]) -> [String: JSONValue] { a.merging(b) { _, new in new } }

    /// Does the action `id`. Ids are what `CommandBar.actions` and the
    /// pages above give; a "do:" one is the choice at the end of a page.
    public static func run(_ id: String, at p: Place, _ d: Driver) async -> Outcome {
        func send(_ c: Command, _ done: Outcome = .close) async -> Outcome {
            let a = await d.send(c)
            return a.ok ? done : .failed(a.error ?? "The browser didn't answer")
        }
        func act(_ name: String, _ args: [String: JSONValue] = [:], _ done: Outcome = .close) async -> Outcome {
            await send(.act(name, args), done)
        }
        func percent(_ name: String, _ args: [String: JSONValue]) async -> Outcome {
            let a = await d.send(.act(name, args))
            guard a.ok else { return .failed(a.error ?? "The browser didn't answer") }
            return .keep("Zoom \(a.result?["percent"]?.int ?? 100)%")
        }
        let tab = p.tab
        let tabs = p.window?.tabs ?? []
        let tabArgs: [String: JSONValue] = tab.map { ["tabId": .number(Double($0.id))] } ?? [:]
        let window: [String: JSONValue] = p.windowId.map { ["windowId": .number(Double($0))] } ?? [:]
        let needsTab = ["tab.", "tabs.closeOthers", "tabs.closeRight", "group.add", "group.remove", "group.to/", "group.new", "site."]
        if tab == nil, needsTab.contains(where: { id.hasPrefix($0) }) || id.hasPrefix("do:tabs.closeOthers") || id.hasPrefix("do:tabs.closeRight") {
            if !["tab.new", "tab.reopen"].contains(id) { return .failed("No tab in front") }
        }
        switch id {
        case "tab.new": return await send(.open("chrome://newtab/", windowId: p.windowId))
        case "tab.reopen": return await act("restoreClosed")
        case "tab.copyLink": d.copy(tab!.url); return .close
        case "tab.copyCleanLink": d.copy(CleanLink.clean(tab!.url).url); return .close
        case "tab.copyMarkdown":
            let t = tab!.title.isEmpty ? tab!.url : tab!.title
            d.copy("[\(t.replacingOccurrences(of: "]", with: "\\]"))](\(tab!.url))")
            return .keep("Copied Markdown link")
        case "tab.pin": return await act("pin", with(tabArgs, ["pinned": true]))
        case "tab.unpin": return await act("pin", with(tabArgs, ["pinned": false]))
        case "tab.reload": return await send(.reload(tab!.id))
        case "tab.hardReload": return await act("hardReload", tabArgs)
        case "tab.back": return await act("back", tabArgs)
        case "tab.forward": return await act("forward", tabArgs)
        case "tab.duplicate": return await send(.duplicate(tab!.id))
        case "tab.mute": return await send(.mute(tab!.id, true))
        case "tab.unmute": return await send(.mute(tab!.id, false))
        case "tab.bookmark": return await act("bookmark", tabArgs, .keep("Bookmarked in Other Bookmarks"))
        case "tab.readLater": return await act("readLater", tabArgs, .keep("Added to the Reading List"))
        case "tab.newWindow": return await send(.newWindow(with: tab!.id))
        case "tab.zoomIn": return await percent("zoom", with(tabArgs, ["by": 0.1]))
        case "tab.zoomOut": return await percent("zoom", with(tabArgs, ["by": -0.1]))
        case "tab.zoomReset": return await percent("zoom", with(tabArgs, ["reset": true]))
        case "tab.close": return await send(.close(tab!.id))
        case "tabs.discard":
            let a = await d.send(.act("discardBackground"))
            guard a.ok else { return .failed(a.error ?? "The browser didn't answer") }
            return .keep("Discarded \(plural(a.result?["count"]?.int ?? 0, "tab"))")
        case "group.new": return await send(.group([tab!.id]))
        case "group.remove": return await send(.ungroup([tab!.id]))
        case "group.collapseAll", "group.expandAll":
            let collapse = id == "group.collapseAll"
            let groups = p.session.store.groups.values.sorted { $0.id < $1.id }
            for g in groups { let r = await send(.updateGroup(g.id, collapsed: collapse)); if case .failed = r { return r } }
            return .keep("\(collapse ? "Collapsed" : "Expanded") \(plural(groups.count, "group"))")
        case "group.byDomain":
            var made = 0
            for (site, ids) in bySite(tabs) {
                let color = TabGroup.colors[made % TabGroup.colors.count]
                let r = await send(.group(ids, title: site, color: color))
                if case .failed = r { return r }
                made += 1
            }
            return .keep("Made \(plural(made, "group"))")
        case "win.new": return await act("newWindow")
        case "win.incognito": return await act("newWindow", ["incognito": true])
        case "win.merge":
            guard let wid = p.windowId else { return .failed("No window in front") }
            let moving = p.session.store.orderedWindows.filter { $0.window.id != wid && $0.window.isNormal && !$0.window.incognito }.flatMap(\.tabs)
            for t in moving {
                let r = await send(.move(t.id, to: -1, windowId: wid))
                if case .failed = r { return r }
            }
            return .keep("Moved \(plural(moving.count, "tab"))")
        case "win.fullscreen": return await act("windowState", with(window, ["state": "fullscreen"]))
        case "win.minimize": return await act("windowState", with(window, ["state": "minimized"]))
        case "dl.showLast":
            let a = await d.send(.act("downloads", ["what": "showLatest"]))
            guard a.ok else { return .failed(a.error ?? "The browser didn't answer") }
            return a.result?["none"]?.bool == true ? .keep("No downloads yet") : .close
        case "dl.folder": return await act("downloads", ["what": "openFolder"])
        default: break
        }
        if id.hasPrefix("group.to/"), let gid = Int(id.dropFirst("group.to/".count)) { return await send(.group([tab!.id], into: gid)) }
        if id.hasPrefix("ext.options/") || id.hasPrefix("ext.details/") {
            guard let url = await extensionPage(id, on: p.session, d) else {
                return .failed(id.hasPrefix("ext.options/") ? "That extension has no options page, or is gone" : "\(p.session.browser) has no page for one extension")
            }
            return await send(.open(url, windowId: p.windowId))
        }
        guard id.hasPrefix("do:") else { return .notHere }
        let what = String(id.dropFirst(3))
        let parts = what.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        switch parts[0] {
        case "tabs.closeOthers":
            let ids = others(of: tab!, in: tabs)
            return ids.isEmpty ? .reset("No other tabs") : await send(.close(ids), .close)
        case "tabs.closeRight":
            let ids = right(of: tab!, in: tabs)
            return ids.isEmpty ? .reset("No tabs to the right") : await send(.close(ids), .close)
        case "tabs.closeDuplicates":
            let ids = duplicates(in: p.session.store.orderedWindows.map(\.tabs))
            return ids.isEmpty ? .reset("No duplicate tabs") : await send(.close(ids), .reset("Closed \(plural(ids.count, "duplicate tab"))"))
        case "win.close":
            guard let wid = p.windowId else { return .failed("No window in front") }
            return await act("closeWindow", ["windowId": .number(Double(wid))])
        case "dl.clear": return await act("downloads", ["what": "clear"], .reset("Downloads list cleared"))
        case "data.clear":
            guard parts.count == 3, let t = dataTypes.first(where: { $0.key == parts[1] }), let secs = Int(parts[2]) else { break }
            let since = secs == 0 ? 0 : (Date().timeIntervalSince1970 - Double(secs)) * 1000
            return await act("deleteData", ["types": [.string(t.key)], "since": .number(since.rounded())], .reset("Deleted \(t.title.lowercased())"))
        case "ext.set":
            guard parts.count == 3 else { break }
            if isFirefox(p.session) { return .failed("\(p.session.browser) lets only you turn extensions on or off, on its Add-ons page (about:addons)") }
            let on = parts[2] == "1"
            return await act("setExtension", ["id": .string(parts[1]), "enabled": .bool(on)], .pop(on ? "Turned on" : "Turned off"))
        case "privacy.flip":
            guard parts.count == 3 else { break }
            let a = await d.send(.act("flipPrivacy", ["ns": .string(parts[1]), "key": .string(parts[2])]))
            guard a.ok else { return .failed(a.error ?? "The browser didn't answer") }
            let title = privacyTitles[parts[2]] ?? parts[2]
            return .pop("\(title) is \(a.result?["value"]?.bool == true ? "on" : "off")")
        case "site.set":
            guard parts.count == 3, let url = tab?.url else { break }
            let title = siteTitles[parts[1]] ?? parts[1]
            return await act("setSite", ["key": .string(parts[1]), "url": .string(url), "value": .string(parts[2])],
                             .pop("\(title): \(valueTitles[parts[2]] ?? parts[2])"))
        case "site.reset":
            guard parts.count == 2, let url = tab?.url else { break }
            return await act("resetSite", ["key": .string(parts[1]), "url": .string(url)], .pop("\(siteTitles[parts[1]] ?? parts[1]): reset"))
        default:
            // bar.clearLearned and the like: the app's own.
            return .notHere
        }
        return .failed("That choice is out of date")
    }

    /// The address an "ext.options/<id>" or "ext.details/<id>" row opens, read from the browser.
    public static func extensionPage(_ id: String, on s: BrowserSession, _ d: Driver) async -> String? {
        if id.hasPrefix("ext.details/") { return isFirefox(s) ? nil : "chrome://extensions/?id=" + id.dropFirst("ext.details/".count) }
        guard id.hasPrefix("ext.options/") else { return nil }
        let eid = String(id.dropFirst("ext.options/".count))
        let r = try? await read(d, "extensions")
        return r?["extensions"]?.array.first { $0["id"]?.string == eid }?["optionsUrl"]?.string.flatMap { $0.isEmpty ? nil : $0 }
    }
}
