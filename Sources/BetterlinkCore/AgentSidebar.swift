import Foundation

// The sidebar's saved things as agent commands: Sidebar Profiles, Favorites,
// folders and saved links, which browser profile shows which Sidebar
// Profile, and imports. Everything the sidebar's menus and drags change in
// sidebar.json, through SidebarStore's lock, so the app (which watches the
// file) and an agent never lose each other's changes.
//
// A Sidebar Profile is named by its id or its name (`profile`); left out, it
// is the only one there is. A favorite, folder or saved link is named by its
// id, or by the start of its id when that start is unique (`id`). Positions
// count from 1. A folder's icon is an emoji or a built-in symbol's name.
// Move and remove take several at once (`ids`), and a new folder can take
// things with it (`with`): what the sidebar does for several picked rows.
extension Agent {
    static let sidebarCommands: [String] = [
        "sidebar.list",
        "sidebar.profiles.add", "sidebar.profiles.rename", "sidebar.profiles.remove",
        "sidebar.profiles.assign", "sidebar.profiles.unassign", "sidebar.profiles.theme",
        "sidebar.folders.add", "sidebar.folders.icon", "sidebar.folders.color", "sidebar.links.add",
        "sidebar.items.update", "sidebar.items.move", "sidebar.items.remove", "sidebar.items.expand",
        "sidebar.import",
    ]

    static func sidebarRun(_ command: String, _ input: [String: Any], _ env: AgentEnvironment) throws -> AgentResponse? {
        switch command {
        case "sidebar.list":
            // With no sidebar.json yet, save the starter first: unsaved, it
            // gets a new id in every process, so a listed id wouldn't work
            // in the next command.
            let store = SidebarStore(folder: env.folder)
            // A file with no profiles loads as the starter too, unsaved.
            let saved = FileManager.default.contents(atPath: store.file.path).flatMap { try? JSONDecoder().decode(SidebarLibrary.self, from: $0) }
            let lib = (saved?.profiles.isEmpty ?? true) ? try store.update { _ in } : try store.load()
            return .success(lib.profiles.map(describeProfile))
        case "sidebar.profiles.add": return try profilesAddSidebar(input, env)
        case "sidebar.profiles.rename": return try edit(input, env) { lib, p in
            guard let name = try name(input, "name") else { throw fail("Give name: the new name.") }
            if let problem = lib.nameProblem(name, except: p) { throw fail(problem) }
            lib.update(p) { $0.name = name }
        }
        case "sidebar.profiles.remove": return try profilesRemoveSidebar(input, env)
        case "sidebar.profiles.assign": return try assign(input, env)
        case "sidebar.profiles.unassign": return try unassign(input, env)
        case "sidebar.profiles.theme": return try profilesTheme(input, env)
        case "sidebar.folders.add": return try foldersAdd(input, env)
        case "sidebar.folders.icon": return try foldersIcon(input, env)
        case "sidebar.folders.color": return try foldersColor(input, env)
        case "sidebar.links.add": return try linksAdd(input, env)
        case "sidebar.items.update": return try itemsUpdate(input, env)
        case "sidebar.items.move": return try itemsMove(input, env)
        case "sidebar.items.remove": return try itemsRemove(input, env)
        case "sidebar.items.expand": return try itemsExpand(input, env)
        case "sidebar.import": return try importSidebar(input, env)
        default: return nil
        }
    }

    // MARK: Tabs a close spares

    /// The tabs Close Other Tabs and Close Tabs Below leave open: any tab at a
    /// saved link's address in any Sidebar Profile (the sidebar's menu spares
    /// the tabs its saved links claim, LinkResolution), and any tab at an
    /// address the app remembers a saved link holding (HoldLedger.remembered:
    /// profile key -> link id -> addresses). Sparing too much is safe;
    /// closing a held tab is not.
    public static func sparedTabs(_ tabs: [(id: Int, url: String)], library: SidebarLibrary,
                                  remembered: [String: [String: [String]]]) -> Set<Int> {
        var keys = Set(library.profiles.flatMap { $0.allLinks.map { SavedLink.key($0.url) } })
        for byLink in remembered.values { for addresses in byLink.values { for a in addresses { keys.insert(SavedLink.key(a)) } } }
        return Set(tabs.filter { !$0.url.isEmpty && keys.contains(SavedLink.key($0.url)) }.map(\.id))
    }

    // MARK: Reading

    static func describeProfile(_ p: SidebarProfile) -> [String: Any] {
        [
            "id": p.id.uuidString,
            "name": p.name,
            "browserProfiles": p.browserProfiles.map { r -> [String: Any] in
                var out: [String: Any] = ["browser": r.browser, "profile": r.profileDirectory]
                if let space = r.spaceName { out["space"] = space }
                return out
            },
            "favorites": p.favorites.map(describeLink),
            "items": p.items.map(describeItem),
            "theme": describeTheme(p.look),
        ]
    }

