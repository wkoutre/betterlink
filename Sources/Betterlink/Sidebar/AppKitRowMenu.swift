import AppKit
import BetterlinkCore
import SwiftUI

/// One item of a row's menu, as data, turned into an `NSMenu` when the menu
/// opens and let go when it closes.
///
/// Why not SwiftUI's `.contextMenu`: SwiftUI keeps the menu it built for a row
/// (its `ContextMenuResponder`, the `NSMenu` and the items' action closures)
/// after the row's window and hosting view are gone, and those closures hold
/// the whole sidebar (issue 240). A menu betterlink builds and drops itself
/// can't be kept by anyone else.
struct RowMenuItem {
    /// `header`: a section's title, not chosen. `view`: controls drawn in the
    /// menu, used without closing it (the Theme menu's), made when it opens.
    enum Kind { case action(() -> Void), submenu([RowMenuItem]), separator, header, view(() -> NSView) }
    var title = ""
    var kind: Kind
    var enabled = true
    /// A picture before the title, such as a color's swatch.
    var image: NSImage?
    /// Drawn with a checkmark: the choice in force.
    var checked = false

    static func button(_ title: String, enabled: Bool = true, image: NSImage? = nil, checked: Bool = false,
                       _ action: @escaping () -> Void) -> RowMenuItem {
        RowMenuItem(title: title, kind: .action(action), enabled: enabled, image: image, checked: checked)
    }
    static func header(_ title: String) -> RowMenuItem { RowMenuItem(title: title, kind: .header) }
    static func view(_ make: @escaping () -> NSView) -> RowMenuItem { RowMenuItem(kind: .view(make)) }
    static func menu(_ title: String, _ items: [RowMenuItem]) -> RowMenuItem {
        RowMenuItem(title: title, kind: .submenu(items))
    }
    static let divider = RowMenuItem(kind: .separator)

    /// Builds the AppKit menu. Each item's action lives in a target the item
    /// itself keeps (`representedObject`), so the menu owns everything it calls.
    /// Separators only between items: none first, last or twice in a row,
    /// as SwiftUI drew a menu whose optional items were left out.
    static func nsMenu(_ items: [RowMenuItem]) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        var kept: [RowMenuItem] = []
        for item in items {
            if case .separator = item.kind {
                guard let last = kept.last else { continue }
                if case .separator = last.kind { continue }
            }
            kept.append(item)
        }
        if let last = kept.last, case .separator = last.kind { kept.removeLast() }
        for item in kept {
            switch item.kind {
            case .separator:
                menu.addItem(.separator())
            case .action(let run):
                let target = Target(run)
                let ns = NSMenuItem(title: item.title, action: #selector(Target.fire), keyEquivalent: "")
                ns.target = target
                ns.representedObject = target
                ns.isEnabled = item.enabled
                ns.image = item.image
                ns.state = item.checked ? .on : .off
                menu.addItem(ns)
            case .submenu(let children):
                let ns = NSMenuItem(title: item.title, action: nil, keyEquivalent: "")
                ns.submenu = nsMenu(children)
                ns.submenu?.title = item.title
                ns.isEnabled = item.enabled
                menu.addItem(ns)
            case .header:
                menu.addItem(.sectionHeader(title: item.title))
            case .view(let make):
                let ns = NSMenuItem()
                ns.view = make()
                menu.addItem(ns)
            }
        }
        return menu
    }

    /// The object an item calls. Run after the menu has closed, as SwiftUI's
    /// menu does, so an action that opens a field isn't fighting the menu's
    /// tracking.
    final class Target: NSObject {
        let run: () -> Void
        init(_ run: @escaping () -> Void) { self.run = run }
        @objc func fire() { let run = run; DispatchQueue.main.async { run() } }
    }
}

/// The same items in a SwiftUI `Menu`, for the selection bar's Actions
/// button, which opens on a left click.
struct RowMenuContent: View {
    let items: [RowMenuItem]

