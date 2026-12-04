import SwiftUI

/// How far the sidebar's list is scrolled: the top of what shows, in the
/// list's content. Set on every scroll by the scroll view itself
/// (`onScrollGeometryChange`), read only by `StickyRowStack`, so a scroll
/// redraws that and not the whole sidebar.
@Observable
final class ListScroll {
    var top: CGFloat = 0
}

/// The New Tab row and the window's tabs under it (#39): the row scrolls with
/// the list until it reaches the top, then stays there while the tabs scroll
/// on under it, so a new tab is always one click away. The tabs are cut off
/// at the row's bottom edge rather than drawn behind it: the sidebar's
/// backdrop is the panel's own blur and tint, which a row can't copy.
///
/// Where the row sits in the list is measured by layout, which a scroll never
/// changes; how far the list is scrolled comes from the scroll view
/// (`ListScroll`). Measuring the row against the scroll view instead missed
/// most scrolls: on macOS a scroll moves the clip view, not the layout, so
/// the row was held at a stale place (live test of #167).
struct StickyRowStack<Row: View, Below: View>: View {
    let scroll: ListScroll
    /// The list's content (`coordinateSpace(.named(_:))` on it, not on the scroll view).
    let content: String
    let spacing: CGFloat
    @ViewBuilder let row: Row
    @ViewBuilder let below: Below

    /// Where the row's top is in the list's content.
    @State private var rowTop: CGFloat = 0

    var body: some View {
        let held = Self.held(scrolledTo: scroll.top, rowTop: rowTop)
        VStack(alignment: .leading, spacing: spacing) {
            row
                .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named(content)).minY } action: { rowTop = $0 }
                .offset(y: held)
                .zIndex(1)
            below
                .mask(alignment: .top) {
                    // Room around the sides and below for what a row draws past its edge.
                    Rectangle()
                        .padding(.top, Self.cut(held: held, spacing: spacing))
                        .padding(.horizontal, -40)
                        .padding(.bottom, -40)
                }
        }
    }

    /// How far the row is held down from its place: as far as the list is
    /// scrolled past it.
    static func held(scrolledTo top: CGFloat, rowTop: CGFloat) -> CGFloat { max(0, top - rowTop) }

    /// How much of the top of the rows under the held row is hidden: its
    /// bottom is `held - spacing` into them.
    static func cut(held: CGFloat, spacing: CGFloat) -> CGFloat { max(0, held - spacing) }
}

extension View {
    /// Names a row for `ScrollViewReader.scrollTo` with `clearance` more room
    /// above it, so a row scrolled to from below lands under the held New Tab
    /// row rather than behind it; scrolled to from above, it lands at the
    /// bottom edge as before. The named view is the row with `clearance` of
    /// padding on top, laid out `clearance` higher, so the row itself stays
    /// where it was. (An id on a background view was not what the scroll
    /// went to, live test of #167.)
    func scrollID<ID: Hashable>(_ id: ID, clearance: CGFloat) -> some View {
        padding(.top, clearance).id(id).padding(.top, -clearance)
    }
}