    /// {"color": "browser" | "none" | "#RRGGBB", "opacity": 0 to 100, "blur": true}.
    /// With a color of its own, also the lowest opacity that keeps its text readable.
    static func describeTheme(_ t: SidebarTheme) -> [String: Any] {
        var out: [String: Any] = ["color": t.colorWord, "opacity": Int((t.opacity * 100).rounded()), "blur": t.blur]
        if case .custom(let c) = t.color { out["lowestOpacity"] = Int((SidebarPalette.lowestOpacity(profileColor: c, blurred: t.blur) * 100).rounded()) }
        return out
    }

    static func describeLink(_ l: SavedLink) -> [String: Any] {
        var out: [String: Any] = ["id": l.id.uuidString, "kind": "link", "title": l.title, "url": l.url]
        // The icon you chose for it, in place of its site's.
        if let mark = l.mark { out["icon"] = describeIcon(mark) }
        return out
    }

    static func describeItem(_ item: SidebarItem) -> [String: Any] {
        switch item {
        case .link(let l): return describeLink(l)
        case .folder(let f):
            var out: [String: Any] = ["id": f.id.uuidString, "kind": "folder", "name": f.name, "expanded": f.expanded,
                                      "items": f.items.map(describeItem)]
            if let icon = f.icon { out["icon"] = describeIcon(icon) }
            if let color = f.color { out["color"] = color }
            return out
        }
    }

    /// {"emoji": "🚀"} or {"symbol": "star.fill"}; a kind this betterlink
    /// doesn't know (a newer one wrote it) as {"other": its raw string}.
    static func describeIcon(_ icon: FolderIcon) -> [String: String] {
        switch icon {
        case .emoji(let e): return ["emoji": e]
        case .symbol(let s): return ["symbol": s]
        case .unknown(let raw): return ["other": raw]
        }
    }

    // MARK: Finding things

    static func nonEmpty(_ input: [String: Any], _ key: String) throws -> String? {
        guard let s = try string(input, key) else { return nil }
        guard !s.isEmpty else { throw fail("\(key) can't be empty.") }
        return s
    }

    /// A name for something in the sidebar, without the spaces and line
    /// breaks around it: one of only those would show as nothing.
    static func name(_ input: [String: Any], _ key: String) throws -> String? {
        guard let s = try nonEmpty(input, key)?.trimmingCharacters(in: .whitespacesAndNewlines) else { return nil }
        guard !s.isEmpty else { throw fail("\(key) can't be empty.") }
        return s
    }

    /// The Sidebar Profile `input.profile` names: an id, a name (any case), or
    /// nothing when there is only one.
    static func sidebarProfile(_ input: [String: Any], _ lib: SidebarLibrary) throws -> SidebarProfile {
        let names = lib.profiles.map { "\"\($0.name)\"" }.joined(separator: ", ")
        guard let key = try nonEmpty(input, "profile") else {
            if lib.profiles.count == 1 { return lib.profiles[0] }
            throw fail("Give profile: which Sidebar Profile (\(names)).")
        }
        if let u = UUID(uuidString: key), let p = lib.profiles.first(where: { $0.id == u }) { return p }
        let byName = lib.profiles.filter { $0.name.trimmingCharacters(in: .whitespaces).lowercased() == key.lowercased() }
        if byName.count == 1 { return byName[0] }
        if byName.count > 1 { throw fail("More than one Sidebar Profile is called \"\(key)\": give its id (sidebar list).") }
        throw fail("No Sidebar Profile \"\(key)\". There are: \(names).")
    }

    /// Every id in a Sidebar Profile: its Favorites, folders and saved links.
    static func allIDs(_ p: SidebarProfile) -> [UUID] {
        func walk(_ items: [SidebarItem]) -> [UUID] {
            items.flatMap { item -> [UUID] in
                if case .folder(let f) = item { return [f.id] + walk(f.items) }
                return [item.id]
            }
        }
        return p.favorites.map(\.id) + walk(p.items)
    }

    /// The favorite, folder or saved link `input[key]` names: its id, or a
    /// start of its id at least 4 characters long that only it has.
    static func itemID(_ input: [String: Any], _ key: String, in p: SidebarProfile) throws -> UUID? {
        guard let s = try nonEmpty(input, key) else { return nil }
        let ids = allIDs(p)
        if let u = UUID(uuidString: s) {
            guard ids.contains(u) else { throw fail("\(key): nothing with id \(s) in \"\(p.name)\".") }
            return u
        }
        guard s.count >= 4 else { throw fail("\(key): give an id, or at least its first 4 characters.") }
        let hits = ids.filter { $0.uuidString.lowercased().hasPrefix(s.lowercased()) }
        if hits.count == 1 { return hits[0] }
        throw fail(hits.isEmpty ? "\(key): nothing in \"\(p.name)\" has an id starting \(s)." : "\(key): more than one id starts \(s); give more of it.")
    }