    var body: some View {
        ForEach(Array(items.enumerated()), id: \.offset) { _, item in
            switch item.kind {
            case .separator: Divider()
            case .action(let run):
                Button { run() } label: {
                    if item.checked { Label(item.title, systemImage: "checkmark") }
                    else if let image = item.image { Label { Text(item.title) } icon: { Image(nsImage: image) } } else { Text(item.title) }
                }
                .disabled(!item.enabled)
            case .header:
                Section(item.title) {}
            case .view:
                // Controls in a menu are AppKit's alone; a SwiftUI menu leaves them out.
                EmptyView()
            case .submenu(let children):
                Menu(item.title) { RowMenuContent(items: children) }.disabled(!item.enabled)
            }
        }
    }
}

extension RowMenuItem {
    /// Builds the menu, shows it where the click was until it closes, then drops it.
    ///
    /// On the screen, in no view: given one, AppKit makes the menu's window a
    /// child of the view's, and orders the two in front together
    /// (`_orderFrontWithParentWindow:`), so the sidebar came over its browser
    /// window's edge for about 130 ms at each right-click (measured on macOS 27.2.1).
    static func popUp(_ items: [RowMenuItem], with event: NSEvent, in view: NSView) {
        guard !items.isEmpty else { return }
        let menu = nsMenu(items)
        menu.appearance = view.effectiveAppearance
        let at = view.window?.convertPoint(toScreen: event.locationInWindow) ?? NSEvent.mouseLocation
        // Clear of the pointer, as a context menu is: at it, the first item opened highlighted.
        menu.popUp(positioning: nil, at: NSPoint(x: at.x + 2, y: at.y), in: nil)
    }

    /// The same for VoiceOver's Show Menu, which has no click: under the row
    /// when its place is known, else at the pointer.
    static func popUp(_ items: [RowMenuItem], under row: CGRect?, in view: NSView?) {
        guard !items.isEmpty else { return }
        if let row, let view {
            nsMenu(items).popUp(positioning: nil, at: NSPoint(x: row.minX + 8, y: row.maxY), in: view)
        } else {
            nsMenu(items).popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
        }
    }
}

/// Where a button's menu opens: under the view `MenuAnchorView` puts behind
/// the button, on the screen and in no view, for the reason `popUp(_:with:in:)` gives.
@MainActor
final class MenuAnchor {
    fileprivate weak var view: NSView?

    /// Builds the menu, shows it under the button until it closes, then drops it.
    func popUp(_ items: [RowMenuItem]) {
        guard !items.isEmpty else { return }
        let menu = RowMenuItem.nsMenu(items)
        guard let view, let window = view.window else {
            menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
            return
        }
        menu.appearance = view.effectiveAppearance
        let r = window.convertToScreen(view.convert(view.bounds, to: nil))
        menu.popUp(positioning: nil, at: NSPoint(x: r.minX, y: r.minY - 4), in: nil)
    }
}

/// Marks where a `MenuAnchor` opens its menu. Never takes a click.
struct MenuAnchorView: NSViewRepresentable {
    let anchor: MenuAnchor

    final class Mark: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    func makeNSView(context: Context) -> Mark {
        let v = Mark()
        anchor.view = v
        return v
    }

    func updateNSView(_ nsView: Mark, context: Context) { anchor.view = nsView }
}

/// Where each row with a menu is, in the coordinates of the list that holds
/// it, for the one `RowMenuCatcher` over that list. A right-click opens the
/// menu of the row whose place holds the point, as a menu on each row would:
/// not the row hover last reported, which can be another (hover stops being
/// reported after a rename, and lags a pointer that just moved). A place per
/// row costs a few bytes; a view per row cost 36 KB a row (issue 240).
///
/// It holds places only, never a row's menu: what holds this is held by the
/// sidebar's view, and a menu's actions hold the sidebar, so keeping them here
/// would keep the sidebar after its window closed.
final class RowMenuPlaces {
    private(set) var frames: [SidebarRowID: CGRect] = [:]
    /// Where a right-click opens no menu, the list's own included: the New
    /// Tab row, whose field has its own.
    var excluded: CGRect?
    /// The list's `RowMenuCatcher`, whose coordinates the places are in.
    weak var view: NSView?

