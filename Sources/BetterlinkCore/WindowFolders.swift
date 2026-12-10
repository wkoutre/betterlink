import Foundation

/// Which folders one window's sidebar shows open. Each window keeps its own,
/// as each browser window keeps its own tabs (Nick, 2026-12-10: closing
/// "Working On" in one Work window closed it in the other Work window too).
///
/// sidebar.json's `expanded` is the state a window takes for a folder it has
/// not shown before, and a click in any sidebar sets it there too, so a new
/// window opens as the last one was left. Every window takes in a change the
/// file makes on its own (`betterlink sidebar expand`, a link saved into a
/// closed folder): a click in another window is not one of those (`absorb`).
public struct WindowFolders: Equatable, Sendable {
    /// This window's state of each folder it has shown, by folder id.
    public private(set) var open: [UUID: Bool]
    /// sidebar.json's state of each folder as this window last took it in.
    private var file: [UUID: Bool] = [:]

    /// `open`: what the window had before (kept across launches,
    /// `WindowMemory`). The file is taken in by the first `follow`.
    public init(open: [UUID: Bool] = [:]) {
        self.open = open
    }

    /// Takes in the library as it is now: a folder this window hasn't shown
    /// takes the file's state, and so does one whose state the file changed
    /// since the last look.
    public mutating func follow(_ library: SidebarLibrary) {
        for (id, expanded) in Self.states(in: library) {
            guard let was = file[id] else {
                file[id] = expanded
                if open[id] == nil { open[id] = expanded }
                continue
            }
            guard was != expanded else { continue }
            file[id] = expanded
            open[id] = expanded
        }
    }

    /// A click in this window's sidebar.
    public mutating func apply(_ change: SidebarOpenChange, in library: SidebarLibrary) {
        for id in Self.folders(of: change, in: library) { open[id] = change.open }
    }

    /// A click in another window's sidebar: the file will say so, and this
    /// window keeps what it shows.
    public mutating func absorb(_ change: SidebarOpenChange, in library: SidebarLibrary) {
        for id in Self.folders(of: change, in: library) {
            if open[id] == nil { open[id] = file[id] }
            file[id] = change.open
        }
    }

    /// The library with every folder open or closed as this window has it.
    public func applied(to library: SidebarLibrary) -> SidebarLibrary {
        guard !open.isEmpty else { return library }
        var lib = library
        for i in lib.profiles.indices {
            lib.profiles[i].items = SidebarProfile.mapping(lib.profiles[i].items) { item in
                if case .folder(var f) = item, let o = open[f.id], f.expanded != o { f.expanded = o; return .folder(f) }
                return item
            }
        }
        return lib
    }

    /// Only the folders the library still has, so a deleted folder's state
    /// isn't carried around for ever.
    public func kept(in library: SidebarLibrary) -> [UUID: Bool] {
        let alive = Self.states(in: library)
        return open.filter { alive[$0.key] != nil }
    }

    private static func folders(of change: SidebarOpenChange, in library: SidebarLibrary) -> [UUID] {
        switch change {
        case .folder(_, let id, _): return [id]
        case .all(let profile, _):
            guard let p = library.profiles.first(where: { $0.id == profile }) else { return [] }
            return states(in: p.items).map(\.key)
        }
    }

    private static func states(in library: SidebarLibrary) -> [UUID: Bool] {
        library.profiles.reduce(into: [:]) { all, p in all.merge(states(in: p.items)) { a, _ in a } }
    }

    private static func states(in items: [SidebarItem]) -> [UUID: Bool] {
        var out: [UUID: Bool] = [:]
        for case .folder(let f) in items {
            out[f.id] = f.expanded
            out.merge(states(in: f.items)) { a, _ in a }
        }
        return out
    }
}

extension SidebarOpenChange {
    /// Where the folders it names end up.
    public var open: Bool {
        switch self {
        case .folder(_, _, let open), .all(_, let open): return open
        }
    }
}