    /// The favorites, folders and saved links `input` names: several under
    /// `list` (ids, or starts of ids) and one under `one`, each once, in the
    /// order given.
    static func itemIDs(_ input: [String: Any], list: String = "ids", one: String? = "id", in p: SidebarProfile) throws -> [UUID] {
        var out: [UUID] = []
        if let v = input[list], !(v is NSNull) {
            guard let items = v as? [Any], !items.isEmpty else { throw fail("\(list) must be a list of ids (sidebar list).") }
            for item in items {
                guard let id = try itemID([list: item], list, in: p) else { throw fail("\(list) must be a list of ids (sidebar list).") }
                out.append(id)
            }
        }
        if let one, let id = try itemID(input, one, in: p) { out.append(id) }
        var seen = Set<UUID>()
        return out.filter { seen.insert($0).inserted }
    }

    static func isFolder(_ id: UUID, in p: SidebarProfile) -> Bool {
        if case .folder = SidebarProfile.find(id, in: p.items) { return true }
        return false
    }

    /// Where `input` says to put something: `to` is "favorites", "top" or a
    /// folder's id; `position` counts from 1 (left out: the end), in the list
    /// as it is afterwards. A `Spot` counts the list before `leaving` (what
    /// moves, or goes into a new folder) leaves it, so those are counted in.
    static func spot(_ input: [String: Any], in p: SidebarProfile, default fallback: String = "top",
                     leaving: [UUID] = []) throws -> SidebarProfile.Spot {
        let to = try nonEmpty(input, "to") ?? fallback
        let position = try position(input, "position")
        func index(in list: [UUID]) -> Int {
            guard let position else { return .max }
            let stays = list.indices.filter { !leaving.contains(list[$0]) }
            if position <= stays.count { return stays[position - 1] }
            return leaving.isEmpty ? position - 1 : list.count
        }
        switch to.lowercased() {
        case "favorites": return .favorites(index(in: p.favorites.map(\.id)))
        case "top": return .items(parent: nil, index: index(in: p.items.map(\.id)))
        default:
            guard let folder = try itemID(["to": to], "to", in: p), isFolder(folder, in: p) else {
                throw fail("to must be \"favorites\", \"top\" or a folder's id.")
            }
            return .items(parent: folder, index: index(in: p.children(of: folder).map(\.id)))
        }
    }

    /// Loads the library, applies `change` to the named Sidebar Profile and
    /// answers with that profile as it is after. `label` names the step for
    /// Undo, asked for once the change is made; nil names it after what changed.
    static func edit(_ input: [String: Any], _ env: AgentEnvironment, label: @autoclosure () -> String? = nil,
                     _ change: (inout SidebarLibrary, UUID) throws -> Void) throws -> AgentResponse {
        var id: UUID?
        let lib = try SidebarStore(folder: env.folder).update(recording: label()) { lib in
            let p = try sidebarProfile(input, lib)
            id = p.id
            let before = lib
            try change(&lib, p.id)
            try requirePro(before: before, after: lib, env)
        }
        guard let p = lib.profiles.first(where: { $0.id == id }) else { return .success(nil) }
        return .success(describeProfile(p))
    }

    /// The saved links in a folder and the folders inside it, for the
    /// commands that open or close them (`sidebar open-folder`,
    /// `sidebar close-folder-tabs`, the folder menu's Open All and Close All
    /// Tabs, #41). `id`: the folder; `profile`: as everywhere here.
    public static func folderLinks(_ input: [String: Any], folder: SettingsFolder) -> (links: [SavedLink], error: String?) {
        do {
            let lib = try SidebarStore(folder: folder).load()
            let p = try sidebarProfile(input, lib)
            guard let id = try itemID(input, "id", in: p) else { throw fail("Give id: a folder's id (sidebar list).") }
            guard let f = p.folder(id) else { throw fail("\(id.uuidString.prefix(8)) is not a folder.") }
            return (SidebarProfile.links(in: f.items), nil)
        } catch let e as AgentError {
            return ([], e.message)
        } catch {
            return ([], "\(error)")
        }
    }

    /// Refuses a change Standard can't make (`ProLicense.editProblem`).
    static func requirePro(before: SidebarLibrary, after: SidebarLibrary, _ env: AgentEnvironment,
                           allowingNewProfiles: Bool = false) throws {
        if let problem = ProLicense.editProblem(before: before, after: after, access: env.proAccess,
                                                allowingNewProfiles: allowingNewProfiles) { throw fail(problem) }
    }

    // MARK: Sidebar Profiles

