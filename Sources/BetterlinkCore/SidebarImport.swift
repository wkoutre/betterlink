import Foundation

/// Favorites and folders read from another browser, ready to become a Sidebar
/// Profile or a folder in one.
public struct ImportedSidebar: Equatable, Sendable {
    /// The Arc Space's name, or the kind of bookmarks ("Bookmarks").
    public var name: String
    public var favorites: [SavedLink]
    public var items: [SidebarItem]
    /// Where it came from, to know it when it is imported again: "arc:" and
    /// the Arc Space's id. Nil for bookmarks.
    public var source: String?
    /// What came over only in part, or not at all, for the result text.
    public var notes = ImportNotes()
    /// The Arc Space's color, as the new Sidebar Profile's theme.
    public var theme: SidebarTheme?

    public init(name: String, favorites: [SavedLink] = [], items: [SidebarItem] = [], source: String? = nil) {
        self.name = name; self.favorites = favorites; self.items = items; self.source = source
    }

    /// Every link it brings, Favorites included.
    public var linkCount: Int { favorites.count + SidebarProfile.links(in: items).count }
    public var isEmpty: Bool { linkCount == 0 }
}

/// What an import brought over in part or left out, so its result can say so.
public struct ImportNotes: Equatable, Sendable {
    /// Arc split views, saved as their tabs one after another.
    public var splitViews = 0
    /// Items with no web address: Arc's easels, notes and pages; a browser's
    /// bookmarklets, files and its own pages.
    public var skipped = 0
    /// Unpinned (Today) tabs, saved in a closed folder of their own.
    public var today = 0
    /// Links past `SidebarImport.limit`.
    public var overLimit = 0

    public init(splitViews: Int = 0, skipped: Int = 0, today: Int = 0, overLimit: Int = 0) {
        self.splitViews = splitViews; self.skipped = skipped; self.today = today; self.overLimit = overLimit
    }

    /// What to say of a bookmarks file's entries without a web address; nil for none.
    public var notWeb: String? {
        skipped == 0 ? nil : "\(skipped) \(skipped == 1 ? "bookmark" : "bookmarks") without a web address (bookmarklets, files, browser pages) stayed behind."
    }

    /// What to say of the links past the limit; nil for none.
    public var pastLimit: String? {
        overLimit == 0 ? nil : "One import brings \(SidebarImport.limit) links at most, so the last \(overLimit) stayed behind."
    }

    public static func + (a: Self, b: Self) -> Self {
        Self(splitViews: a.splitViews + b.splitViews, skipped: a.skipped + b.skipped, today: a.today + b.today,
             overLimit: a.overLimit + b.overLimit)
    }
}

public enum SidebarImportError: Error, Equatable, CustomStringConvertible {
    case notArc
    case notBookmarks

    public var description: String {
        switch self {
        case .notArc: "This isn't Arc's sidebar file (StorableSidebar.json), or Arc changed its format."
        case .notBookmarks: "This isn't a browser's Bookmarks file."
        }
    }
}

/// Reads what people already built elsewhere: Arc's sidebar (Favorites and
/// pinned tabs with their folders, one import per Space), a Chromium
/// browser's bookmarks, and a bookmarks.html export from any browser.
/// Everything is read from a file the person has on their Mac; nothing is
/// fetched. Only web addresses are kept.
public enum SidebarImport {
    /// The most links one import brings in: more than anyone pins, and it
    /// keeps a huge or hostile file from swelling sidebar.json.
    /// What is past it is counted, for the result to say so.
    public static let limit = 5000

    /// The most folders inside each other an import makes. Links deeper than
    /// that go into the last folder kept.
    static let depth = 32

    // MARK: - Arc

    /// The folder a Space's unpinned (Today) tabs come in, closed, at the end.
    public static let todayFolder = "Today in Arc"

