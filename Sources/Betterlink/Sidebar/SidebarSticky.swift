import SwiftUI
import BetterlinkCore

/// How far the sidebar's list is scrolled: the top of what shows, in the
/// list's content. Set on every scroll by the scroll view itself
/// (`onScrollGeometryChange`), read only by `StickyRowStack`, so a scroll
/// redraws that and not the whole sidebar.
@Observable
final class ListScroll {
    var top: CGFloat = 0
    /// How tall the part of the list that shows is. Read when a row is
    /// scrolled to, never drawn from, so it redraws nothing.
    @ObservationIgnored var visible: CGFloat = 0
}

/// The New Tab row and the window's tabs under it (#39): the row scrolls with
/// the list until it reaches the top, then stays there while the tabs scroll
/// on under it, so a new tab is always one click away. The tabs are cut off
/// at the row's bottom edge rather than drawn behind it: the sidebar's
/// backdrop is the panel's own blur and tint, which a row can't copy.
///
/// The row is laid out over the stack, `held` down from the top, rather than
/// moved with an offset: SwiftUI drops a drag on a view where layout put it,
/// so an offset row's "Drag here to save" took nothing and the tab row under
/// it took the drop (live test of #167). Where the stack is comes from the
/// stack itself, never from the row it moves, which would feed the row's own
/// move back into where it is held. How far the list is scrolled comes from
/// the scroll view (`ListScroll`): on macOS a scroll moves the clip view, not
/// the layout, so measuring against the scroll view missed most scrolls.
struct StickyRowStack<Row: View, Below: View>: View {
    let scroll: ListScroll
    /// The list's content (`coordinateSpace(.named(_:))` on it, not on the scroll view).
    let content: String
    let rowHeight: CGFloat
    let spacing: CGFloat
    @ViewBuilder let row: Row
    @ViewBuilder let below: Below

    /// Where the stack is in the list's content.
    @State private var place = CGRect.zero

    var body: some View {
        let held = Self.held(scrolledTo: scroll.top, stackTop: place.minY, stackHeight: place.height, rowHeight: rowHeight)
        VStack(alignment: .leading, spacing: spacing) {
            // The row's place in the list.
            Color.clear.frame(height: rowHeight)
            below
                .mask(alignment: .top) {
                    // Room around the sides and below for what a row draws past its edge.
                    Rectangle()
                        .padding(.top, Self.cut(held: held, spacing: spacing))
                        .padding(.horizontal, -40)
                        .padding(.bottom, -40)
                }
        }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(content)) } action: { place = $0 }
        .overlay(alignment: .top) {
            row
                .frame(height: rowHeight)
                .padding(.top, held)
                // Read first, where it shows at rest, not after every tab.
                .accessibilitySortPriority(1)
        }
        .accessibilityElement(children: .contain)
    }

    /// How far the row is held down from its place: as far as the list is
    /// scrolled past the stack's top, and never past the stack's bottom.
    static func held(scrolledTo top: CGFloat, stackTop: CGFloat, stackHeight: CGFloat, rowHeight: CGFloat) -> CGFloat {
        min(max(0, top - stackTop), max(0, stackHeight - rowHeight))
    }

    /// How much of the top of the rows under the held row is hidden: its
    /// bottom is `held - spacing` into them.
    static func cut(held: CGFloat, spacing: CGFloat) -> CGFloat { max(0, held - spacing) }

    /// Where to scroll a row under the held New Tab row so it shows just below
    /// it: `nil` when a plain scroll to the row does (it is lower down, or
    /// shows already). Otherwise the anchor that puts the row's top
    /// `clearance` below the top of what shows: `scrollTo` lines up the same
    /// point of the row and of the visible part, so the row's top lands at
    /// `y × (visible − row height)`.
    ///
    /// A plain scroll up to a row put it at the very top, behind the held row
    /// (live test of #167).
    static func anchor(for row: CGRect, scrolledTo top: CGFloat, visible: CGFloat, clearance: CGFloat) -> UnitPoint? {
        guard row.minY < top + clearance, visible > row.height + clearance else { return nil }
        return UnitPoint(x: 0.5, y: clearance / (visible - row.height))
    }
}

/// Where each tab and group row is in the list's content, for scrolling one
/// into view under the held New Tab row (`StickyRowStack.anchor`). A row's
/// place changes with layout, not with scrolling, and nothing draws from
/// this, so keeping it up to date redraws nothing.
final class RowPlaces {
    private(set) var frames: [SidebarRowID: CGRect] = [:]
    func set(_ id: SidebarRowID, _ frame: CGRect) { frames[id] = frame }
    /// Forgets the rows that are gone (their tab closed, their group closed over them).
    func keep(_ rows: [SidebarRowID]) {
        let shown = Set(rows)
        frames = frames.filter { shown.contains($0.key) }
    }
}

extension View {
    /// Names a row for `ScrollViewReader.scrollTo` and keeps its place in `places`.
    func sidebarRow(_ id: SidebarRowID, in places: RowPlaces, space: String) -> some View {
        self.id(id)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(space)) } action: { places.set(id, $0) }
    }
}
