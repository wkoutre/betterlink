/// The sidebar's Clear button: which of a window's tabs it closes. Every tab
/// below the divider except the one you are on (closing every tab would
/// close the window) and the browser's pinned tabs. A saved link's tab is
/// never below the divider, so it stays too.
public enum TabClear {
    /// `claimed`: the tabs saved links hold.
    public static func closing(_ tabs: [Tab], claimed: Set<Int>) -> [Tab] {
        tabs.filter { !claimed.contains($0.id) && !$0.active && !$0.pinned }
    }
}
