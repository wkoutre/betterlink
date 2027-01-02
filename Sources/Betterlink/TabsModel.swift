import AppKit
import os
import BetterlinkCore
import SwiftUI
import TabSyncCore

/// SwiftUI has its own `Tab` (macOS 15), so name the browser's explicitly.
typealias BrowserTab = TabSyncCore.Tab

/// Every open tab in every connected browser, live, for the
/// sidebar. The browser pushes each change through the Tabs extension and
/// betterlink-tabhost the instant it happens; nothing here polls.
@MainActor
final class TabsModel: ObservableObject {
    static let shared = TabsModel()

    @Published private(set) var sessions: [BrowserSession] = []
    /// Browser profiles, by the extension's instance id (see ProfileLocator):
    /// which one, its name ("Claude", "Work"), and the color the browser
    /// paints its window frame, when it has one.
    @Published private(set) var profiles: [String: (ref: ProfileRef, name: String, color: UInt32?)] = [:]
    /// Every profile name in each Chromium browser's Local State, by bundle
    /// id, read with the profiles above. A Dia window titled with a name not
    /// in it shows a Dia Space that runs on another profile's data, not a
    /// profile of its own (WindowPairing.namesOtherProfile).
    @Published private(set) var browserProfileNames: [String: Set<String>] = [:]
    /// Whether each copy of the extension, by instance id, came from the
    /// Chrome Web Store; read with its profile above.
    @Published private(set) var storeCopies: [String: Bool] = [:]
    private var profileLookups: [String: Date] = [:]
    /// When each instance's profile was first looked for.
    private var profileFirstLookups: [String: Date] = [:]
    @Published private(set) var registrationError: String?
    /// Bumped after a register/unregister so the browser rows re-read their state.
    @Published private(set) var registrationVersion = 0
    /// The version of the Tabs extension in the folder browsers load it from
    /// (`ExtensionCopy.folder`), or nil when nothing is there.
    @Published private(set) var extensionVersion: String?
    @Published private(set) var extensionError: String?
    /// The browser whose setup guide is open on the Sidebar page, if any.
    @Published var setupGuide: Browser?
    /// Sessions already asked to reload their extension: each is asked once.
    private var askedToReload: Set<String> = []
    private var hub: SyncHub?
    /// When each connection's list was last checked against its browser.
    private var refreshPacer = RefreshPacer()
    private var frontObserver: NSObjectProtocol?

