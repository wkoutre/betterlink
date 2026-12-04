import SwiftUI
import Testing
@testable import Betterlink
import BetterlinkCore

@Suite struct StickyRowStackTests {
    private typealias Stack = StickyRowStack<EmptyView, EmptyView>

    @Test func theRowIsHeldOnlyOnceTheListIsScrolledPastIt() {
        // The stack starts 300 pt into the list and is 2000 pt tall; the row is 30.
        func held(_ top: CGFloat) -> CGFloat { Stack.held(scrolledTo: top, stackTop: 300, stackHeight: 2000, rowHeight: 30) }
        #expect(held(0) == 0)
        #expect(held(299) == 0)
        #expect(held(307) == 7)
        #expect(held(1300) == 1000)
        // Back at the top: in its place again.
        #expect(held(0) == 0)
    }

    @Test func theRowNeverLeavesTheBottomOfItsStack() {
        // A short stack scrolled past its end (the list's bottom margin): the
        // row stops at the stack's last 30 pt.
        #expect(Stack.held(scrolledTo: 900, stackTop: 300, stackHeight: 100, rowHeight: 30) == 70)
        #expect(Stack.held(scrolledTo: 900, stackTop: 300, stackHeight: 10, rowHeight: 30) == 0)
    }

    @Test func theTabsAreCutOnlyUnderTheHeldRow() {
        #expect(Stack.cut(held: 0, spacing: 8) == 0)
        #expect(Stack.cut(held: 5, spacing: 8) == 0)
        // Held 100 pt: the row's bottom is 92 pt into the tabs.
        #expect(Stack.cut(held: 100, spacing: 8) == 92)
    }

    @Test func aRowScrolledToFromBelowTheTopLandsUnderTheHeldRow() throws {
        // 600 pt show, scrolled to 1000; the held row and its spacing take 38.
        let row = CGRect(x: 0, y: 700, width: 200, height: 30)
        let a = try #require(Stack.anchor(for: row, scrolledTo: 1000, visible: 600, clearance: 38))
        // scrollTo lines up y of the row with y of what shows: the row's top lands 38 down.
        let rowTopOnScreen = a.y * 600 - a.y * row.height
        #expect(abs(rowTopOnScreen - 38) < 0.001)
        // Partly under the held row counts too.
        #expect(Stack.anchor(for: CGRect(x: 0, y: 1020, width: 200, height: 30), scrolledTo: 1000, visible: 600, clearance: 38) != nil)
    }

    @Test func aRowBelowOrShowingScrollsAsBefore() {
        // Just under the held row: shows already.
        #expect(Stack.anchor(for: CGRect(x: 0, y: 1038, width: 200, height: 30), scrolledTo: 1000, visible: 600, clearance: 38) == nil)
        // Lower down: a plain scroll brings it up from the bottom.
        #expect(Stack.anchor(for: CGRect(x: 0, y: 2000, width: 200, height: 30), scrolledTo: 1000, visible: 600, clearance: 38) == nil)
        // The list scrolled to the top: no row is held over the tabs.
        #expect(Stack.anchor(for: CGRect(x: 0, y: 338, width: 200, height: 30), scrolledTo: 0, visible: 600, clearance: 38) == nil)
    }

    @Test func rowPlacesForgetRowsThatAreGone() {
        let places = RowPlaces()
        places.set(.tab(1), CGRect(x: 0, y: 10, width: 1, height: 1))
        places.set(.tab(2), CGRect(x: 0, y: 20, width: 1, height: 1))
        places.keep([.tab(2)])
        #expect(places.frames[.tab(1)] == nil)
        #expect(places.frames[.tab(2)] != nil)
    }
}