    func set(_ id: SidebarRowID, _ frame: CGRect) { frames[id] = frame }
    /// Forgets the rows that are gone (a folder closed over them, a tab
    /// closed), so a place a row left behind never opens its menu.
    func keep(_ rows: Set<SidebarRowID>) {
        if frames.keys.contains(where: { !rows.contains($0) }) { frames = frames.filter { rows.contains($0.key) } }
    }

    /// The row under `point`: the one whose place holds it, the shortest when
    /// two do (one row sliding over another), and of those the nearest.
    func row(at point: CGPoint) -> SidebarRowID? {
        var best: (id: SidebarRowID, frame: CGRect)?
        for (id, f) in frames where f.contains(point) {
            if let b = best {
                if f.height > b.frame.height { continue }
                if f.height == b.frame.height, abs(f.midY - point.y) >= abs(b.frame.midY - point.y) { continue }
            }
            best = (id, f)
        }
        return best?.id
    }

    func isExcluded(_ point: CGPoint) -> Bool { excluded?.contains(point) ?? false }
}

extension View {
    /// A row with a menu: keeps the row's place for the list's `RowMenuCatcher`,
    /// and gives VoiceOver's Show Menu (AXShowMenu) the same menu, built then.
    func rowMenu(_ id: SidebarRowID, in places: RowMenuPlaces, space: String,
                 _ items: @escaping () -> [RowMenuItem]) -> some View {
        onGeometryChange(for: CGRect.self) { $0.frame(in: .named(space)) } action: { places.set(id, $0) }
            .accessibilityAction(.showMenu) { RowMenuItem.popUp(items(), under: places.frames[id], in: places.view) }
    }
}

/// One view over a list, for the clicks that open a menu: a right-click, or
/// a Control-click, opens the menu of the row under the pointer (`RowMenuPlaces`),
/// and between the rows the list's own when it has one. The menu is built
/// then, by AppKit, and let go when it closes (issue 240). Every other event
/// passes through to the rows below (`hitTest` is nil for them), so clicks,
/// drags, scrolling and hover are as they were.
struct RowMenuCatcher: NSViewRepresentable {
    let places: RowMenuPlaces
    /// The list's own menu, for a click on no row.
    var background: (() -> [RowMenuItem])?
    /// A row's menu, built from the sidebar as it is now.
    let items: (SidebarRowID) -> [RowMenuItem]?

    final class Catcher: NSView {
        var places: RowMenuPlaces?
        var background: (() -> [RowMenuItem])?
        var items: (SidebarRowID) -> [RowMenuItem]? = { _ in nil }
        // Top-left origin, as the list's coordinates are.
        override var isFlipped: Bool { true }

        private func opens(at local: NSPoint) -> Bool {
            guard let places, !places.isExcluded(local) else { return false }
            return places.row(at: local) != nil || background != nil
        }

        override func hitTest(_ point: NSPoint) -> NSView? {
            guard let event = NSApp.currentEvent else { return nil }
            let menuClick = switch event.type {
            case .rightMouseDown, .rightMouseUp: true
            case .leftMouseDown: event.modifierFlags.contains(.control)
            default: false
            }
            guard menuClick, frame.contains(point), opens(at: convert(point, from: superview)) else { return nil }
            return self
        }
        override func rightMouseDown(with event: NSEvent) { open(event) }
        override func rightMouseUp(with event: NSEvent) {}
        override func mouseDown(with event: NSEvent) {
            if event.modifierFlags.contains(.control) { open(event) } else { super.mouseDown(with: event) }
        }
        // Never one AppKit builds and keeps for this view.
        override func menu(for event: NSEvent) -> NSMenu? { nil }

        private func open(_ event: NSEvent) {
            let local = convert(event.locationInWindow, from: nil)
            guard let places, !places.isExcluded(local) else { return }
            let list = places.row(at: local).flatMap(items) ?? (places.row(at: local) == nil ? background?() : nil)
            guard let list else { return }
            RowMenuItem.popUp(list, with: event, in: self)
        }
    }

    func makeNSView(context: Context) -> Catcher {
        let v = Catcher()
        updateNSView(v, context: context)
        return v
    }

    func updateNSView(_ v: Catcher, context: Context) {
        v.places = places
        places.view = v
        v.background = background
        v.items = items
    }
}
