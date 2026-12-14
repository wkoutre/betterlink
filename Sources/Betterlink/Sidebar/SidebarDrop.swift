import AppKit
import BetterlinkCore
import SwiftUI
import UniformTypeIdentifiers

/// Where a drag over a sidebar row would land, relative to that row.
enum DropZone: Equatable {
    case before, after, into

    /// For a row `extent` long along the drag axis, at `offset` along it.
    /// Folders take what lands on their middle; links and favorites only go
    /// before or after.
    static func at(_ offset: CGFloat, extent: CGFloat, canHold: Bool) -> DropZone {
        guard extent > 0 else { return .after }
        let f = offset / extent
        if canHold { return f < 0.25 ? .before : (f > 0.75 ? .after : .into) }
        return f < 0.5 ? .before : .after
    }
}

/// The row a drag is over and where in it, for the insertion line.
struct DropTarget: Equatable {
    var id: UUID
    var zone: DropZone
}

/// One row's drop handling: reports where the drag is as it moves (so the
/// sidebar can draw the line), and hands over the dragged keys on drop.
struct SidebarRowDrop: DropDelegate {
    let id: UUID
    /// The row's size as it is when the drag moves, not as it was drawn.
    let size: () -> CGSize
    let horizontal: Bool
    let canHold: Bool
    @Binding var target: DropTarget?
    let allowed: (DropZone) -> Bool
    let perform: ([String], DropZone) -> Void

    private func zone(_ info: DropInfo) -> DropZone {
        let size = size()
        return horizontal ? .at(info.location.x, extent: size.width, canHold: canHold)
                          : .at(info.location.y, extent: size.height, canHold: canHold)
    }

    func validateDrop(info: DropInfo) -> Bool { info.hasItemsConforming(to: SidebarDrag.accepted) }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        let z = zone(info)
        guard allowed(z) else {
            if target?.id == id { target = nil }
            return DropProposal(operation: .forbidden)
        }
        let t = DropTarget(id: id, zone: z)
        if target != t { target = t }
        return DropProposal(operation: .move)
    }

    func dropExited(info: DropInfo) { if target?.id == id { target = nil } }

    func performDrop(info: DropInfo) -> Bool {
        let z = zone(info)
        target = nil
        guard allowed(z) else { return false }
        let providers = info.itemProviders(for: SidebarDrag.accepted)
        guard !providers.isEmpty else { return false }
        SidebarDrag.keys(from: providers) { perform($0, z) }
        return true
    }
}

/// The insertion line (before or after) or the outline (into) on a row.
struct DropMarker: View {
    let zone: DropZone?
    let horizontal: Bool
    let color: Color

    var body: some View {
        GeometryReader { g in
            switch zone {
            case .before?:
                Capsule().fill(color)
                    .frame(width: horizontal ? 2 : g.size.width, height: horizontal ? g.size.height : 2)
                    .position(x: horizontal ? 0 : g.size.width / 2, y: horizontal ? g.size.height / 2 : 0)
            case .after?:
                Capsule().fill(color)
                    .frame(width: horizontal ? 2 : g.size.width, height: horizontal ? g.size.height : 2)
                    .position(x: horizontal ? g.size.width : g.size.width / 2, y: horizontal ? g.size.height / 2 : g.size.height)
            case .into?:
                RoundedRectangle(cornerRadius: DS.Radius.radiusSm, style: .continuous).stroke(color, lineWidth: 1.5)
            case nil:
                EmptyView()
            }
        }
        .allowsHitTesting(false)
    }
}

/// A row's last measured size. A box, not view state: a size arriving draws
/// nothing again. It used to be the sidebar's state, and every row that came
/// in on opening a folder drew the whole sidebar once more.
final class RowSize {
    var size: CGSize = .zero
}

/// A sidebar row as a drop target: measures the row, follows the drag over it,
/// and draws the insertion line where the drop would land. Only the Favorites,
/// a handful of tiles in a grid, use it; the lists use one target each (`ListDrop`).
struct DropRowModifier: ViewModifier {
    let id: UUID
    let horizontal: Bool
    let canHold: Bool
    let color: Color
    @Binding var target: DropTarget?
    let allowed: (DropZone) -> Bool
    let perform: ([String], DropZone) -> Void
    @State private var measured = RowSize()

    func body(content: Content) -> some View {
        let measured = measured
        content
            .onGeometryChange(for: CGSize.self) { $0.size } action: { measured.size = $0 }
            .onDrop(of: SidebarDrag.accepted, delegate: SidebarRowDrop(id: id, size: { measured.size }, horizontal: horizontal,
                                                                    canHold: canHold, target: $target, allowed: allowed, perform: perform))
            .overlay { DropMarker(zone: target?.id == id ? target?.zone : nil, horizontal: horizontal, color: color) }
    }
}