    static func profilesAddSidebar(_ input: [String: Any], _ env: AgentEnvironment) throws -> AgentResponse {
        guard let name = try name(input, "name") else { throw fail("Give name: the new Sidebar Profile's name.") }
        var made: SidebarProfile?
        _ = try SidebarStore(folder: env.folder).update(recording: nil) { lib in
            if let problem = lib.nameProblem(name) { throw fail(problem) }
            let before = lib
            made = lib.addProfile(named: name)
            try requirePro(before: before, after: lib, env)
        }
        return .success(made.map(describeProfile))
    }

    /// Changes what is given of a Sidebar Profile's theme (color, opacity,
    /// blur), or puts it back to the standard one (reset). An opacity too low
    /// for its color to keep the text readable is raised, and the reply says so.
    static func profilesTheme(_ input: [String: Any], _ env: AgentEnvironment) throws -> AgentResponse {
        let colorWord = try string(input, "color"), blur = try bool(input, "blur"), reset = try bool(input, "reset") == true
        var opacity: Double?
        if let v = input["opacity"], !(v is NSNull) {
            guard let n = v as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(), n.doubleValue.isFinite,
                  (0...100).contains(n.doubleValue) else { throw fail("opacity must be a number from 0 to 100 (percent).") }
            opacity = n.doubleValue / 100
        }
        let color = try colorWord.map { w -> SidebarTheme.ColorChoice in
            guard let c = SidebarTheme.color(w) else {
                throw fail("color must be browser (the browser profile's own), none (the standard look), a swatch (\(SidebarTheme.swatches.map(\.name).joined(separator: ", "))) or a color such as #3366CC.")
            }
            return c
        }
        guard reset || color != nil || opacity != nil || blur != nil else {
            throw fail("Give color, opacity or blur to change, or reset: true for the standard theme.")
        }
        if reset, color != nil || opacity != nil || blur != nil { throw fail("Give reset alone, or what to change.") }
        var raised: (from: Double, to: Double)?
        let response = try edit(input, env) { lib, pid in
            lib.update(pid) { p in
                var t = reset ? SidebarTheme.standard : p.look
                if let color { t.color = color }
                if let blur { t.blur = blur }
                if let opacity { t.opacity = (opacity * 100).rounded() / 100 }
                // Another color, or no blur, can need more than the last one did.
                if case .custom(let c) = t.color {
                    let lowest = SidebarPalette.lowestOpacity(profileColor: c, blurred: t.blur)
                    if t.opacity < lowest { raised = (t.opacity, lowest); t.opacity = lowest }
                }
                p.look = t
            }
        }
        guard let raised, var dict = response.data as? [String: Any] else { return response }
        dict["note"] = "Opacity \(Int((raised.from * 100).rounded())) is too low for this color's text to stay readable over whatever is behind the sidebar; it is now \(Int((raised.to * 100).rounded()))."
        return .success(dict)
    }

    static func profilesRemoveSidebar(_ input: [String: Any], _ env: AgentEnvironment) throws -> AgentResponse {
        guard try nonEmpty(input, "profile") != nil else { throw fail("Give profile: which Sidebar Profile to delete.") }
        var removed = ""
        _ = try SidebarStore(folder: env.folder).update(recording: nil) { lib in
            let p = try sidebarProfile(input, lib)
            guard lib.profiles.count > 1 else { throw fail("\"\(p.name)\" is the only Sidebar Profile; there must be one.") }
            guard try bool(input, "withContents") == true || (p.favorites.isEmpty && p.items.isEmpty) else {
                throw fail("\"\(p.name)\" isn't empty (\(p.allLinks.count) saved links). Give withContents: true to delete it and everything in it.")
            }
            removed = p.name
            lib.removeProfile(p.id)
        }
        return .success(["removed": removed])
    }

    /// The browser profile `input` names (`browser`: a name or bundle id;
    /// `browserProfile`: its folder, such as "Default" or "Profile 1").
    static func browserProfile(_ input: [String: Any], _ env: AgentEnvironment) throws -> ProfileRef {
        guard let b = try nonEmpty(input, "browser") else { throw fail("Give browser: its name or bundle id (browsers list).") }
        guard let dir = try nonEmpty(input, "browserProfile") else {
            throw fail("Give browserProfile: the Browser Profile's folder, such as \"Default\" or \"Profile 1\" (profiles list).")
        }
        let known = Browser.known.first { $0.bundleId.lowercased() == b.lowercased() || $0.name.lowercased() == b.lowercased() }
        guard let browser = known else { throw fail("No browser \"\(b)\" betterlink knows (browsers list).") }
        let ref = ProfileRef(browser: browser.bundleId, directory: dir)
        // A Dia Space on that profile's data: a target of its own (ProfileRef.space).
        guard let space = try nonEmpty(input, "space") else { return ref }
        guard browser.name == "Dia" else { throw fail("Only Dia has Spaces: leave out space for \(browser.name).") }
        return ref.space(space)
    }

