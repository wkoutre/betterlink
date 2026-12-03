import SwiftUI

/// The New Tab row and the window's tabs under it (#39): the row scrolls with
/// the list until it reaches the top, then stays there while the tabs scroll
/// on under it, so a new tab is always one click away. The tabs are cut off
/// at the row's bottom edge rather than drawn behind it: the sidebar's
/// backdrop is the panel's own blur and tint, which a row can't copy.
///
/// Its own view, so a scroll redraws only this and not the whole sidebar.
struct StickyRowStack<Row: View, Below: View>: View {
    /// The scroll view's coordinate space (`coordinateSpace(.named(_:))`).
    let space: String
    let spacing: CGFloat
    @ViewBuilder let row: Row
    @ViewBuilder let below: Below

    /// How far the row is held down from where it would have scrolled to.
    @State private var held: CGFloat = 0

    var body: some View {
        VStack(alignment: .leading, spacing: spacing) {
            row
                // Only past the top does this change, so scrolling elsewhere costs nothing.
                .onGeometryChange(for: CGFloat.self) { max(0, -$0.frame(in: .named(space)).minY) } action: { held = $0 }
                .offset(y: held)
                .zIndex(1)
            below
                .mask(alignment: .top) {
                    // Rows reach the top of the view only under the held row:
                    // its bottom is `held - spacing` into them. Room around
                    // the sides and below for what a row draws past its edge.
                    Rectangle()
                        .padding(.top, Self.cut(held: held, spacing: spacing))
                        .padding(.horizontal, -40)
                        .padding(.bottom, -40)
                }
        }
    }

    /// How much of the top of the rows under the held row is hidden.
    static func cut(held: CGFloat, spacing: CGFloat) -> CGFloat { max(0, held - spacing) }
}

extension View {
    /// Names a row for `ScrollViewReader.scrollTo` with `clearance` more room
    /// above it, so a row scrolled to from below lands under the held New Tab
    /// row rather than behind it. Scrolled to from above, it lands at the
    /// bottom edge as before.
    func scrollID<ID: Hashable>(_ id: ID, clearance: CGFloat) -> some View {
        background { Color.clear.padding(.top, -clearance).id(id) }
    }
}