/// Where each row of a list is, in the list's own coordinates, for the
/// list's one drop target (`ListDropModifier`). A drop target on every row
/// cost each row an AppKit drop view with its constraints, about 51 KB and
/// 450 objects (18% of a saved row, measured with 211 rows per sidebar); a
/// frame per row costs a few bytes. Nothing draws from it, so keeping it up
/// to date redraws nothing.
final class DropPlaces {
    private(set) var frames: [UUID: CGRect] = [:]
    func set(_ id: UUID, _ frame: CGRect) { frames[id] = frame }
    /// Forgets the rows that are gone (a folder closed over them, a tab closed),
    /// so a place a row left behind never takes a drop meant for the row now there.
    func keep(_ ids: Set<UUID>) {
        if frames.keys.contains(where: { !ids.contains($0) }) { frames = frames.filter { ids.contains($0.key) } }
    }
    func holds(_ id: UUID) -> Bool { frames[id] != nil }

    /// The row under `point`: the one whose frame holds it, the shortest when
    /// two do (one row sliding over another). Between rows, none, as when each
    /// row was a drop target of its own.
    static func row(at point: CGPoint, in frames: [UUID: CGRect]) -> (id: UUID, frame: CGRect)? {
        var best: (id: UUID, frame: CGRect)?
        for (id, f) in frames where f.contains(point) {
            if let b = best, b.frame.height < f.height || (b.frame.height == f.height && b.id.uuidString < id.uuidString) { continue }
            best = (id, f)
        }
        return best
    }
}

extension View {
    /// Keeps this row's place in its list, for the list's one drop target.
    func dropPlace(_ id: UUID, in places: DropPlaces, space: String) -> some View {
        onGeometryChange(for: CGRect.self) { $0.frame(in: .named(space)) } action: { places.set(id, $0) }
    }
}

/// A list's drop handling: finds the row under the drag from the rows'
/// places, reports where in it the drag is (so the list can draw the line),
/// and hands over the dragged keys on drop. What `SidebarRowDrop` does for
/// one row, for every row of a vertical list at once.
struct ListDrop: DropDelegate {
    let places: DropPlaces
    let canHold: (UUID) -> Bool
    @Binding var target: DropTarget?
    let allowed: (UUID, DropZone) -> Bool
    let perform: ([String], UUID, DropZone) -> Void

    private func spot(_ info: DropInfo) -> DropTarget? {
        guard let row = DropPlaces.row(at: info.location, in: places.frames) else { return nil }
        return DropTarget(id: row.id, zone: .at(info.location.y - row.frame.minY, extent: row.frame.height, canHold: canHold(row.id)))
    }

    /// Takes the line away when it is on one of this list's rows (another
    /// list may have it).
    private func clear() { if let t = target, places.holds(t.id) { target = nil } }

    func validateDrop(info: DropInfo) -> Bool { info.hasItemsConforming(to: SidebarDrag.accepted) }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        guard let t = spot(info), allowed(t.id, t.zone) else {
            clear()
            return DropProposal(operation: .forbidden)
        }
        if target != t { target = t }
        return DropProposal(operation: .move)
    }

    func dropExited(info: DropInfo) { clear() }

    func performDrop(info: DropInfo) -> Bool {
        let t = spot(info)
        target = nil
        guard let t, allowed(t.id, t.zone) else { return false }
        let providers = info.itemProviders(for: SidebarDrag.accepted)
        guard !providers.isEmpty else { return false }
        SidebarDrag.keys(from: providers) { perform($0, t.id, t.zone) }
        return true
    }
}

/// A vertical list as one drop target (`ListDrop`), with the insertion line
/// drawn once over the row the drag is on.
struct ListDropModifier: ViewModifier {
    let places: DropPlaces
    let space: String
    let color: Color
    @Binding var target: DropTarget?
    let canHold: (UUID) -> Bool
    let allowed: (UUID, DropZone) -> Bool
    let perform: ([String], UUID, DropZone) -> Void

    func body(content: Content) -> some View {
        content
            .coordinateSpace(.named(space))
            .onDrop(of: SidebarDrag.accepted, delegate: ListDrop(places: places, canHold: canHold, target: $target,
                                                                allowed: allowed, perform: perform))
            .overlay(alignment: .topLeading) {
                if let t = target, let f = places.frames[t.id] {
                    DropMarker(zone: t.zone, horizontal: false, color: color)
                        .frame(width: f.width, height: f.height)
                        .offset(x: f.minX, y: f.minY)
                }
            }
    }
}