    /// How a reply names a browser profile, or a Dia Space on one.
    static func describeRef(_ ref: ProfileRef) -> [String: Any] {
        var out: [String: Any] = ["browser": ref.browser, "browserProfile": ref.profileDirectory]
        if let space = ref.spaceName { out["space"] = space }
        return out
    }

    static func assign(_ input: [String: Any], _ env: AgentEnvironment) throws -> AgentResponse {
        let ref = try browserProfile(input, env)
        let response = try edit(input, env) { lib, p in lib.link(ref, to: p) }
        // Assigned all the same: a profile made later, or one betterlink
        // hasn't read yet, is no mistake. A mistyped one is, so say it.
        let known = try catalog(env).profiles.filter { !$0.directory.isEmpty }
        guard let browser = Browser.known(bundleId: ref.browser), browser.family != .plain, !known.isEmpty,
              !known.contains(where: { $0.browser == ref.browser && $0.directory == ref.profileDirectory }),
              var dict = response.data as? [String: Any] else { return response }
        dict["note"] = "betterlink doesn't know a Browser Profile \"\(ref.profileDirectory)\" in \(browser.name) on this Mac. If that is a mistake, unassign it and assign the right one (betterlink profiles list)."
        return .success(dict)
    }

    static func unassign(_ input: [String: Any], _ env: AgentEnvironment) throws -> AgentResponse {
        let ref = try browserProfile(input, env)
        _ = try SidebarStore(folder: env.folder).update(recording: nil) { $0.unlink(ref) }
        var out = describeRef(ref)
        out["note"] = ref.spaceName == nil ? "This Browser Profile now shows no Sidebar Profile, only its tabs."
            : "This Dia Space now shows no Sidebar Profile, only its tabs."
        return .success(out)
    }

    // MARK: Favorites, folders and saved links

    static func foldersAdd(_ input: [String: Any], _ env: AgentEnvironment) throws -> AgentResponse {
        guard let name = try name(input, "name") else { throw fail("Give name: the folder's name.") }
        var made: UUID?
        let r = try edit(input, env) { lib, pid in
            let p = lib.profiles.first { $0.id == pid }!
            // `with`: what the new folder takes with it, as New Folder with
            // Selection does. With no `to` or `position`, the folder stands
            // where the first of them stood.
            let holding = p.roots(of: try itemIDs(input, list: "with", one: nil, in: p))
            let target = try spot(input, in: p, leaving: holding)
            guard case .items(let parent, let index) = target else { throw fail("A folder can't go in Favorites.") }
            if !holding.isEmpty, try nonEmpty(input, "to") == nil, input["position"] == nil {
                lib.update(pid) { made = $0.addFolder(name, holding: holding) }
                return
            }
            var after = p
            let id = after.addFolder(name, in: parent)
            if index != .max { after.place(id, at: .items(parent: parent, index: index)) }
            guard after.place(holding, at: .items(parent: id, index: 0)).count == holding.count else {
                throw fail("A folder can't go inside itself: the new folder would be in one of the folders it takes.")
            }
            lib.update(pid) { $0 = after }
            made = id
        }
        return made.map { _ in .success(["id": made!.uuidString, "profile": r.data ?? NSNull()]) } ?? r
    }

    /// Gives a folder an icon (`emoji`, or `symbol`: a built-in symbol's
    /// name) or takes it away (`clear: true`). Exactly one of the three.
    static func foldersIcon(_ input: [String: Any], _ env: AgentEnvironment) throws -> AgentResponse {
        let emoji = try string(input, "emoji"), symbol = try string(input, "symbol")
        let clear = try bool(input, "clear") == true
        let given = [emoji != nil, symbol != nil, clear].filter { $0 }.count
        guard given > 0 else { throw fail("Give emoji (one emoji), symbol (a built-in symbol's name, such as star.fill) or clear: true.") }
        guard given == 1 else { throw fail("Give only one of emoji, symbol and clear.") }
        let icon: FolderIcon?
        do {
            if let emoji { icon = try FolderIcon.checkedEmoji(emoji) }
            else if let symbol { icon = try FolderIcon.checkedSymbol(symbol, exists: env.symbolExists) }
            else { icon = nil }
        } catch let e as FolderIcon.Invalid {
            throw fail(e.message)
        }
        return try edit(input, env) { lib, pid in
            let p = lib.profiles.first { $0.id == pid }!
            guard let id = try itemID(input, "id", in: p) else { throw fail("Give id: a folder's, Favorite's or saved link's id (sidebar list).") }
            // A Favorite's or saved link's is drawn in place of its site's icon.
            lib.update(pid) { $0.setIcon(id, to: icon) }
        }
    }

