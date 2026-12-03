import Foundation

/// The sidebar's open tabs with Chrome's tab groups (#34): a group's tabs
/// under one header, in the tab strip's order. Pure, so it is unit tested.
public enum TabGroupRuns {
    public enum Row: Equatable, Identifiable, Sendable {
        case tab(Tab)
        /// A group's header and the tabs in it, in order. `tabs` holds them
        /// all, collapsed or not: the header counts them and its menu acts on them.
        case group(TabGroup, tabs: [Tab])

        /// A group's id, with its first tab's: Chrome keeps a group's tabs
        /// side by side, but should two runs of one group ever be on screen
        /// (a list read between two moves) their rows still differ.
        public var id: String {
            switch self {
            case .tab(let t): return "tab-\(t.id)"
            case .group(let g, let tabs): return "group-\(g.id)-\(tabs.first?.id ?? 0)"
            }
        }
    }

    /// `tabs` (a window's, in tab-strip order) as rows: each run of tabs in
    /// one group, when that group is known, is one `.group`; every other tab
    /// is a row of its own. A tab whose group hasn't been described yet
    /// shows on its own, so nothing is hidden behind a header with no name.
    public static func rows(_ tabs: [Tab], groups: [Int: TabGroup]) -> [Row] {
        var out: [Row] = []
        for t in tabs {
            guard t.groupId != TabGroup.none, let g = groups[t.groupId] else {
                out.append(.tab(t))
                continue
            }
            if case .group(let last, var inside)? = out.last, last.id == g.id {
                inside.append(t)
                out[out.count - 1] = .group(g, tabs: inside)
            } else {
                out.append(.group(g, tabs: [t]))
            }
        }
        return out
    }

    /// What a group's header says: its name, or how many tabs it holds when
    /// it has none (as Chrome's own strip shows an unnamed group).
    public static func label(_ g: TabGroup, count: Int) -> String {
        let name = g.title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !name.isEmpty { return name }
        return count == 1 ? "1 tab" : "\(count) tabs"
    }

    /// The tab ids the arrow keys go through, by row: a collapsed group's
    /// tabs are not on screen.
    public static func visibleTabs(_ rows: [Row]) -> [Int] {
        rows.flatMap { row -> [Int] in
            switch row {
            case .tab(let t): return [t.id]
            case .group(let g, let tabs): return g.collapsed ? [] : tabs.map(\.id)
            }
        }
    }
}