    /// Arc's `~/Library/Application Support/Arc/StorableSidebar.json`: one
    /// import per Space, with the Space's pinned tabs and folders, its Today
    /// tabs in a closed folder at the end, and the Favorites of the Space's
    /// profile.
    ///
    /// Arc doesn't document the file. It is Swift's own encoding: dictionaries
    /// are flat `key, value, key, value` arrays and enum cases are one-key
    /// objects, so everything here is found by label, never by position.
    public static func arc(_ data: Data) throws -> [ImportedSidebar] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let containers = (root["sidebar"] as? [String: Any])?["containers"] as? [Any],
              let main = mainContainer(containers) else { throw SidebarImportError.notArc }

        var items: [String: [String: Any]] = [:]
        for case let item as [String: Any] in main["items"] as? [Any] ?? [] {
            if let id = item["id"] as? String { items[id] = item }
        }
        var budget = limit

        // Favorites belong to a browser profile, which several Spaces can share.
        var favoritesByProfile: [(profile: String, links: [SavedLink])] = []
        var ignored = ImportNotes()
        for (label, id) in pairs(main["topAppsContainerIDs"] as? [Any] ?? []) {
            guard let id = id as? String else { continue }
            let links = SidebarProfile.links(in: arcChildren(of: id, items, &budget, &ignored, seen: []))
            favoritesByProfile.append((profileKey(label), links))
        }

        var out: [ImportedSidebar] = []
        var n = 0
        for case let space as [String: Any] in main["spaces"] as? [Any] ?? [] {
            n += 1
            let title = (space["title"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "Space \(n)"
            var notes = ImportNotes()
            var tree = container(space, "pinned").map { arcChildren(of: $0, items, &budget, &notes, seen: []) } ?? []
            var todayNotes = ImportNotes()
            let today = container(space, "unpinned").map { arcChildren(of: $0, items, &budget, &todayNotes, seen: []) } ?? []
            notes = notes + todayNotes
            notes.today = SidebarProfile.links(in: today).count
            if !today.isEmpty { tree.append(.folder(SidebarFolder(name: todayFolder, expanded: false, items: today))) }
            let key = profileKey(space["profile"])
            let favs = favoritesByProfile.first { $0.profile == key }?.links ?? []
            // Fresh ids: the same Favorites can land in several Sidebar Profiles.
            var imp = ImportedSidebar(name: title, favorites: favs.map { SavedLink(title: $0.title, url: $0.url) }, items: tree,
                                      source: (space["id"] as? String).map { "arc:" + $0 })
            imp.notes = notes
            imp.theme = spaceColor(space).map { SidebarTheme(color: .custom($0)) }
            out.append(imp)
        }
        guard !out.isEmpty else { throw SidebarImportError.notArc }
        // The Favorites' own, once: several Spaces can share them.
        out[0].notes = out[0].notes + ignored
        return out
    }

    /// Whether `data` is Arc's sidebar file, by its shape, not its name: a
    /// copy saved under another name is still Arc's.
    public static func isArc(_ data: Data) -> Bool {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return false }
        return (root["sidebar"] as? [String: Any])?["containers"] is [Any]
    }

    /// The data object after the `{"global": {}}` marker. Little Arc and
    /// standalone windows have their own pairs, in any order.
    private static func mainContainer(_ containers: [Any]) -> [String: Any]? {
        for (i, c) in containers.enumerated() {
            guard let marker = c as? [String: Any], marker["global"] != nil, i + 1 < containers.count else { continue }
            if let next = containers[i + 1] as? [String: Any], next["items"] != nil { return next }
        }
        // An older or newer file with no marker: the one object holding both.
        return containers.compactMap { $0 as? [String: Any] }.first { $0["items"] != nil && $0["spaces"] != nil }
    }

    /// `[label, value, label, value]` as pairs.
    private static func pairs(_ flat: [Any]) -> [(Any, Any)] {
        stride(from: 0, to: flat.count - 1, by: 2).map { (flat[$0], flat[$0 + 1]) }
    }