    /// A folder's glyph color: one of Chrome's tab group colors, or clear.
    static func foldersColor(_ input: [String: Any], _ env: AgentEnvironment) throws -> AgentResponse {
        let color = try string(input, "color")
        let clear = try bool(input, "clear") == true
        let choices = FolderColor.names.joined(separator: ", ")
        guard (color != nil) != clear else { throw fail("Give color (one of \(choices)) or clear: true, not both.") }
        if let color, !FolderColor.isKnown(color) { throw fail("color must be one of \(choices).") }
        return try edit(input, env) { lib, pid in
            let p = lib.profiles.first { $0.id == pid }!
            guard let id = try itemID(input, "id", in: p) else { throw fail("Give id: the folder's id (sidebar list).") }
            guard isFolder(id, in: p) else { throw fail("Only a folder has a color.") }
            lib.update(pid) { $0.setColor(id, to: color) }
        }
    }

    static func linksAdd(_ input: [String: Any], _ env: AgentEnvironment) throws -> AgentResponse {
        guard let typed = try nonEmpty(input, "url") else { throw fail("Give url: the page to save.") }
        let url = try address(typed)
        let title = try name(input, "title") ?? URL(string: url)?.host ?? url
        let link = SavedLink(title: title, url: url)
        let r = try edit(input, env) { lib, pid in
            let p = lib.profiles.first { $0.id == pid }!
            let target = try spot(input, in: p)
            if case .favorites = target, p.favorites.contains(where: { SavedLink.same($0.url, url) }) {
                throw fail("A favorite in \"\(p.name)\" already has this address.")
            }
            if case .favorites = target, p.favoritesFull { throw fail(SidebarProfile.favoritesFullMessage) }
            lib.update(pid) { $0.insert(link, at: target) }
        }
        return .success(["id": link.id.uuidString, "profile": r.data ?? NSNull()])
    }

    /// The addresses the link menu's Edit Address takes, also a bare "example.org".
    private static func address(_ typed: String) throws -> String {
        guard let url = SavedLink.address(typed: typed) else {
            throw fail("url must be an http or https address, such as example.org or https://example.org/page.")
        }
        return url
    }

    static func itemsUpdate(_ input: [String: Any], _ env: AgentEnvironment) throws -> AgentResponse {
        try edit(input, env) { lib, pid in
            let p = lib.profiles.first { $0.id == pid }!
            guard let id = try itemID(input, "id", in: p) else { throw fail("Give id: the favorite, folder or saved link to change.") }
            let name = try name(input, "name") ?? name(input, "title")
            let url = try nonEmpty(input, "url")
            guard name != nil || url != nil else { throw fail("Give name (or title) and/or url.") }
            if let url {
                guard p.savedLink(id) != nil else { throw fail("Only a favorite or saved link has a url; this is a folder.") }
                let address = try address(url)
                guard !p.favoriteTaken(address, for: id) else { throw fail("A favorite in \"\(p.name)\" already has this address.") }
                lib.update(pid) { $0.repoint(id, to: address, title: name) }
            } else if let name {
                lib.update(pid) { $0.rename(id, to: name) }
            }
        }
    }

    static func itemsMove(_ input: [String: Any], _ env: AgentEnvironment) throws -> AgentResponse {
        // Of two neighbours that change places, the history can't tell which one moved.
        var moved: [SidebarItem] = []
        return try edit(input, env, label: SidebarHistory.named("Move", moved)) { lib, pid in
            let p = lib.profiles.first { $0.id == pid }!
            let ids = try itemIDs(input, in: p)
            guard let id = ids.first else { throw fail("Give id: what to move (or ids: several).") }
            guard try nonEmpty(input, "to") != nil || input["position"] != nil else {
                throw fail("Give to (\"favorites\", \"top\" or a folder's id) and/or position.")
            }
            if ids.count > 1 {
                // Several land together, so `to` can't be where each one is now.
                guard try nonEmpty(input, "to") != nil else {
                    throw fail("Give to (\"favorites\", \"top\" or a folder's id): where the \(ids.count) go.")
                }
                let asked = p.roots(of: ids)
                var after = p
                let went = after.place(asked, at: try spot(input, in: p, leaving: asked))
                guard went.count == asked.count else {
                    throw fail("\(asked.count - went.count) of the \(asked.count) can't go there: a folder can't go in Favorites or inside itself, a favorite may already have one of the addresses, and Favorites hold \(SidebarProfile.maxFavorites) at most. Nothing was moved.")
                }
                lib.update(pid) { $0 = after }
                moved = asked.compactMap { p.row($0) }
                return
            }
            // Left out, `to` is where the item is now: a reorder.
            let here: String = p.favorites.contains(where: { $0.id == id }) ? "favorites" : (p.parent(of: id)?.uuidString ?? "top")
            let target = try spot(input, in: p, default: here, leaving: [id])
            guard p.canPlace(id, at: target) else {
                if case .favorites = target, isFolder(id, in: p) { throw fail("A folder can't go in Favorites.") }
                if case .favorites = target, p.favoritesFull { throw fail(SidebarProfile.favoritesFullMessage) }
                if case .favorites = target { throw fail("A favorite already has this address.") }
                throw fail("That move isn't possible: a folder can't go inside itself.")
            }
            lib.update(pid) { $0.place(id, at: target) }
            moved = [p.row(id)].compactMap { $0 }
        }
    }

