import AppKit
import BetterlinkCore
import TabSyncCore

/// What the browser's own tab strip offered on a right-click, for when the
/// sidebar stands in for it. Each one is a command to the Tabs extension, and
/// only does something when the installed extension runs that command
/// (`BrowserSession.can`): an older copy keeps working with what it has.
extension TabsModel {
    func setMuted(_ muted: Bool, _ tab: BrowserTab, in s: BrowserSession) {
        guard s.can(.mute) else { return }
        send(.mute(tab.id, muted), to: s)
    }

    func duplicate(_ tab: BrowserTab, in s: BrowserSession) {
        guard s.can(.duplicate) else { return }
        send(.duplicate(tab.id), to: s)
    }

    func reload(_ tab: BrowserTab, in s: BrowserSession) {
        guard s.can(.reload) else { return }
        send(.reload(tab.id), to: s)
    }

    /// Moves a tab to `index` in its window's tab order (or in `windowId`).
    func move(_ tab: BrowserTab, to index: Int, in s: BrowserSession, windowId: Int? = nil) {
        guard s.can(.move) else { return }
        send(.move(tab.id, to: max(0, index), windowId: windowId), to: s)
    }

    /// Moves the tab with this id to `index` (the browser's, as `move` takes it).
    func move(tab id: Int, to index: Int, in s: BrowserSession, windowId: Int?) {
        guard s.can(.move) else { return }
        send(.move(id, to: max(0, index), windowId: windowId), to: s)
    }

    func moveToNewWindow(_ tab: BrowserTab, in s: BrowserSession) {
        guard s.can(.newWindow) else { return }
        send(.newWindow(with: tab.id), to: s)
    }

    /// Sends a tab to `url` and shows it: a held tab back to its saved page.
    func navigate(_ tab: BrowserTab, to url: String, in s: BrowserSession) {
        guard s.can(.navigate) else { return }
        send(.navigate(tab.id, to: url), to: s)
    }

    /// Closes several tabs: in one command when the extension can, else one
    /// by one. Every close the sidebar makes comes here, and Undo opens them
    /// again (`SidebarHistory`).
    func close(_ list: [BrowserTab], in s: BrowserSession) {
        guard !list.isEmpty else { return }
        remember(closing: list, in: s)
        send(closing: list.map(\.id), in: s)
    }

    /// Closes tabs by id, recording nothing (Redo of tabs Undo opened).
    func send(closing ids: [Int], in s: BrowserSession) {
        guard !ids.isEmpty else { return }
        if s.can(.closeMany) {
            send(.close(ids), to: s)
        } else {
            for id in ids { send(.close(id), to: s) }
        }
    }

    /// Writes the tabs about to close into the sidebar's history, named as a
    /// menu would say it: Close “Inbox”, Close 3 Tabs. Not from a private
    /// window (the history is a file), and only pages a tab can open again.
    private func remember(closing list: [BrowserTab], in s: BrowserSession) {
        let kept = list.filter { !SidebarHoldsModel.isPrivate(windowId: $0.windowId, in: s) && Self.reopenable($0.url) }
        guard !kept.isEmpty else { return }
        let tabs = kept.sorted { $0.index < $1.index }.map { SidebarHistory.ClosedTab(url: $0.url, title: $0.title, index: $0.index) }
        let label = kept.count == 1 ? "Close \u{201C}\(kept[0].title.isEmpty ? kept[0].url : kept[0].title)\u{201D}" : "Close \(kept.count) Tabs"
        SidebarLibraryModel.shared.record(closed: .init(browser: SidebarHoldsModel.key(s), windowId: kept[0].windowId, tabs: tabs), label: label)
    }

    /// The pages the Tabs extension opens (its OPENABLE).
    static func reopenable(_ url: String) -> Bool {
        let l = url.lowercased()
        return ["http://", "https://", "chrome:", "about:", "file:"].contains { l.hasPrefix($0) }
    }

