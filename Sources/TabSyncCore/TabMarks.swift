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

    /// A tab's full title, and the site it is on: its help text (a tooltip
    /// while betterlink is the active app, and what VoiceOver reads). A site
    /// only for web pages: a browser page's or an extension's "host" is a name
    /// or an id nobody reads.
    public static func hover(title: String, url: String) -> String {
        let u = URL(string: url)
        let web = u?.scheme == "http" || u?.scheme == "https"
        let host = web ? (u?.host ?? "") : ""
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