    /// Starts listening the first time the Sidebar page opens or the sidebar
    /// turns on, so betterlink does no tab work for anyone who uses neither.
    func start() {
        guard hub == nil else { return }
        refreshExtension()
        // Brave or Dia set up before betterlink knew it reads Chrome's folder.
        for b in Browser.known {
            if let f = b.hostFolder, HostRegistration.repair(dataFolder: f, hostPath: Self.hostPath) { registrationVersion += 1 }
        }
        // The hub hands on a title or icon change once, then holds the rest
        // until `publish()` collects the lists: under churn the main thread
        // hears of what tabs show once per publish, not once per message.
        let hub = SyncHub(holdingContent: true, onLine: { [weak self] path, m in
            // A page picture for the tab switcher: decoded here, off the main thread.
            if m.type == "preview" {
                if let tab = m.tabId, let image = m.image.flatMap(TabPreviews.decode) {
                    DispatchQueue.main.async { TabPreviews.shared.set(image, tab: tab, session: path) }
                }
                return
            }
            if m.type == "event", m.kind == "tabRemoved", let tab = m.tabId {
                DispatchQueue.main.async { TabPreviews.shared.remove(tab: tab, session: path) }
            }
            // Two things saved links' held tabs need the moment the browser says
            // them: the tab an open made (its ack), and a tab closed on its own.
            if m.type == "ack", let id = m.id {
                let ok = m.ok == true
                let full = CommandBarActions.Ack(ok: ok, error: m.error, result: m.result)
                DispatchQueue.main.async {
                    if let tab = m.tabId { SidebarHoldsModel.shared.opened(command: id, tab: tab) }
                    if let ask = self?.asks.removeValue(forKey: id) { return ask(full) }
                    self?.answered(command: id, ok: ok, tab: m.tabId)
                }
            } else if m.type == "event", m.kind == "tabRemoved", m.isWindowClosing != true, let tab = m.tabId {
                DispatchQueue.main.async { SidebarHoldsModel.shared.closed(tab: tab, socketPath: path) }
            } else if m.type == "event", m.kind == "tabCreated", let tab = m.tab, NewTabsFirst.isNewTabPage(tab.url) {
                DispatchQueue.main.async { self?.created(tab, socketPath: path) }
            }
            // A browser window closing: its sidebar goes now, not once the
            // lists are next published (`SidebarController.browserClosed`).
            // Once per window: a window's tabs each say it is closing (`WindowClosings`).
            if m.type == "event", let wid = m.windowId,
               m.kind == "windowRemoved" || (m.kind == "tabRemoved" && m.isWindowClosing == true),
               self?.closings.withLock({ $0.first(session: path, windowId: wid, last: m.kind == "windowRemoved") }) == true {
                DragTrace.log("closed: the extension says window \(wid) is closing (\(m.kind ?? ""), \(path))")
                DispatchQueue.main.async { SidebarController.shared.browserClosed(session: path, windowId: wid) }
            }
            if m.type == "event", m.kind == "windowFocused" {
                DragTrace.log("focus: the extension says window \(m.windowId ?? -1) has it (\(path))")
            }
            // Whether the change that follows is only what a tab shows.
            if !PublishPacer.isContent(m) { self?.urgent.withLock { $0 = true } }
        }, onChange: { [weak self] s in
            guard let self else { return }
            // Taken here, on the hub's queue, so it belongs to this change.
            let urgent = self.urgent.withLock { u in defer { u = false }; return u || s.count != self.seen.withLock({ $0 }) }
            self.seen.withLock { $0 = s.count }
            DispatchQueue.main.async {
                // Every list, not only the ones drawn: a held tab's address
                // must be known the moment it changes, before it closes (the
                // hub hands an address change on at once).
                SidebarHoldsModel.shared.settle(s, links: SidebarLibraryModel.shared.library.allLinkIDs)
                self.changed(s, urgent: urgent)
            }
        })
        self.hub = hub
        hub.start()
        // Safari's extension reaches the app itself, not through the tab
        // helper: its relay puts Safari's sockets beside the helpers'.
        SafariBridge.shared.start()
        // A browser coming to the front has its lists checked, at most once a
        // minute each (`RefreshPacer`): a list that went wrong without a
        // sequence gap is put right before anyone looks at it for long.
        frontObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            let pid = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.processIdentifier
            MainActor.assumeIsolated { if let pid { self?.browserInFront(pid) } }
        }
    }

    /// The connected browser that was last the app in front: where the
    /// Command Bar acts when betterlink's own window is in front.
    private(set) var lastBrowserPid: Int?

    private func browserInFront(_ pid: pid_t) {
        if sessions.contains(where: { $0.browserPid == Int(pid) }) { lastBrowserPid = Int(pid) }
        let now = CACurrentMediaTime()
        for s in sessions where s.browserPid == Int(pid) && refreshPacer.browserInFront(s.id, now: now) {
            hub?.send(.refresh(), to: s.socketPath)
        }
    }

    /// Asks these sessions for a fresh list, without icons: where each
    /// window is and which has the focus (`PlaceRefresh`).
    func refresh(_ ids: [String]) {
        for s in sessions where ids.contains(s.id) { hub?.send(.refresh(), to: s.socketPath) }
    }

    /// What the Sidebar page says under a browser's row: which of its
    /// profiles have the Tabs extension connected, and on what version.
    func connections(_ b: Browser) -> ExtensionConnections {
        let running = !NSRunningApplication.runningApplications(withBundleIdentifier: b.bundleId).isEmpty
        let mine = sessions.filter { NSRunningApplication(processIdentifier: pid_t($0.browserPid))?.bundleIdentifier == b.bundleId }
        return ExtensionConnections(running: running,
                                    sessions: mine.map { (name: $0.instance.flatMap { profiles[$0]?.name }, version: $0.extensionVersion) },
                                    folderVersion: extensionVersion,
                                    waiting: mine.map { s in s.store.hasSnapshot ? nil : s.stall.map { .browser($0) } ?? .tabs },
                                    fromStore: mine.map { s in s.instance.flatMap { storeCopies[$0] } },
                                    storeServes: b.family == .chromium)
    }

    /// How often, at most, what tabs show goes on while it keeps changing
    /// (`PublishPacer.interval`; the sidebar says which). When it gets
    /// shorter, what was held back goes on at once.
    var interval = PublishPacer.interval(sidebarOnScreen: false, browserInFront: false) {
        didSet { if interval < oldValue, latest != nil { publish() } }
    }
    /// The tab lists as last handed on, when not published yet. The hub may
    /// hold newer titles and icons: `publish()` collects those.
    private var latest: [BrowserSession]?
    private var pacer = PublishPacer()
    /// A paced publish waiting to happen; one that goes early takes its place.
    private var later: DispatchWorkItem?
    private nonisolated let urgent = OSAllocatedUnfairLock(initialState: false)
    private nonisolated let seen = OSAllocatedUnfairLock(initialState: 0)
    private nonisolated let closings = OSAllocatedUnfairLock(initialState: WindowClosings())

    private func changed(_ s: [BrowserSession], urgent: Bool) {
        latest = s
        TabPreviews.shared.keep(sessions: Set(s.map(\.socketPath)))
        switch pacer.changed(urgent: urgent, now: CACurrentMediaTime(), interval: interval) {
        case .now: publish()
        case .after(let seconds):
            let work = DispatchWorkItem { [weak self] in self?.publish() }
            later?.cancel()
            later = work
            DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
        case .waiting: break
        }
    }

    private func publish() {
        later?.cancel()
        later = nil
        guard let handed = latest else { return }
        latest = nil
        let s = hub?.collect() ?? handed
        let now = CACurrentMediaTime()
        pacer.published(now: now)
        sessions = s
        // Names of tabs that closed go with them.
        TabNamesModel.shared.settle(s)
        for x in s { refreshPacer.connected(x.id, now: now) }
        refreshPacer.keep(Set(s.map(\.id)))
        lookUpProfiles(s)
        reloadOutdatedExtensions(s)
    }

    /// The browser a session runs in and the folder its profiles live in.
    nonisolated static func profileFolder(of s: BrowserSession) -> (browser: Browser, root: URL)? {
        guard let app = NSRunningApplication(processIdentifier: pid_t(s.browserPid)),
              let browser = app.bundleIdentifier.flatMap({ Browser.known(bundleId: $0) }),
              let folder = browser.hostFolder else { return nil }
        let root = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support").appendingPathComponent(folder)
        return (browser, root)
    }

    /// Which profile holds the extension copy `instance`, its name and its
    /// color. Reads files: off the main thread.
    nonisolated static func readProfile(instance: String, browserPid: Int, _ browser: Browser, _ root: URL) -> (ProfileRef, String, UInt32?)? {
        if browser.family == .firefox {
            // Firefox and Zen: the profile whose lock the browser process holds.
            // profiles.ini may be unreadable (FirefoxProfile says why).
            let ini = FileManager.default.contents(atPath: root.appendingPathComponent("profiles.ini").path).flatMap { String(data: $0, encoding: .utf8) }
            guard let name = FirefoxProfile.name(openPaths: openPaths(pid: pid_t(browserPid)), profilesINI: ini, root: root) else { return nil }
            // Firefox picks a profile by its name (BrowserProfile.directory).
            return (ProfileRef(browser: browser.bundleId, directory: name), name, nil)
        }
        guard let dir = ProfileLocator.directory(instance: instance, dataFolder: root) else { return nil }
        let state = FileManager.default.contents(atPath: root.appendingPathComponent("Local State").path)
        let name = state.flatMap { ProfileCatalog.parse(localStateJSON: $0, browser: browser.bundleId)
            .profiles.first { $0.directory == dir }?.name } ?? dir
        let ref = ProfileRef(browser: browser.bundleId, directory: dir)
        let prefs = FileManager.default.contents(atPath: root.appendingPathComponent(dir).appendingPathComponent("Preferences").path)
        let color = ProfileCatalog.profileColor(browser, preferencesJSON: prefs, localStateJSON: state, directory: dir)
        return (ref, name, color)
    }

    /// Whether a session's copy came from the Chrome Web Store: nil in a
    /// browser the store doesn't serve. Reads a folder.
    nonisolated static func isStoreCopy(_ s: BrowserSession, in ref: ProfileRef, _ browser: Browser, _ root: URL) -> Bool? {
        guard browser.family == .chromium, let version = s.extensionVersion else { return nil }
        return ProfileLocator.isStoreCopy(version: version, directory: ref.directory, dataFolder: root)
    }

    /// Every profile name in a Chromium browser's Local State, or nil when
    /// it can't be read (or the browser keeps no such file). Reads a file:
    /// off the main thread.
    nonisolated static func profileNames(_ browser: Browser, _ root: URL) -> Set<String>? {
        guard browser.family == .chromium,
              let state = FileManager.default.contents(atPath: root.appendingPathComponent("Local State").path) else { return nil }
        let names = Set(ProfileCatalog.parse(localStateJSON: state, browser: browser.bundleId).profiles.map(\.name))
        return names.isEmpty ? nil : names
    }

    /// The paths of the files process `pid` has open (one of the user's own
    /// processes; another's reads as none).
    nonisolated static func openPaths(pid: pid_t) -> [String] {
        let size = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
        guard size > 0 else { return [] }
        let stride = MemoryLayout<proc_fdinfo>.stride
        var fds = [proc_fdinfo](repeating: proc_fdinfo(), count: Int(size) / stride + 16)
        let got = fds.withUnsafeMutableBytes { proc_pidinfo(pid, PROC_PIDLISTFDS, 0, $0.baseAddress, Int32($0.count)) }
        guard got > 0 else { return [] }
        var paths: [String] = []
        for fd in fds.prefix(Int(got) / stride) where fd.proc_fdtype == UInt32(PROX_FDTYPE_VNODE) {
            var info = vnode_fdinfowithpath()
            let want = Int32(MemoryLayout<vnode_fdinfowithpath>.size)
            guard proc_pidfdinfo(pid, fd.proc_fd, PROC_PIDFDVNODEPATHINFO, &info, want) == want else { continue }
            let path = withUnsafeBytes(of: info.pvip.vip_path) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
            if !path.isEmpty { paths.append(path) }
        }
        return paths
    }

    /// A browser without profiles (Safari): its one browser profile, named
    /// for the browser, as Link Rules lists it (`ProfileCatalog.addingPlain`).
    nonisolated static func plainProfile(of s: BrowserSession) -> (ProfileRef, String, UInt32?)? {
        guard let app = NSRunningApplication(processIdentifier: pid_t(s.browserPid)),
              let browser = app.bundleIdentifier.flatMap({ Browser.known(bundleId: $0) }),
              browser.family == .plain else { return nil }
        return (ProfileRef(browser: browser.bundleId, directory: ""), browser.name, nil)
    }

    /// A session's profile name, at once (the command line has no time to wait
    /// for the background look). Nil when it can't be told.
    nonisolated static func profileName(of s: BrowserSession) -> String? {
        if let plain = plainProfile(of: s) { return plain.1 }
        guard let instance = s.instance, let place = profileFolder(of: s) else { return nil }
        return readProfile(instance: instance, browserPid: s.browserPid, place.browser, place.root)?.1
    }

    /// What the sidebar calls a connected browser profile: "Work (Google Chrome)",
    /// or the browser alone while its profile isn't known, numbered when two
    /// read the same (see `TabTransfer.labels`).
    func label(of s: BrowserSession) -> String {
        TabTransfer.labels(sessions.map { (id: $0.id, base: baseLabel(of: $0)) })[s.id] ?? baseLabel(of: s)
    }

    private func baseLabel(of s: BrowserSession) -> String {
        guard let name = s.instance.flatMap({ profiles[$0]?.name }), !name.isEmpty else { return s.browser }
        return "\(name) (\(s.browser))"
    }

    /// The page in front of `s`'s focused window, to tell apart two profiles
    /// whose names can't be read.
    func frontTitle(of s: BrowserSession) -> String? {
        let windows = s.store.orderedWindows.filter { $0.window.isNormal && !$0.window.incognito }
        let window = windows.first { $0.window.focused } ?? windows.first
        guard let title = window?.tabs.first(where: \.active)?.title, !title.isEmpty else { return nil }
        return title
    }

    // MARK: A routed link that is already open

    /// Switches waiting for the browser's answer: command id -> how to open
    /// the link the usual way, should the tab be gone by then.
    private var routedSwitches: [String: () -> Void] = [:]
    /// How long a switch waits for the browser to answer before the link
    /// opens the usual way, so a browser that stopped answering never loses it.
    static let switchAnswerWait: TimeInterval = 3

    /// When the browser profile `ref` has a tab at `link`'s page (or a saved
    /// link of that page holds one), switches to it, brings that browser
    /// forward and returns true. `otherwise` runs if the browser then says
    /// the tab is gone, or doesn't answer. False, with nothing done, when the
    /// profile's Tabs extension isn't connected or no tab has the page: the
    /// link opens the usual way (`RoutedTab`). A link to a place in the page
    /// (#fragment) goes there in that tab.
    func switchToOpenTab(_ link: String, in ref: ProfileRef, otherwise: @escaping () -> Void) -> Bool {
        guard let s = sessions.first(where: { s in
            s.store.hasSnapshot && s.can(.activate) && s.instance.flatMap { profiles[$0]?.ref } == ref
        }) else { return false }
        let windows = s.store.orderedWindows.map { e in
            RoutedTab.Window(id: e.id, focused: e.window.focused, isPrivate: e.window.incognito, isNormal: e.window.isNormal,
                             tabs: e.tabs.map { RoutedTab.Tab(id: $0.id, url: $0.url, active: $0.active) })
        }
        guard let hit = RoutedTab.find(link: link, windows: windows,
                                       savedLinks: SidebarLibraryModel.shared.library.profiles.flatMap(\.allLinks),
                                       holds: SidebarHoldsModel.shared.holds(in: s)),
              hit.load == nil || s.can(.navigate) else { return false }
        // `.navigate` brings the tab forward too.
        let id = send(hit.load.map { Command.navigate(hit.tab, to: $0) } ?? .activate(hit.tab), to: s)
        routedSwitches[id] = otherwise
        // The extension focuses the tab's window; the browser comes with it.
        NSRunningApplication(processIdentifier: pid_t(s.browserPid))?.activate()
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.switchAnswerWait) { [weak self] in
            self?.routedSwitches.removeValue(forKey: id)?()
        }
        return true
    }

    // MARK: Sending a tab to another profile or browser

    private var transfers = TabTransfer()

    /// The other connected profiles and browsers `tab` can go to from window
    /// `incognito` or not, by their sidebar label. Empty when its page can't
    /// be sent (a browser's own page, a blank tab).
    func sendTargets(for tab: BrowserTab, from s: BrowserSession, incognito: Bool) -> [BrowserSession] {
        guard TabTransfer.canSend(tab.url) else { return [] }
        return sessions.filter { TabTransfer.canSend(from: s.id, to: $0.id, incognito: incognito) }
            .map { ($0, label(of: $0)) }
            .sorted { $0.1.localizedStandardCompare($1.1) == .orderedAscending }
            .map(\.0)
    }

    /// Opens `tab`'s page in `target`'s front window and closes it here once
    /// `target` says it opened. No answer in 10 s: the tab stays.
    func send(_ tab: BrowserTab, from s: BrowserSession, to target: BrowserSession) {
        guard TabTransfer.canSend(tab.url), TabTransfer.canSend(from: s.id, to: target.id, incognito: false) else { return }
        let id = send(.open(tab.url), to: target)
        transfers.started(command: id, closing: .init(socketPath: s.socketPath, tabId: tab.id))
        // The extension brings its window forward; the browser comes with it.
        NSRunningApplication(processIdentifier: pid_t(target.browserPid))?.activate()
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self] in self?.transfers.gaveUp(command: id) }
    }

    private func answered(command: String, ok: Bool, tab: Int?) {
        if let a = acks.removeValue(forKey: command) { return a(ok) }
        if let r = reopening.removeValue(forKey: command) {
            if ok, let tab {
                reopened[r.step, default: []].append(tab)
                try? r.store.reopened(reopened[r.step] ?? [], in: r.step)
            }
        }
        if let top = toTop.removeValue(forKey: command) {
            if ok, let tab { hub?.send(.move(tab, to: top.index), to: top.socketPath) }
            return
        }
        if let otherwise = routedSwitches.removeValue(forKey: command) {
            if !ok { otherwise() }
            return
        }
        guard let source = transfers.answered(command: command, ok: ok) else { return }
        hub?.send(.close(source.tabId), to: source.socketPath)
    }

    /// Puts this app's copy of the Tabs extension where browsers load it from,
    /// when this app's is newer or none is there yet (see `ExtensionCopy`).
    func refreshExtension() {
        let folder = ExtensionCopy.folder
        if let bundled = ExtensionCopy.bundled() {
            do {
                try ExtensionCopy.refresh(from: bundled, to: folder)
                extensionError = nil
            } catch {
                extensionError = "Couldn't put the Tabs extension in its folder: \(error.localizedDescription)"
            }
        }
        extensionVersion = ExtensionCopy.version(of: folder)
    }

    /// Shows the extension's folder in Finder, ready to drag onto the browser's
    /// Extensions page.
    func showExtensionFolder() {
        refreshExtension()
        guard extensionVersion != nil else { return }
        NSWorkspace.shared.activateFileViewerSelecting([ExtensionCopy.folder])
    }

    /// A browser still running the extension from before betterlink updated is
    /// told to reload it, once. The extension reloads only if its own files
    /// really changed, so a copy loaded from somewhere else stays as it is.
    private func reloadOutdatedExtensions(_ sessions: [BrowserSession]) {
        for s in sessions where !askedToReload.contains(s.id)
            && ExtensionCopy.shouldReload(running: s.extensionVersion, folderVersion: extensionVersion, canReload: s.can(.reloadSelf)) {
            askedToReload.insert(s.id)
            hub?.send(.reloadSelf(), to: s.socketPath)
        }
    }

    /// Finds each new session's profile in the background: the extension's id
    /// in a profile folder's extension storage, then that folder's name in the
    /// browser's Local State. Retried at most every 5 s until found, for a
    /// minute, then every 30 s (`ProfileLocator.lookAgain`).
    /// The color comes from the profile's Preferences (a custom theme) or
    /// Local State (the frame color).
    private func lookUpProfiles(_ sessions: [BrowserSession]) {
        for s in sessions {
            // Known ones are read again at most every 30 s, on the next tab
            // change, so a name or color changed in the browser shows up.
            // Safari has no profile folders: its one browser profile is the
            // browser, as Link Rules lists it, so its sidebar can be given a
            // Sidebar Profile like any other.
            if let instance = s.instance, let plain = Self.plainProfile(of: s) {
                if let old = profiles[instance], old.ref == plain.0, old.name == plain.1 { continue }
                profiles[instance] = plain
                continue
            }
            guard let instance = s.instance,
                  Date().timeIntervalSince(profileLookups[instance] ?? .distantPast)
                    > ProfileLocator.lookAgain(found: profiles[instance] != nil,
                                               lookingFor: Date().timeIntervalSince(profileFirstLookups[instance] ?? Date())),
                  let place = Self.profileFolder(of: s) else { continue }
            profileLookups[instance] = Date()
            if profileFirstLookups[instance] == nil { profileFirstLookups[instance] = Date() }
            DispatchQueue.global(qos: .utility).async {
                let all = Self.profileNames(place.browser, place.root)
                guard let (ref, name, color) = Self.readProfile(instance: instance, browserPid: s.browserPid, place.browser, place.root) else { return }
                let store = Self.isStoreCopy(s, in: ref, place.browser, place.root)
                DispatchQueue.main.async {
                    if self.storeCopies[instance] != store { self.storeCopies[instance] = store }
                    if let all, self.browserProfileNames[place.browser.bundleId] != all { self.browserProfileNames[place.browser.bundleId] = all }
                    // Publish only a change: a re-read that finds the same
                    // profile must not redraw everything watching it.
                    if let old = self.profiles[instance], old.ref == ref, old.name == name, old.color == color { return }
                    self.profiles[instance] = (ref, name, color)
                }
            }
        }
    }

    /// The New Tab field's open. With New tabs at the top on, the tab it
    /// makes goes under the window's pinned tabs once the browser says which
    /// it is (the open's ack).
    func open(_ text: String, in s: BrowserSession, windowId: Int? = nil) {
        let cmd = Command.open(Self.normalize(text), windowId: windowId)
        if let windowId, newTabsFirst(in: s) {
            toTop[cmd.id] = (s.socketPath, NewTabsFirst.pinned(in: s.store, window: windowId))
        }
        hub?.send(cmd, to: s.socketPath)
    }

    /// Opens `url` in a tab behind the one you are on and moves the new tab
    /// to `index` once the browser names it: a saved link dragged among the
    /// tabs (unsaved) that had no tab open.
    func openBehind(_ url: String, in s: BrowserSession, windowId: Int?, at index: Int) {
        let cmd = Command.openInBackground(Self.normalize(url), windowId: windowId)
        if s.can(.move) { toTop[cmd.id] = (s.socketPath, max(0, index)) }
        hub?.send(cmd, to: s.socketPath)
    }

    /// Opens a closed tab's page again for Undo, behind the tab you are on,
    /// and puts it back at `index`. The browser's answer names the tab, which
    /// the step keeps for Redo to close (`SidebarStore.reopened`).
    func reopen(_ url: String, in s: BrowserSession, windowId: Int?, at index: Int?, for step: UUID, store: SidebarStore) {
        let cmd = Command.openInBackground(url, windowId: windowId)
        if let index, s.can(.move) { toTop[cmd.id] = (s.socketPath, max(0, index)) }
        reopening[cmd.id] = (step, store)
        hub?.send(cmd, to: s.socketPath)
    }

    /// Undo's opens waiting for their tab: the step, and the tabs it opened so far.
    private var reopening: [String: (step: UUID, store: SidebarStore)] = [:]
    /// Starts afresh each time Undo opens a step's tabs, so Redo closes only those.
    var reopened: [UUID: [Int]] = [:]
    /// The step last not undone because its browser isn't open (`turn`).
    var awaitedStep: UUID?

    /// Opens waiting for their tab, to move it where it belongs: the New Tab
    /// field's to the top (#39), an unsaved link's to where it was dropped.
    private var toTop: [String: (socketPath: String, index: Int)] = [:]

    private func newTabsFirst(in s: BrowserSession) -> Bool {
        let sidebar = SidebarController.shared
        return sidebar.enabled && sidebar.newTabsFirst && s.can(.move)
    }

    /// The browser opened a new tab page (⌘T, its +): with New tabs at the
    /// top on, it goes under its window's pinned tabs. A tab a link opened
    /// isn't one, so it stays beside its page.
    private func created(_ tab: TabSyncCore.Tab, socketPath: String) {
        guard let s = sessions.first(where: { $0.socketPath == socketPath }), newTabsFirst(in: s),
              let index = NewTabsFirst.index(for: tab, pinnedInWindow: NewTabsFirst.pinned(in: s.store, window: tab.windowId))
        else { return }
        hub?.send(.move(tab.id, to: index), to: socketPath)
    }
    /// Sends any command to a browser; its id comes back for matching the ack.
    /// The tab actions built on this are in TabActions.swift.
    @discardableResult
    func send(_ cmd: Command, to s: BrowserSession) -> String {
        hub?.send(cmd, to: s.socketPath)
        return cmd.id
    }

    /// Sends a command and hears the browser's answer: whether it did it
    /// (`answered`, on the main thread). No answer within a second, none.
    func send(_ cmd: Command, to s: BrowserSession, answered: @escaping (Bool) -> Void) {
        let id = send(cmd, to: s)
        acks[id] = answered
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.acks.removeValue(forKey: id) }
    }
    private var acks: [String: (Bool) -> Void] = [:]

    /// Sends a command and waits for the browser's whole answer: whether it
    /// did it, why not, and what it found (the Command Bar's `act`s). No
    /// answer within `seconds`, `Ack.noAnswer`.
    func ask(_ cmd: Command, to s: BrowserSession, seconds: Double = 5) async -> CommandBarActions.Ack {
        await withCheckedContinuation { (done: CheckedContinuation<CommandBarActions.Ack, Never>) in
            let id = send(cmd, to: s)
            asks[id] = { done.resume(returning: $0) }
            DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
                self?.asks.removeValue(forKey: id)?(.noAnswer)
            }
        }
    }
    private var asks: [String: (CommandBarActions.Ack) -> Void] = [:]
    func activate(_ tab: BrowserTab, in s: BrowserSession) { hub?.send(.activate(tab.id), to: s.socketPath) }
    func close(_ tab: BrowserTab, in s: BrowserSession) { close([tab], in: s) }

    /// The host binary inside the running app (Contents/Helpers), or next to the
    /// executable for `swift run`.
    nonisolated static var hostPath: String {
        let bundled = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/betterlink-tabhost")
        if FileManager.default.isExecutableFile(atPath: bundled.path) { return bundled.path }
        return Bundle.main.executableURL!.deletingLastPathComponent().appendingPathComponent("betterlink-tabhost").path
    }

    /// Every sidebar browser's data folder, for a file two browsers share.
    nonisolated static var sharers: [String] { Browser.known.compactMap(\.hostFolder) }

    /// Why Uninstall left the file: another browser reads the same one.
    nonisolated static func keptNote(_ b: Browser, _ others: [String]) -> String {
        let names = others.compactMap { f in Browser.known.first { $0.dataFolder == f }?.name }
        return "\(b.name) reads the same helper file as \(names.joined(separator: " and ")), which is still set up, so the file stays. Uninstall it there too to remove it."
    }

    func state(_ b: Browser) -> HostRegistration.State {
        guard let folder = b.hostFolder else { return .notInstalled }
        return HostRegistration.state(dataFolder: folder, hostPath: Self.hostPath)
    }

    /// `betterlink tabs setup` wrote or removed a helper file from another process.
    func registrationChanged() { registrationVersion += 1 }

    func setRegistered(_ on: Bool, _ b: Browser) {
        guard let folder = b.hostFolder else { return }
        do {
            if on { try HostRegistration.install(dataFolder: folder, hostPath: Self.hostPath) }
            else if case .keptFor(let others) = try HostRegistration.uninstall(dataFolder: folder, sharers: Self.sharers) {
                registrationError = Self.keptNote(b, others); registrationVersion += 1; return
            }
            registrationError = nil
        } catch {
            registrationError = on ? HostRegistration.failureText(browser: b.name, error) : "Couldn't update \(b.name): \(error.localizedDescription)"
        }
        registrationVersion += 1
    }

    nonisolated static func normalize(_ raw: String) -> String {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.range(of: #"^[a-zA-Z][a-zA-Z0-9+.-]*:"#, options: .regularExpression) != nil { return s }
        if s.contains("."), !s.contains(" ") { return "https://" + s }
        return "https://www.google.com/search?q=" + (s.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? s)
    }
}