    /// A Space's "pinned" or "unpinned" container: the id after that label,
    /// in the plain list or the enum-labelled one (Arc writes them in either order).
    private static func container(_ space: [String: Any], _ kind: String) -> String? {
        for (label, id) in pairs(space["containerIDs"] as? [Any] ?? []) + pairs(space["newContainerIDs"] as? [Any] ?? []) {
            let matches = (label as? String) == kind || (label as? [String: Any])?[kind] != nil
            if matches, let id = id as? String { return id }
        }
        return nil
    }

    /// A Space's color as 0xRRGGBB: the one color Arc blends its window
    /// background from (`customInfo.windowTheme.background.single`), or nil
    /// for a Space without a theme.
    static func spaceColor(_ space: [String: Any]) -> UInt32? {
        func dig(_ v: Any?, _ path: [String]) -> Any? {
            path.reduce(v) { ($0 as? [String: Any])?[$1] }
        }
        let base = dig(space, ["customInfo", "windowTheme", "background", "single", "_0", "style", "color", "_0"])
        guard let c = dig(base, ["blendedSingleColor", "_0", "color"]) as? [String: Any] ?? dig(base, ["singleColor", "_0"]) as? [String: Any],
              let r = (c["red"] as? NSNumber)?.doubleValue, let g = (c["green"] as? NSNumber)?.doubleValue,
              let b = (c["blue"] as? NSNumber)?.doubleValue else { return nil }
        func byte(_ x: Double) -> UInt32 { UInt32((min(max(x, 0), 1) * 255).rounded()) }
        return byte(r) << 16 | byte(g) << 8 | byte(b)
    }

    /// A folder's icon in Arc: an emoji, or one of Arc's own icon names that
    /// has a built-in symbol like it. Other names keep the folder glyph.
    static func folderIcon(_ list: [String: Any]) -> FolderIcon? {
        guard let icon = (list["customInfo"] as? [String: Any])?["iconType"] as? [String: Any] else { return nil }
        if let e = icon["emoji_v2"] as? String, !e.isEmpty { return .emoji(e) }
        if let n = (icon["emoji"] as? NSNumber)?.uint32Value, let u = Unicode.Scalar(n) { return .emoji(String(Character(u))) }
        let symbols = ["bulb": "lightbulb", "code": "chevron.left.forwardslash.chevron.right", "video": "video",
                       "star": "star", "heart": "heart", "book": "book", "bookmark": "bookmark", "folder": "folder",
                       "briefcase": "briefcase", "house": "house", "music": "music.note", "cart": "cart", "flag": "flag",
                       "globe": "globe", "camera": "camera", "calendar": "calendar", "pencil": "pencil"]
        return (icon["icon"] as? String).flatMap { symbols[$0] }.map { .symbol($0) }
    }

    /// "Default", or a custom profile's folder: what ties a Space to its Favorites.
    private static func profileKey(_ value: Any?) -> String {
        guard let d = value as? [String: Any] else { return "Default" }
        if let custom = (d["custom"] as? [String: Any])?["_0"] as? [String: Any],
           let dir = custom["directoryBasename"] as? String { return dir }
        return "Default"
    }

