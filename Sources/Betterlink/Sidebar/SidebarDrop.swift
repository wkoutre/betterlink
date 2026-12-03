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
/// and draws the insertion line where the drop would land.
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