/// A tab's site icon, only when the browser handed it over inline (a data:
/// URL). betterlink makes no network requests, so a remote icon URL is never
/// fetched; SavedIcon shows a letter instead.
struct Favicon: View {
    let url: String
    var body: some View {
        Group {
            if let img = Self.inlineImage(url) { Image(nsImage: img).resizable() }
        }
        .frame(width: DS.scaled(16), height: DS.scaled(16))
        .accessibilityHidden(true)
    }

    /// Decoded icons by their data: URL. A row redraws whenever its tab changes,
    /// and decoding the same icon each time was the sidebar's largest cost with
    /// many tabs open. A miss is remembered too.
    private static var decoded: [String: NSImage?] = [:]

    static func inlineImage(_ url: String) -> NSImage? {
        guard url.hasPrefix("data:image/") else { return nil }
        if let hit = decoded[url] { return hit }
        var image: NSImage?
        if let comma = url.firstIndex(of: ","), url[..<comma].hasSuffix(";base64"),
           let data = Data(base64Encoded: String(url[url.index(after: comma)...])) {
            image = NSImage(data: data)
        }
        // Far more than one session shows; past it the table starts over.
        if decoded.count >= 800 { decoded.removeAll(keepingCapacity: true) }
        decoded[url] = .some(image)
        return image
    }
}

