import Foundation

/// "Ask where": hold the chosen keys while clicking a link in another app and,
/// instead of opening at once, betterlink shows a small panel with the link
/// and where it can go: open it where it would have gone, open it in another
/// Sidebar Profile's browser profile, or save it to a folder there and open it.
/// Like Arc's Little Arc, without a web view: pages still open in the browser.
///
/// Off until keys are chosen. Kept per Mac in UserDefaults, like the link
/// toast: which keys are free depends on what else this Mac runs. The held
/// keys must match exactly, as for the Modifier Keys, and these are checked
/// first: holding them is a request to choose.
public enum AskWhere {
    public static let keysKey = "askWhere.keys"

    /// The keys that ask, or [] when it is off.
    public static func keys(in defaults: UserDefaults) -> ModifierKeys {
        (defaults.array(forKey: keysKey) as? [String]).flatMap { ModifierKeys(names: $0) } ?? []
    }

    public static func setKeys(_ keys: ModifierKeys, in defaults: UserDefaults) {
        if keys.isEmpty { defaults.removeObject(forKey: keysKey) } else { defaults.set(keys.names, forKey: keysKey) }
    }

    /// What the General page offers: two keys each, none with Control
    /// (`problem`). ⇧⌘ first: apps hand a ⇧⌘-click on a link on as a link,
    /// while some take ⌥-clicks for themselves (Slack marks a message unread).
    public static let presets: [ModifierKeys] = [
        [.shift, .command], [.option, .shift], [.option, .command],
    ]

    /// Whether a link that arrived with `held` keys asks where to go.
    public static func asks(held: ModifierKeys, keys: ModifierKeys) -> Bool { !keys.isEmpty && held == keys }

    /// Where a link clicked with `held` keys goes, for the link testers: with
    /// Ask Where's keys nothing opens until someone picks, so the reason says
    /// so and the decision is the panel's first choice. Like the panel, that
    /// is where the link goes without the keys, and only for http(s) links.
    public static func decide(_ raw: String, held: ModifierKeys, keys: ModifierKeys, router: Router) -> (decision: Decision, asks: Bool) {
        if asks(held: held, keys: keys) {
            let routed = router.decide(raw)
            if offers(routed) {
                return (Decision(action: routed.action, reason: "Holding \(held.symbols) asks where this link goes. Open, the first choice: \(routed.reason)",
                                 chosenBy: routed.chosenBy), true)
            }
        }
        return (router.decide(raw, modifiers: held), false)
    }

    /// Whether the panel shows for a link routed this way: only web links have a choice.
    public static func offers(_ routed: Decision) -> Bool {
        guard case .open(_, let argument) = routed.action else { return false }
        return ["http://", "https://"].contains(where: argument.lowercased().hasPrefix)
    }

    /// Modifier key rules `rules` gives these `keys` that it didn't have in
    /// `before`: Ask Where is checked first, so they would never open a link.
    /// Indexed like the list. Rules saved that way already are left alone.
    public static func clashes(in rules: [ModifierRule], since before: [ModifierRule] = [], keys: ModifierKeys) -> [Int: String] {
        guard !keys.isEmpty else { return [:] }
        var out: [Int: String] = [:]
        for (i, r) in rules.enumerated() where r.keys == keys && !before.contains(where: { $0.id == r.id && $0.keys == keys }) {
            out[i] = "Holding \(keys.symbols) already asks where a link goes (Ask Where). Choose other keys here, or for Ask Where."
        }
        return out
    }

    /// Why `keys` can't ask, or nil when they can. A single key is refused:
    /// Shift or Command alone is held for other reasons when a link is
    /// clicked (Command-click opens in the background in many apps).
    public static func problem(_ keys: ModifierKeys, modifierRules: [ModifierRule]) -> String? {
        if keys.isEmpty { return nil }
        if ModifierKeys.ordered.filter({ keys.contains($0.key) }).count < 2 {
            return "Use two keys or more: one key alone is held for other reasons when a link is clicked."
        }
        // On a Mac a Control-click is a right-click: the app shows its menu
        // and the link never opens, so it could never reach betterlink.
        if keys.contains(.control) {
            return "Leave out ⌃: a Control-click opens the app's menu instead of the link."
        }
        if modifierRules.contains(where: { $0.keys == keys }) {
            return "Holding \(keys.symbols) already opens links in a profile (Modifier Keys)."
        }
        return nil
    }