/// A line of the sidebar that turns into a place to drop while something is
/// dragged, at the same height: a zone that came and went on its own pushed
/// the rows away from the pointer mid-drag.
struct DropSwap<Zone: View, Line: View>: View {
    let showing: Bool
    let height: CGFloat
    @ViewBuilder let zone: Zone
    @ViewBuilder let line: Line

    var body: some View {
        ZStack {
            if showing { zone.transition(.opacity) } else { line.transition(.opacity) }
        }
        .frame(maxWidth: .infinity, minHeight: height, maxHeight: height)
    }
}

extension SidebarDrag {
    /// The drag's type, for the drop targets.
    static let type = UTType(exportedAs: typeIdentifier)
    /// What the drop targets take: the sidebar's own rows and tabs, and a link
    /// dragged in from a web page, the address bar or another app (`DroppedLink`).
    static let accepted: [UTType] = [type, .url, .plainText]

    /// A link dragged in from outside, as a drop key: "betterlink-link:" then
    /// the address, a space, and the title (one line; an address has no spaces).
    static let linkPrefix = "betterlink-link:"
    static func linkKey(_ l: SavedLink) -> String { linkPrefix + l.url + " " + l.title }
    static func link(fromKey k: String) -> SavedLink? {
        guard k.hasPrefix(linkPrefix) else { return nil }
        let rest = k.dropFirst(linkPrefix.count)
        let url = String(rest.prefix { $0 != " " })
        return DroppedLink.link(url: url, text: nil, title: String(rest.dropFirst(url.count + 1)))
    }

    /// What a drag of `key` hands over: the key under the sidebar's own type,
    /// for this process alone. Dropped on a web page or another app, there is
    /// nothing to take.
    static func provider(for key: String) -> NSItemProvider {
        let provider = NSItemProvider()
        provider.registerDataRepresentation(forTypeIdentifier: typeIdentifier, visibility: .ownProcess) { done in
            done(data(for: key), nil)
            return nil
        }
        return provider
    }

    /// The keys dropped, each in its provider's slot: several dropped at once
    /// keep their order (review F3). A link from outside the sidebar becomes a
    /// `linkKey`; anything else from outside (a file, text that isn't one web
    /// address) gives none. Calls back on the main queue.
    static func keys(from providers: [NSItemProvider], then: @escaping ([String]) -> Void) {
        var keys = [String?](repeating: nil, count: providers.count)
        let group = DispatchGroup()
        let lock = NSLock()
        func put(_ i: Int, _ k: String?) {
            guard let k else { return }
            lock.lock(); keys[i] = k; lock.unlock()
        }
        for (i, p) in providers.enumerated() {
            group.enter()
            if p.hasItemConformingToTypeIdentifier(typeIdentifier) {
                _ = p.loadDataRepresentation(forTypeIdentifier: typeIdentifier) { data, _ in
                    put(i, data.flatMap(key(from:)))
                    group.leave()
                }
            } else {
                outsideLink(p) { put(i, $0.map(linkKey)); group.leave() }
            }
        }
        group.notify(queue: .main) { then(keys.compactMap { $0 }) }
    }

    /// The web address a provider from another app carries, with its title
    /// when the drag gave one (`public.url-name`, which browsers add to a
    /// dragged link). Calls back once, on any queue.
    private static func outsideLink(_ p: NSItemProvider, then: @escaping @Sendable (SavedLink?) -> Void) {
        let nameType = "public.url-name"
        func title(_ done: @escaping @Sendable (String?) -> Void) {
            guard p.hasItemConformingToTypeIdentifier(nameType) else { return done(nil) }
            _ = p.loadDataRepresentation(forTypeIdentifier: nameType) { data, _ in
                done(data.flatMap { String(data: $0, encoding: .utf8) })
            }
        }
        if p.canLoadObject(ofClass: URL.self) {
            _ = p.loadObject(ofClass: URL.self) { url, _ in
                let address = url?.absoluteString
                if DroppedLink.link(url: address, text: nil, title: nil) == nil, p.canLoadObject(ofClass: String.self) {
                    _ = p.loadObject(ofClass: String.self) { text, _ in then(DroppedLink.link(url: nil, text: text, title: nil)) }
                    return
                }
                title { then(DroppedLink.link(url: address, text: nil, title: $0)) }
            }
        } else if p.canLoadObject(ofClass: String.self) {
            _ = p.loadObject(ofClass: String.self) { text, _ in then(DroppedLink.link(url: nil, text: text, title: nil)) }
        } else {
            then(nil)
        }
    }
}