    private static func arcChildren(of id: String, _ items: [String: [String: Any]], _ budget: inout Int,
                                    _ notes: inout ImportNotes, seen: Set<String>) -> [SidebarItem] {
        guard let parent = items[id], !seen.contains(id) else { return [] }
        let seen = seen.union([id])
        var out: [SidebarItem] = []
        for case let child as String in parent["childrenIds"] as? [Any] ?? [] {
            // A file that lists a folder inside itself must not loop.
            guard !seen.contains(child), let item = items[child], let data = item["data"] as? [String: Any] else { continue }
            let title = (item["title"] as? String) ?? ""
            if let tab = data["tab"] as? [String: Any] {
                guard let url = tab["savedURL"] as? String, isWeb(url) else { notes.skipped += 1; continue }
                guard budget > 0 else { notes.overLimit += 1; continue }
                let name = !title.isEmpty ? title : ((tab["savedTitle"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? url)
                out.append(.link(SavedLink(title: name, url: url)))
                budget -= 1
            } else if let list = data["list"] as? [String: Any] {
                let inner = arcChildren(of: child, items, &budget, &notes, seen: seen)
                var folder = SidebarFolder(name: title.isEmpty ? "Folder" : title, expanded: false, items: inner)
                folder.icon = folderIcon(list)
                out.append(.folder(folder))
            } else if data["splitView"] != nil {
                // A split view is its tabs, side by side: keep the tabs.
                notes.splitViews += 1
                out += arcChildren(of: child, items, &budget, &notes, seen: seen)
            } else if data["itemContainer"] == nil {
                // Easels, notes and Arc's own pages have no address to save.
                notes.skipped += 1
            }
        }
        return out
    }

    // MARK: - Arc's export

    /// Whether `text` is the "Arc Data Export.md" Arc writes from Settings ›
    /// Advanced › Export Data: a Space's name as the first heading, and a
    /// Favorites section under it.
    public static func isArcExport(_ text: String) -> Bool {
        let lines = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard let first = lines.first, first.hasPrefix("# ") else { return false }
        return lines.contains("## Favorites")
    }

    /// Arc's "Arc Data Export.md", for someone who has only that file (Arc
    /// removed, or exported on another Mac or on Windows). One import per
    /// Space (`# Name`). Its `## Favorites` list holds the Favorites and the
    /// pinned tabs not in a folder, which the file doesn't tell apart, so all
    /// of them become Favorites. Every other heading is a folder, one level
    /// deeper per `#`. Lines are bare addresses (`- https://…`) with no
    /// titles, so each link is named by its site. Reading Arc's own sidebar
    /// file (`arc(_:)`) keeps more: titles, and pinned tabs apart from Favorites.
    public static func arcExport(_ text: String) -> [ImportedSidebar] {
        var out: [ImportedSidebar] = []
        var budget = limit
        // The folders open at each depth under the current Space; nil is its top level.
        var space: ImportedSidebar?
        var inFavorites = false
        var stack: [(depth: Int, folder: SidebarFolder)] = []

        func closeFolders(to depth: Int) {
            while let last = stack.last, last.depth >= depth {
                stack.removeLast()
                let item = SidebarItem.folder(last.folder)
                if stack.isEmpty { space?.items.append(item) } else { stack[stack.count - 1].folder.items.append(item) }
            }
        }
        func closeSpace() {
            closeFolders(to: 0)
            if let s = space { out.append(s) }
            space = nil
        }

        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("#") {
                let level = line.prefix { $0 == "#" }.count
                let name = line.dropFirst(level).trimmingCharacters(in: .whitespaces)
                guard level <= 6, line.dropFirst(level).first == " " || name.isEmpty else { continue }
                if level == 1 {
                    closeSpace()
                    space = ImportedSidebar(name: name.isEmpty ? "Space \(out.count + 1)" : name)
                    inFavorites = false
                    continue
                }
                guard space != nil else { continue }
                closeFolders(to: level)
                if level == 2 && name == "Favorites" && stack.isEmpty && (space?.items.isEmpty ?? true) {
                    inFavorites = true
                    continue
                }
                inFavorites = false
                stack.append((level, SidebarFolder(name: name.isEmpty ? "Folder" : name, expanded: false)))
            } else if line.hasPrefix("- ") || line.hasPrefix("* ") {
                guard space != nil else { continue }
                let address = String(line.dropFirst(2)).trimmingCharacters(in: .whitespaces)
                guard isWeb(address), URLComponents(string: address)?.host != nil else { space?.notes.skipped += 1; continue }
                guard budget > 0 else { space?.notes.overLimit += 1; continue }
                budget -= 1
                let link = SavedLink(title: URLComponents(string: address)?.host ?? address, url: address)
                if inFavorites { space?.favorites.append(link) }
                else if stack.isEmpty { space?.items.append(.link(link)) }
                else { stack[stack.count - 1].folder.items.append(.link(link)) }
            }
        }
        closeSpace()
        return out
    }

    // MARK: - Chromium bookmarks

    /// A Chromium profile's `Bookmarks` file (Chrome, Brave, Edge, Dia, Arc):
    /// the bookmarks bar at the top level, then "Other Bookmarks" and
    /// "Mobile Bookmarks" as folders when they hold anything.
    public static func chromiumBookmarks(_ data: Data) throws -> ImportedSidebar {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let roots = root["roots"] as? [String: Any] else { throw SidebarImportError.notBookmarks }
        var budget = limit, notes = ImportNotes()
        var items = chromiumChildren(roots["bookmark_bar"], &budget, &notes, depth: 0)
        for (key, name) in [("other", "Other Bookmarks"), ("synced", "Mobile Bookmarks")] {
            let inner = chromiumChildren(roots[key], &budget, &notes, depth: 0)
            if !inner.isEmpty { items.append(.folder(SidebarFolder(name: name, expanded: false, items: inner))) }
        }
        var out = ImportedSidebar(name: "Bookmarks", items: items)
        out.notes = notes
        return out
    }

    private static func chromiumChildren(_ node: Any?, _ budget: inout Int, _ notes: inout ImportNotes, depth: Int) -> [SidebarItem] {
        guard let children = (node as? [String: Any])?["children"] as? [Any] else { return [] }
        var out: [SidebarItem] = []
        for case let c as [String: Any] in children {
            let name = (c["name"] as? String) ?? ""
            if c["type"] as? String == "folder" {
                let inner = chromiumChildren(c, &budget, &notes, depth: depth + 1)
                if depth + 1 >= Self.depth { out += inner; continue }
                out.append(.folder(SidebarFolder(name: name.isEmpty ? "Folder" : name, expanded: false, items: inner)))
            } else if let url = c["url"] as? String {
                guard isWeb(url) else { notes.skipped += 1; continue }
                guard budget > 0 else { notes.overLimit += 1; continue }
                out.append(.link(SavedLink(title: name.isEmpty ? url : name, url: url)))
                budget -= 1
            }
        }
        return out
    }

    // MARK: - bookmarks.html

    /// A bookmarks.html export (the "Netscape bookmark file" every browser
    /// writes): folders are `<H3>` followed by a `<DL>` list, links are `<A HREF>`.
    /// An inline `ICON="data:…"` becomes the link's icon.
    public static func bookmarksHTML(_ text: String) -> ImportedSidebar {
        // One pass over the four tags that matter, in document order.
        // A quoted value may hold a ">" (a bookmarklet's `=>`), which doesn't end its tag.
        let pattern = #"<H3[^>]*>(.*?)</H3>|<A\s((?:"[^"]*"|[^">]+)*+)>(.*?)</A>|<DL[^>]*>|</DL>"#
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .dotMatchesLineSeparators]) else {
            return ImportedSidebar(name: "Bookmarks")
        }
        let ns = text as NSString
        var budget = limit, notes = ImportNotes()
        // The open lists, innermost last. A folder's name waits for its <DL>.
        var stack: [(name: String?, items: [SidebarItem])] = [(nil, [])]
        // Lists open past `depth`: their links go into the last one kept.
        var deeper = 0
        var pendingFolder: String?
        func close() {
            if deeper > 0 { deeper -= 1; return }
            guard stack.count > 1 else { return }
            let done = stack.removeLast()
            if let name = done.name {
                stack[stack.count - 1].items.append(.folder(SidebarFolder(name: name, expanded: false, items: done.items)))
            } else {
                stack[stack.count - 1].items += done.items
            }
        }
        for m in re.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            let whole = ns.substring(with: m.range).uppercased()
            if m.range(at: 1).location != NSNotFound {
                let name = unescape(stripTags(ns.substring(with: m.range(at: 1))))
                pendingFolder = name.isEmpty ? "Folder" : name
            } else if m.range(at: 2).location != NSNotFound {
                let attrs = ns.substring(with: m.range(at: 2))
                guard let url = attribute("HREF", in: attrs).map(unescape) else { continue }
                guard isWeb(url) else { notes.skipped += 1; continue }
                guard budget > 0 else { notes.overLimit += 1; continue }
                let title = unescape(stripTags(ns.substring(with: m.range(at: 3))))
                let icon = attribute("ICON", in: attrs).flatMap { $0.hasPrefix("data:image/") && $0.count < 64 * 1024 ? $0 : nil }
                stack[stack.count - 1].items.append(.link(SavedLink(title: title.isEmpty ? url : title, url: url, icon: icon)))
                budget -= 1
            } else if whole.hasPrefix("<DL") {
                if stack.count > depth { deeper += 1 } else { stack.append((pendingFolder, [])) }
                pendingFolder = nil
            } else {
                close()
            }
        }
        deeper = 0
        while stack.count > 1 { close() }
        var out = ImportedSidebar(name: "Bookmarks", items: stack[0].items)
        out.notes = notes
        return out
    }

    private static func attribute(_ name: String, in attrs: String) -> String? {
        guard let re = try? NSRegularExpression(pattern: "(?:^|\\s)\(name)\\s*=\\s*\"([^\"]*)\"", options: .caseInsensitive) else { return nil }
        let ns = attrs as NSString
        guard let m = re.firstMatch(in: attrs, range: NSRange(location: 0, length: ns.length)) else { return nil }
        return ns.substring(with: m.range(at: 1))
    }

    private static func stripTags(_ s: String) -> String {
        s.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The few character references bookmark files use.
    static func unescape(_ s: String) -> String {
        guard s.contains("&") else { return s }
        var out = s
        for (a, b) in [("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'"), ("&apos;", "'"), ("&nbsp;", " ")] {
            out = out.replacingOccurrences(of: a, with: b)
        }
        if let re = try? NSRegularExpression(pattern: "&#(x[0-9a-fA-F]{1,6}|[0-9]{1,7});") {
            let ns = out as NSString
            for m in re.matches(in: out, range: NSRange(location: 0, length: ns.length)).reversed() {
                let code = ns.substring(with: m.range(at: 1))
                let value = code.hasPrefix("x") ? UInt32(code.dropFirst(), radix: 16) : UInt32(code)
                if let value, let scalar = Unicode.Scalar(value) {
                    out = (out as NSString).replacingCharacters(in: m.range, with: String(Character(scalar)))
                }
            }
        }
        return out.replacingOccurrences(of: "&amp;", with: "&")
    }

    /// Only pages on the web: no chrome://, javascript:, file: or arc:// entries.
    static func isWeb(_ url: String) -> Bool {
        let u = url.lowercased()
        return u.hasPrefix("https://") || u.hasPrefix("http://")
    }
}