    static func itemsRemove(_ input: [String: Any], _ env: AgentEnvironment) throws -> AgentResponse {
        try edit(input, env) { lib, pid in
            let p = lib.profiles.first { $0.id == pid }!
            let ids = p.roots(of: try itemIDs(input, in: p))
            guard !ids.isEmpty else { throw fail("Give id: what to delete (or ids: several).") }
            let withContents = try bool(input, "withContents") == true
            for id in ids {
                if case .folder(let f) = SidebarProfile.find(id, in: p.items), !f.items.isEmpty, !withContents {
                    throw fail("Folder \"\(f.name)\" isn't empty (\(SidebarProfile.links(in: f.items).count) saved links). Give withContents: true to delete it and everything in it.")
                }
            }
            lib.update(pid) { $0.take(ids) }
        }
    }

    /// One folder (`id`), or every folder in the Sidebar Profile (`all: true`),
    /// as Option-click does.
    static func itemsExpand(_ input: [String: Any], _ env: AgentEnvironment) throws -> AgentResponse {
        try edit(input, env) { lib, pid in
            let p = lib.profiles.first { $0.id == pid }!
            guard let open = try bool(input, "expanded") else { throw fail("Give expanded: true or false.") }
            if try bool(input, "all") == true {
                guard try nonEmpty(input, "id") == nil else { throw fail("Give id or all, not both.") }
                lib.update(pid) { $0.setAllExpanded(open) }
                return
            }
            guard let id = try itemID(input, "id", in: p), case .folder(let f) = SidebarProfile.find(id, in: p.items) else {
                throw fail("Give id: a folder's id, or all: true for every folder.")
            }
            if f.expanded != open { lib.update(pid) { $0.toggleExpanded(id) } }
        }
    }

    // MARK: Saving open tabs

    /// `tabs save`: saves open tabs' pages as links, as the sidebar's Add to
    /// Favorites, Save to Folder and New Folder with Selection do for the
    /// picked tabs. `to` and `position` say where ("favorites", "top" or a
    /// folder's id), and `folder` names a new folder to make there for them.
    /// The app target finds the tabs (`links`: one for each, in order).
    public static func saveTabs(_ links: [SavedLink], _ input: [String: Any], _ env: AgentEnvironment) -> AgentResponse {
        do {
            guard !links.isEmpty else { throw fail("Give tabs: the ids of the tabs to save (tabs list).") }
            let name = try name(input, "folder")
            var saved: [UUID] = []
            var made: UUID?
            let r = try edit(input, env) { lib, pid in
                let p = lib.profiles.first { $0.id == pid }!
                let target = try spot(input, in: p)
                var after = p
                if let name {
                    guard case .items(let parent, let index) = target else { throw fail("A folder can't go in Favorites.") }
                    let id = after.addFolder(name, in: parent)
                    if index != .max { after.place(id, at: .items(parent: parent, index: index)) }
                    saved = after.place([], adding: links, at: .items(parent: id, index: 0))
                    made = id
                } else {
                    saved = after.place([], adding: links, at: target)
                    guard !saved.isEmpty else { throw fail("Favorites in \"\(p.name)\" already have these addresses.") }
                }
                lib.update(pid) { $0 = after }
            }
            var out: [String: Any] = ["saved": saved.map(\.uuidString), "profile": r.data ?? NSNull()]
            if let made { out["folder"] = made.uuidString }
            // In Favorites, one for an address: the rest were there already.
            let skipped = links.filter { !saved.contains($0.id) }.map(\.url)
            if !skipped.isEmpty { out["alreadyFavorites"] = skipped }
            return .success(out)
        } catch let e as AgentError {
            return .failure(e.message)
        } catch {
            return .failure("\(error)")
        }
    }

    // MARK: Import

