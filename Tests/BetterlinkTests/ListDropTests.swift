import AppKit
import SwiftUI
import Testing
@testable import Betterlink

/// The saved rows and the tab rows each have one drop target for the whole
/// list (`ListDrop`), which finds the row under the drag from the places the
/// rows keep (`DropPlaces`).
@MainActor @Suite struct ListDropTests {
    private let a = UUID(), b = UUID(), c = UUID()

    @Test func theRowUnderThePointIsTheOneWhoseFrameHoldsIt() throws {
        let frames = [a: CGRect(x: 0, y: 0, width: 200, height: 28),
                      b: CGRect(x: 0, y: 29, width: 200, height: 28),
                      c: CGRect(x: 0, y: 58, width: 200, height: 28)]
        #expect(DropPlaces.row(at: CGPoint(x: 10, y: 5), in: frames)?.id == a)
        #expect(DropPlaces.row(at: CGPoint(x: 10, y: 40), in: frames)?.id == b)
        #expect(DropPlaces.row(at: CGPoint(x: 10, y: 85), in: frames)?.id == c)
        // Between two rows, and past the last: none, as when each row was its own target.
        #expect(DropPlaces.row(at: CGPoint(x: 10, y: 28.5), in: frames) == nil)
        #expect(DropPlaces.row(at: CGPoint(x: 10, y: 90), in: frames) == nil)
        // Where it lands in that row comes from the row's own frame.
        let hit = try #require(DropPlaces.row(at: CGPoint(x: 10, y: 40), in: frames))
        #expect(DropZone.at(40 - hit.frame.minY, extent: hit.frame.height, canHold: true) == .into)
        #expect(DropZone.at(30 - hit.frame.minY, extent: hit.frame.height, canHold: false) == .before)
    }

    @Test func aShorterRowOverATallerOneTakesTheDrop() {
        // A folder's emoji grid row sliding over: the shorter row is the one under the pointer.
        let frames = [a: CGRect(x: 0, y: 0, width: 200, height: 120), b: CGRect(x: 0, y: 30, width: 200, height: 28)]
        #expect(DropPlaces.row(at: CGPoint(x: 10, y: 40), in: frames)?.id == b)
        #expect(DropPlaces.row(at: CGPoint(x: 10, y: 10), in: frames)?.id == a)
    }

    @Test func aRowThatIsGoneLeavesNoPlaceBehind() {
        let places = DropPlaces()
        places.set(a, CGRect(x: 0, y: 0, width: 200, height: 28))
        places.set(b, CGRect(x: 0, y: 29, width: 200, height: 28))
        // b's folder closed: c slid up to where b was.
        places.keep([a, c])
        places.set(c, CGRect(x: 0, y: 29, width: 200, height: 28))
        #expect(!places.holds(b))
        #expect(DropPlaces.row(at: CGPoint(x: 10, y: 40), in: places.frames)?.id == c)
    }

    /// Rows nested at any depth keep their place in the list's own
    /// coordinates, which are the ones the drop is reported in.
    @Test func rowsKeepTheirPlacesInTheListsCoordinates() {
        let places = DropPlaces()
        var target: DropTarget?
        let binding = Binding(get: { target }, set: { target = $0 })
        let list = VStack(alignment: .leading, spacing: 1) {
            Color.clear.frame(height: 28).dropPlace(a, in: places, space: "list")
            VStack(alignment: .leading, spacing: 1) {
                Color.clear.frame(height: 28).dropPlace(b, in: places, space: "list")
                Color.clear.frame(height: 28).padding(.leading, 12).dropPlace(c, in: places, space: "list")
            }
        }
        .modifier(ListDropModifier(places: places, space: "list", color: .blue, target: binding,
                                   canHold: { _ in false }, allowed: { _, _ in true }, perform: { _, _, _ in }))
        let host = NSHostingView(rootView: VStack(spacing: 0) { Color.clear.frame(height: 50); list }.frame(width: 200))
        host.frame = CGRect(x: 0, y: 0, width: 200, height: 200)
        for _ in 0..<3 {
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        #expect(places.frames[a]?.minY == 0)
        #expect(places.frames[b]?.minY == 29)
        #expect(places.frames[c]?.minY == 58)
        #expect(places.frames[c]?.height == 28)
    }
}