extension SidebarProfile {
    /// Brings an import into this Sidebar Profile. Its Favorites join the
    /// Favorites (an address already there is skipped); those past
    /// `maxFavorites` come first among its links instead. Its folders and links
    /// go into a new closed folder named `folder`, or straight to the end of
    /// the top level when `folder` is nil.
    public mutating func add(_ imported: ImportedSidebar, inFolder folder: String?) {
        let brought = addFavorites(imported.favorites).map { SidebarItem.link($0) } + imported.items
        guard !brought.isEmpty else { return }
        if let folder {
            items.append(.folder(SidebarFolder(name: folder, expanded: false, items: brought)))
        } else {
            items += brought
        }
    }
}

extension SidebarLibrary {
    /// True while the library is still the untouched starter: one profile with
    /// nothing saved.
    public var isUntouched: Bool {
        profiles.count == 1 && profiles[0].favorites.isEmpty && profiles[0].items.isEmpty
    }

    /// The Sidebar Profiles an earlier import of the same Arc Spaces made, in
    /// the imports' order: what `addProfiles(_:replacing: true)` replaces.
    public func importedBefore(_ imported: [ImportedSidebar]) -> [SidebarProfile] {
        imported.compactMap { imp in imp.source.flatMap { s in profiles.first { $0.source == s } } }
    }

