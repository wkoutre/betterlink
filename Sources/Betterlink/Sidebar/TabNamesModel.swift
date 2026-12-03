import BetterlinkCore
import Foundation
import TabSyncCore

/// The names you give open tabs (Rename Tab), for every connected browser
/// profile; the logic is `TabNames`. Kept in UserDefaults on this Mac, never
/// the synced settings folder, so `betterlink tabs rename` can name a tab from
/// another process; a name goes when its tab closes. Never for a tab in a
/// private window.
@MainActor
final class TabNamesModel {
    static let shared = TabNamesModel()

    private(set) var names: TabNames
    /// A separate domain while `BETTERLINK_HOME` is set, like the sidebar's other state.
    private let defaults = MenuBarIcon.defaults()
    nonisolated static let defaultsKey = "sidebar.tabNames"

    private init() {
        names = Self.read(MenuBarIcon.defaults())
    }

    nonisolated static func read(_ d: UserDefaults) -> TabNames { TabNames(stored: d.dictionary(forKey: defaultsKey) ?? [:]) }

    /// The browser profile and run a session's tab ids belong to.
    nonisolated static func place(_ s: BrowserSession) -> (profile: String, pid: Int) {
        (TabNames.profile(instance: s.instance, session: s.id), s.browserPid)
    }

    func name(_ tab: Int, in s: BrowserSession) -> String? {
        guard !names.runs.isEmpty else { return nil }
        let p = Self.place(s)
        return names.name(tab, profile: p.profile, pid: p.pid)
    }

    /// Names `tab`, or takes its name away when `name` is empty.
    func rename(_ tab: BrowserTab, to name: String, in s: BrowserSession) {
        guard !SidebarHoldsModel.isPrivate(windowId: tab.windowId, in: s) else { return }
        let p = Self.place(s)
        change { $0.set(name, tab: tab.id, profile: p.profile, pid: p.pid) }
    }

    /// After every change to the browsers' tab lists: the names of tabs that
    /// closed, and of an earlier run of a browser, go.
    func settle(_ sessions: [BrowserSession]) {
        guard !names.runs.isEmpty else { return }
        let open = Self.open(sessions)
        var next = names
        guard next.settle(open) else { return }
        change { $0.settle(open) }
    }

    nonisolated static func open(_ sessions: [BrowserSession]) -> [TabNames.Open] {
        sessions.filter(\.store.hasSnapshot).map { s in
            let p = place(s)
            return TabNames.Open(profile: p.profile, pid: p.pid, tabs: Set(s.store.orderedWindows.flatMap { $0.tabs.map(\.id) }))
        }
    }

    /// `betterlink tabs rename` wrote new names.
    func reload() {
        let stored = Self.read(defaults)
        guard stored != names else { return }
        names = stored
        SidebarController.shared.tabNamesChanged()
    }

    /// Changes what is saved, read again first: the CLI may have written since.
    private func change(_ body: (inout TabNames) -> Bool) {
        var stored = Self.read(defaults)
        let changed = body(&stored)
        if changed { defaults.set(stored.stored, forKey: Self.defaultsKey) }
        guard stored != names else { return }
        names = stored
        SidebarController.shared.tabNamesChanged()
    }
}
