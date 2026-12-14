import Foundation

/// What the sidebar's Undo bar says after a close, a remove or an unsave made
/// there: what happened, in the past tense, then what it happened to.
///
/// Not the step's own `label`, which is worded for a menu after "Undo"
/// (Close “Inbox”). Beside an Undo button that read as a command still to
/// run, so a closed tab looked like a question about closing it.
public struct SidebarUndoNotice: Equatable, Sendable {
    /// What happened: Tab closed, 3 tabs closed.
    public var headline: String
    /// The one thing it happened to, by name, when there is one.
    public var detail: String?

    public init(headline: String, detail: String? = nil) {
        self.headline = headline
        self.detail = detail
    }

    /// Headline and name as one sentence, for VoiceOver and the bar's tooltip.
    public var spoken: String {
        guard let detail, !detail.isEmpty else { return headline }
        return "\(headline): \(detail)"
    }

    /// Tabs the sidebar closed (and Undo will open again).
    public static func closed(_ tabs: [SidebarHistory.ClosedTab]) -> SidebarUndoNotice {
        guard tabs.count == 1, let t = tabs.first else { return .init(headline: "\(tabs.count) tabs closed") }
        return .init(headline: "Tab closed", detail: t.title.isEmpty ? t.url : t.title)
    }

    /// Favorites, saved links and folders removed from the sidebar.
    public static func removed(_ removed: [SidebarProfile.Removed]) -> SidebarUndoNotice {
        guard removed.count == 1, let r = removed.first else { return .init(headline: "\(removed.count) items removed") }
        switch (r.item, r.spot) {
        case (.link(let l), .favorites): return .init(headline: "Removed from Favorites", detail: name(l))
        case (.link(let l), .items): return .init(headline: "Link removed", detail: name(l))
        case (.folder(let f), _): return .init(headline: "Folder deleted", detail: f.name)
        }
    }

    /// Saved rows dragged back among the tabs: no longer saved, their tabs kept.
    public static func unsaved(_ removed: [SidebarProfile.Removed]) -> SidebarUndoNotice {
        guard removed.count == 1, let r = removed.first else { return .init(headline: "\(removed.count) items no longer saved") }
        switch r.item {
        case .link(let l): return .init(headline: "No longer saved", detail: name(l))
        case .folder(let f): return .init(headline: "No longer saved", detail: f.name)
        }
    }

    private static func name(_ l: SavedLink) -> String { l.title.isEmpty ? l.url : l.title }
}