    /// Makes each import a Sidebar Profile of its own (an Arc Space becomes a
    /// Sidebar Profile). Empty ones are skipped; a name already in use
    /// (`nameProblem`) gets a number. An untouched starter library is replaced instead of kept as an
    /// empty first profile, keeping its browser-profile links.
    ///
    /// With `replacing`, a Space imported before refills the Sidebar Profile
    /// that import made (its Favorites and folders become the Space's again)
    /// and keeps its name, browser profiles and theme; without, it is added
    /// beside it as "Work 2". A new one takes the Space's color as its theme. Returns the ids of the profiles made or refilled.
    @discardableResult
    public mutating func addProfiles(_ imported: [ImportedSidebar], replacing: Bool = false) -> [UUID] {
        let fresh = imported.filter { !$0.isEmpty }
        guard !fresh.isEmpty else { return [] }
        let starter = isUntouched ? profiles.first : nil
        if starter != nil { profiles = [] }
        var made: [UUID] = []
        for imp in fresh {
            if replacing, let s = imp.source, let i = profiles.firstIndex(where: { $0.source == s }) {
                profiles[i].favorites = []
                let left = profiles[i].addFavorites(imp.favorites)
                profiles[i].items = left.map { .link($0) } + imp.items
                made.append(profiles[i].id)
                continue
            }
            let base = imp.name.trimmingCharacters(in: .whitespacesAndNewlines)
            var name = base.isEmpty ? "Imported" : base, n = 2
            while nameProblem(name) != nil { name = "\(base.isEmpty ? "Imported" : base) \(n)"; n += 1 }
            var p = SidebarProfile(name: name, favorites: [], items: imp.items, theme: imp.theme)
            // Past `maxFavorites`, the rest of a Space's pinned tabs lead its list.
            p.items = p.addFavorites(imp.favorites).map { .link($0) } + p.items
            // A copy beside an earlier import is a snapshot: Replace refills
            // the original, never a copy.
            if !profiles.contains(where: { $0.source != nil && $0.source == imp.source }) { p.source = imp.source }
            // The first takes the starter's place for the browser profiles it showed for.
            if made.isEmpty, let starter { p.browserProfiles = starter.browserProfiles }
            profiles.append(p)
            made.append(p.id)
        }
        return made
    }

    /// Browser profiles to show the imported Sidebar Profiles `ids` for: one
    /// whose name is the Sidebar Profile's ("Work" for Chrome · Work, ignoring
    /// case and accents), for each one not yet shown for any browser profile,
    /// and only browser profiles no Sidebar Profile shows yet. What betterlink
    /// asks once after an import; `browserProfiles` is this Mac's, with names.
    public func suggestedLinks(for ids: [UUID], browserProfiles: [(ref: ProfileRef, name: String)]) -> [(profile: UUID, ref: ProfileRef)] {
        func fold(_ s: String) -> String {
            s.trimmingCharacters(in: .whitespacesAndNewlines).folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        }
        var taken = Set(profiles.flatMap(\.browserProfiles))
        var out: [(UUID, ProfileRef)] = []
        for id in ids {
            guard let p = profiles.first(where: { $0.id == id }), p.browserProfiles.isEmpty else { continue }
            guard let match = browserProfiles.first(where: { !taken.contains($0.ref) && fold($0.name) == fold(p.name) }) else { continue }
            taken.insert(match.ref)
            out.append((id, match.ref))
        }
        return out
    }
}