    /// One place the panel offers.
    public struct Choice: Equatable, Identifiable, Sendable {
        public enum Kind: Equatable, Sendable {
            /// Open where the link would have gone without the keys.
            case open
            /// Open in a Sidebar Profile's browser profile.
            case sidebarProfile(UUID)
            /// Save to this folder of that Sidebar Profile, then open in its browser profile.
            case folder(profile: UUID, folder: UUID)
        }

        public var kind: Kind
        /// "Open", "Work", "Reading › Later".
        public var title: String
        /// The Sidebar Profile a folder is in, for telling two alike apart.
        public var detail: String?
        /// The browser profile it opens in.
        public var opensIn: ProfileRef

        public var id: String {
            switch kind {
            case .open: "open"
            case .sidebarProfile(let p): "profile:\(p.uuidString)"
            case .folder(let p, let f): "folder:\(p.uuidString):\(f.uuidString)"
            }
        }
    }

    /// Everything the panel offers, in order: open where it would have gone,
    /// then each Sidebar Profile that opens somewhere else, then every folder
    /// of every Sidebar Profile, depth first.
    ///
    /// - Parameters:
    ///   - routed: where the link would have gone without the keys.
    ///   - has: whether this Mac has a browser profile (`Router.has`).
    ///
    /// A Sidebar Profile opens in the first browser profile linked to it that
    /// this Mac has; one linked to none opens where the link
    /// would have gone, so it adds no row of its own.
    public static func choices(library: SidebarLibrary, routed: ProfileRef, has: (ProfileRef) -> Bool) -> [Choice] {
        var out = [Choice(kind: .open, title: "Open", detail: nil, opensIn: routed)]
        var listed: Set<ProfileRef> = [routed]
        var folders: [Choice] = []
        for p in library.profiles {
            let opensIn = p.browserProfiles.first(where: has) ?? routed
            if listed.insert(opensIn).inserted {
                out.append(Choice(kind: .sidebarProfile(p.id), title: p.name, detail: nil, opensIn: opensIn))
            }
            for (id, label) in folderLabels(p.items, prefix: "") {
                folders.append(Choice(kind: .folder(profile: p.id, folder: id), title: label,
                                      detail: library.profiles.count > 1 ? p.name : nil, opensIn: opensIn))
            }
        }
        return out + folders
    }

    /// How the panel closed.
    public enum Outcome: Equatable, Sendable {
        /// A row was picked (Return or a click).
        case chose(Choice)
        /// Esc, or a click anywhere else: the person backed out.
        case cancelled
        /// Another link arrived, without a click, while it was showing; nobody
        /// answered for this one.
        case replaced
    }

    /// Where the link opens after the panel closed, or nil when it doesn't
    /// open at all. Backing out is a choice too: the link isn't opened.
    /// A link nobody answered for, because another one came, opens where it
    /// was going, so it isn't lost.
    public static func opensIn(_ outcome: Outcome, routed: ProfileRef) -> ProfileRef? {
        switch outcome {
        case .chose(let c): c.kind == .open ? routed : c.opensIn
        case .cancelled: nil
        case .replaced: routed
        }
    }

    /// Every folder in `items`, depth first, as "Parent › Child".
    static func folderLabels(_ items: [SidebarItem], prefix: String) -> [(UUID, String)] {
        items.flatMap { item -> [(UUID, String)] in
            guard case .folder(let f) = item else { return [] }
            let label = prefix + f.name
            return [(f.id, label)] + folderLabels(f.items, prefix: label + " › ")
        }
    }

    /// The choices whose title or Sidebar Profile contain every word typed,
    /// ignoring case and accents. "Open" always stays first, so Return
    /// with nothing better typed still opens the link.
    public static func filter(_ choices: [Choice], _ text: String) -> [Choice] {
        let words = text.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty else { return choices }
        return choices.filter { c in
            if c.kind == .open { return true }
            let hay = c.title + " " + (c.detail ?? "")
            return words.allSatisfy { hay.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
        }
    }

    /// The link a folder choice saves: titled by the page's host, as a link
    /// dropped in from another app is when it has no title (`DroppedLink`).
    public static func savedLink(for address: String) -> SavedLink {
        SavedLink(title: URLComponents(string: address)?.host ?? address, url: address)
    }
}