// MARK: Guided setup

extension TabsModel {
    /// Where Firefox loads an add-on until it quits.
    nonisolated static let debuggingPage = URL(string: "about:debugging#/runtime/this-firefox")!

    /// How the Tabs extension gets into a browser.
    enum AddStep: Equatable {
        /// A Chromium browser: the extension's page in the Chrome Web Store.
        case store
        /// Firefox or Zen with a Mozilla-signed add-on in this app: opening the
        /// file in the browser installs it, once Add is clicked.
        case installAddOn(URL)
        /// Firefox or Zen with an unsigned add-on (a build without Mozilla's
        /// signature): only about:debugging loads it, until the browser quits.
        case loadTemporary(URL)
        /// This build has no add-on for Firefox.
        case noAddOn
    }

    /// The Firefox add-on inside the app, when this build packed one.
    nonisolated static var addOnFile: URL? {
        Bundle.main.url(forResource: "betterlink-tabs-firefox", withExtension: "xpi")
    }

    /// Whether an add-on file carries Mozilla's signature, which release
    /// Firefox needs to keep it installed. The zip's directory lists its
    /// files' names uncompressed.
    nonisolated static func isSigned(addOn url: URL) -> Bool {
        (try? Data(contentsOf: url, options: .mappedIfSafe))?.range(of: Data("META-INF/mozilla.rsa".utf8)) != nil
    }