    /// Undo (or Redo, `forward`) of tabs the sidebar closed: opens each again
    /// where it was, behind the tab you are on, or closes again those Undo
    /// opened. Says why when its browser isn't there: the step stays the next
    /// to undo, and a second try passes over it.
    func turn(_ step: SidebarHistory.Step, forward: Bool, store: SidebarStore) -> String? {
        guard let closed = step.tabs else { return nil }
        guard let s = sessions.first(where: { SidebarHoldsModel.key($0) == closed.browser }) else {
            // Asked for twice: that browser may be gone for good, and would
            // hold up every step before it.
            guard awaitedStep == step.id else {
                awaitedStep = step.id
                return "The browser those tabs were in isn't open with the Tabs extension. \(forward ? "Redo" : "Undo") again to pass over this step."
            }
            awaitedStep = nil
            try? store.turned(step.id, forward: forward)
            return "Passed over \(step.label): its browser isn't open."
        }
        if forward {
            let ids = Set(closed.reopened ?? [])
            let open = s.store.orderedWindows.flatMap(\.tabs).map(\.id).filter { ids.contains($0) }
            // Nothing left to close: done all the same, or it would block the redo after it.
            try? store.turned(step.id, forward: true)
            guard !open.isEmpty else { return "The tabs Undo opened are closed already." }
            send(closing: open, in: s)
            return nil
        }
        // In their own window when it is still open, else the browser's front one.
        let window = closed.windowId.flatMap { s.store.entry($0) == nil ? nil : $0 }
        // Undone once the tabs are on their way, so a second ⌘Z doesn't open
        // them twice. A page the browser refuses (Firefox opens no file: or
        // about: page for an extension) would be refused every time, so the
        // step isn't put back: the ones before it can still be undone.
        try? store.turned(step.id, forward: false)
        reopened[step.id] = []
        for t in closed.tabs.sorted(by: { $0.index < $1.index }) {
            reopen(t.url, in: s, windowId: window, at: window == nil ? nil : t.index, for: step.id, store: store)
        }
        return nil
    }

    // MARK: Tab groups (#34). The browser is the one place they live: each
    // change goes to it, and comes back as the group's or the tab's event.

    /// Collapses or expands a tab group, in the browser too.
    func setCollapsed(_ collapsed: Bool, _ group: TabGroup, in s: BrowserSession) {
        guard s.can(.updateGroup) else { return }
        send(.updateGroup(group.id, collapsed: collapsed), to: s)
    }

    func rename(_ group: TabGroup, to title: String, in s: BrowserSession) {
        guard s.can(.updateGroup) else { return }
        send(.updateGroup(group.id, title: title.trimmingCharacters(in: .whitespacesAndNewlines)), to: s)
    }

    func recolor(_ group: TabGroup, to color: String, in s: BrowserSession) {
        guard s.can(.updateGroup), TabGroup.colors.contains(color) else { return }
        send(.updateGroup(group.id, color: color), to: s)
    }

    /// Puts tabs in `group`, or in a new group of their own when nil.
    func group(_ list: [BrowserTab], into group: TabGroup?, in s: BrowserSession) {
        guard s.can(.group), !list.isEmpty else { return }
        send(.group(list.map(\.id), into: group?.id), to: s)
    }

    /// Takes tabs out of their groups; a group left empty goes away.
    func ungroup(_ list: [BrowserTab], in s: BrowserSession) {
        guard s.can(.ungroup), !list.isEmpty else { return }
        send(.ungroup(list.map(\.id)), to: s)
    }

    /// Opens a saved link in a new tab. The tab it makes becomes the link's
    /// tab (SidebarHoldsModel) when the extension names it in its answer.
    func open(_ link: SavedLink, in s: BrowserSession, windowId: Int?) {
        let id = send(.open(Self.normalize(link.url), windowId: windowId), to: s)
        SidebarHoldsModel.shared.opening(command: id, for: link.id, in: s, windowId: windowId)
    }

    /// Opens a saved link's page in a tab behind the one you are on (a
    /// middle-click, #45). Its tab becomes the link's, as a plain open's does.
    func openInBackground(_ link: SavedLink, in s: BrowserSession, windowId: Int?) {
        let id = send(.openInBackground(Self.normalize(link.url), windowId: windowId), to: s)
        SidebarHoldsModel.shared.opening(command: id, for: link.id, in: s, windowId: windowId)
    }

    static func copy(_ url: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(url, forType: .string)
    }

    /// Copy Link and Copy Clean Link: `url` without its tracking parameters
    /// (`CleanLink`) on the clipboard, and a toast saying what was copied.
    /// `toast`: false when the sidebar's own note says it (`ShortcutToasts`).
    static func copyClean(_ url: String, toast: Bool = true) {
        let clean = CleanLink.clean(url)
        copy(clean.url)
        guard toast else { return }
        LinkToastWindow.shared.show(message: "Link copied", detail: CleanLink.summary(clean.removed),
                                    position: LinkToast.position(in: MenuBarIcon.defaults()))
    }
}
