/// The sidebar's Clear button: which of a window's tabs it closes. Every tab
/// below the divider except the one you are on (closing every tab would
/// close the window) and the browser's pinned tabs. A saved link's tab is
/// never below the divider, so it stays too.
public enum TabClear {
    /// `claimed`: the tabs saved links hold.
    public static func closing(_ tabs: [Tab], claimed: Set<Int>) -> [Tab] {
        tabs.filter { !claimed.contains($0.id) && !$0.active && !$0.pinned }
    }

    /// What "Close Tabs" closes once it is confirmed: of the tabs the
    /// question counted (`asked`), those Clear would still close now. One
    /// switched to, pinned or saved while the question was up stays open, and
    /// one opened meanwhile was never asked about.
    public static func confirmed(_ asked: [Tab], now tabs: [Tab], claimed: Set<Int>) -> [Tab] {
        let asked = Set(asked.map(\.id))
        return closing(tabs, claimed: claimed).filter { asked.contains($0.id) }
    }
}