    nonisolated static func addStep(for b: Browser) -> AddStep {
        guard b.family == .firefox else { return .store }
        guard let xpi = addOnFile else { return .noAddOn }
        return isSigned(addOn: xpi) ? .installAddOn(xpi) : .loadTemporary(xpi)
    }

    /// The guide's second step in `b`: the Chrome Web Store in a Chromium
    /// browser, the add-on file in Firefox or Zen (which asks to add it), or
    /// about:debugging for an unsigned add-on. Calls `done` with nil once the
    /// browser is the active app (so a window shown after it stays in front),
    /// or with why it couldn't. Not for Safari, whose extension comes with the
    /// app. Needs the main run loop running.
    static func openInstallPage(in b: Browser, done: @escaping @MainActor (String?) -> Void) {
        guard b.hostFolder != nil else { return done("\(b.name)'s Tabs extension comes with betterlink: turn it on in Safari Settings, Extensions.") }
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: b.bundleId) else { return done("\(b.name) isn't installed.") }
        let page: URL
        switch addStep(for: b) {
        case .store: page = HostRegistration.storePage
        case .installAddOn(let xpi): page = xpi
        case .loadTemporary: page = debuggingPage
        case .noAddOn: return done("This build of betterlink has no add-on for \(b.name).")
        }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        NSWorkspace.shared.open([page], withApplicationAt: app, configuration: config) { opened, error in
            let message = error.map { "Couldn't open \(page.isFileURL ? "the add-on" : page.absoluteString) in \(b.name): \($0.localizedDescription)" }
            Task { @MainActor in
                if let message { return done(message) }
                // The open's answer comes before the browser has come to the
                // front: wait for its activation, or it lands over whatever
                // is shown next.
                if opened?.isActive == true { return done(nil) }
                var finished = false
                var observer: NSObjectProtocol?
                let finish = {
                    guard !finished else { return }
                    finished = true
                    if let observer { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
                    done(nil)
                }
                observer = NSWorkspace.shared.notificationCenter.addObserver(
                    forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { note in
                    let activated = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                    if activated?.bundleIdentifier == b.bundleId { MainActor.assumeIsolated { finish() } }
                }
                // A browser that never says it came forward (another Space,
                // a full-screen window) still gets its add-on file shown.
                Task { @MainActor in
                    try? await Task.sleep(for: .seconds(3))
                    finish()
                }
            }
        }
    }

    /// What Finder shows in front of the browser after `openInstallPage`,
    /// ready to pick: the unsigned add-on file. Nil when the page or the
    /// browser's own prompt is all there is.
    nonisolated static func fileToShow(for b: Browser) -> URL? {
        switch addStep(for: b) {
        case .loadTemporary(let xpi): return xpi
        case .store, .installAddOn, .noAddOn: return nil
        }
    }

    /// The guide's Open Chrome Web Store (Install Add-on in Firefox and Zen):
    /// the browser's page, then what to drag or pick in Finder in front of it.
    func openInstallPage(in b: Browser) {
        Self.openInstallPage(in: b) { problem in
            let model = TabsModel.shared
            model.extensionError = problem
            guard problem == nil else { return }
            if let show = Self.fileToShow(for: b) { NSWorkspace.shared.activateFileViewerSelecting([show]) }
        }
    }

    /// Opens the setup guide for the browser with this bundle id, on the
    /// Sidebar page (the sidebar's "Set Up Tabs…"). Safari has no guide: its
    /// row on that page is the whole setup.
    func showSetupGuide(bundleId: String) {
        BetterlinkWindow.open(.sidebar)
        guard let b = Browser.known.first(where: { $0.bundleId == bundleId }), b.hostFolder != nil else { return }
        setupGuide = b
    }
}
