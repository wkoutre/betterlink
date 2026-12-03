import Foundation

/// Small marks on a sidebar's tab rows (#54). Pure, so they are unit tested.
public enum TabMarks {
    /// Whether a tab shows the unread dot after its title went from `old` to
    /// `new`: like Arc, a tab in the background that changes its title (a new
    /// message) is marked until it is the active tab again. The first title a
    /// tab gets is no change.
    public static func unread(marked: Bool, old: String, new: String, active: Bool) -> Bool {
        if active { return false }
        return marked || (!old.isEmpty && old != new)
    }

    /// What a tab's name shows on hover: its full title, and the site it is on.
    public static func hover(title: String, url: String) -> String {
        let host = URL(string: url)?.host ?? ""
        let shown = title.isEmpty ? url : title
        return host.isEmpty || shown == url ? shown : "\(shown)\n\(host)"
    }

    /// The tab the sidebar's sound row names: the first in the window making
    /// sound, else the first muted one that would. `audible` and `muted` per
    /// tab, in tab order; nil when none.
    public static func playing(_ tabs: [(id: Int, audible: Bool, muted: Bool)]) -> Int? {
        tabs.first { $0.audible && !$0.muted }?.id ?? tabs.first { $0.audible }?.id
    }
}