    /// `from`: "browser" (with `browser` and `browserProfile`: that profile's
    /// bookmarks), "file" (with `path`: a bookmarks.html export, a Chromium
    /// Bookmarks file or Arc's StorableSidebar.json) or "arc" (Arc's sidebar on
    /// this Mac). Bookmarks go into one closed folder in `profile`; each Arc
    /// Space becomes a Sidebar Profile of its own.
    static func importSidebar(_ input: [String: Any], _ env: AgentEnvironment) throws -> AgentResponse {
        let home = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        func read(_ url: URL) throws -> Data {
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            guard size <= 64 << 20 else { throw fail("\(url.lastPathComponent) is too big to be bookmarks.") }
            guard let d = FileManager.default.contents(atPath: url.path) else { throw fail("Can't read \(url.path).") }
            return d
        }
        // A second import of the same Spaces refills what the first made
        // with `replace`, and adds copies without it. `link` shows each new
        // Sidebar Profile for the browser profile of its name, as the
        // Sidebar page offers to after an import; `suggested` says which.
        func arc(_ all: [ImportedSidebar]) throws -> AgentResponse {
            let spaces = all.filter { !$0.isEmpty }
            let replacing = try bool(input, "replace") ?? false
            let linking = try bool(input, "link") ?? false
            let named = try catalog(env).profiles.filter { p in env.installed.contains { $0.bundleId == p.browser } }
                .map { (ref: $0.ref, name: $0.name) }
            var made: [UUID] = []
            var suggested: [(profile: UUID, ref: ProfileRef)] = []
            var before: [String] = []
            let lib = try SidebarStore(folder: env.folder).update(recording: nil) { lib in
                let earlier = lib.importedBefore(spaces)
                before = earlier.map(\.name)
                made = lib.addProfiles(spaces, replacing: replacing)
                // Only new ones: a refilled Sidebar Profile was offered when it was new.
                let refilled = replacing ? Set(earlier.map(\.id)) : []
                suggested = lib.suggestedLinks(for: made.filter { !refilled.contains($0) }, browserProfiles: named)
                if linking { for s in suggested { lib.link(s.ref, to: s.profile) } }
            }
            let notes = spaces.reduce(ImportNotes()) { $0 + $1.notes }
            return .success([
                "imported": made.compactMap { id in lib.profiles.first { $0.id == id } }.map(describeProfile),
                "importedBefore": before,
                "replaced": replacing && !before.isEmpty,
                "suggested": suggested.map { ["sidebarProfile": $0.profile.uuidString, "browser": $0.ref.browser, "browserProfile": $0.ref.directory] },
                "linked": linking && !suggested.isEmpty,
                "todayTabs": notes.today, "splitViews": notes.splitViews, "skipped": notes.skipped, "overLimit": notes.overLimit,
                "note": notes.pastLimit ?? NSNull(),
            ])
        }
        func bookmarks(_ data: Data, from url: URL, named name: String) throws -> AgentResponse {
            let imported: ImportedSidebar
            if let c = try? SidebarImport.chromiumBookmarks(data) { imported = c }
            else if let text = String(data: data, encoding: .utf8), text.lowercased().contains("<dl") { imported = SidebarImport.bookmarksHTML(text) }
            else { throw fail("\(url.lastPathComponent) isn't a bookmarks file this can read.") }
            guard !imported.isEmpty else { throw fail("No bookmarks in \(url.lastPathComponent).") }
            let r = try edit(input, env) { lib, pid in lib.update(pid) { $0.add(imported, inFolder: name) } }
            var out: [String: Any] = ["links": imported.linkCount, "folder": name, "profile": r.data ?? NSNull(),
                                      "skipped": imported.notes.skipped, "overLimit": imported.notes.overLimit]
            let left = [imported.notes.notWeb, imported.notes.pastLimit].compactMap { $0 }
            if !left.isEmpty { out["note"] = left.joined(separator: " ") }
            return .success(out)
        }
        switch try nonEmpty(input, "from")?.lowercased() {
        case "arc":
            let file = home.appendingPathComponent("Arc/StorableSidebar.json")
            guard FileManager.default.fileExists(atPath: file.path) else { throw fail("Arc's sidebar file isn't on this Mac.") }
            return try arc(try SidebarImport.arc(try read(file)))
        case "file":
            guard let path = try nonEmpty(input, "path") else { throw fail("Give path: the file to import.") }
            let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
            let data = try read(url)
            if SidebarImport.isArc(data) { return try arc(try SidebarImport.arc(data)) }
            // "Arc Data Export.md", from Arc's Settings › Advanced › Export Data.
            if let text = String(data: data, encoding: .utf8), SidebarImport.isArcExport(text) { return try arc(SidebarImport.arcExport(text)) }
            return try bookmarks(data, from: url, named: "Bookmarks")
        case "browser":
            let ref = try browserProfile(input, env)
            guard let b = Browser.known(bundleId: ref.browser), b.family == .chromium, let folder = b.dataFolder else {
                throw fail("Only Chromium browsers' bookmarks can be imported this way; export bookmarks.html and use from: \"file\".")
            }
            let file = home.appendingPathComponent(folder).appendingPathComponent(ref.directory).appendingPathComponent("Bookmarks")
            guard FileManager.default.fileExists(atPath: file.path) else { throw fail("\(b.name) profile \(ref.directory) has no bookmarks.") }
            return try bookmarks(try read(file), from: file, named: "\(b.name) Bookmarks")
        default:
            throw fail("Give from: \"browser\" (with browser and browserProfile), \"file\" (with path) or \"arc\".")
        }
    }
}
