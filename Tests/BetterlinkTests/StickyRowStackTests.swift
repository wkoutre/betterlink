import SwiftUI
import Testing
@testable import Betterlink

@Suite struct StickyRowStackTests {
    private typealias Stack = StickyRowStack<EmptyView, EmptyView>

    @Test func theRowIsHeldOnlyOnceTheListIsScrolledPastIt() {
        // The row's top is 300 pt into the list.
        #expect(Stack.held(scrolledTo: 0, rowTop: 300) == 0)
        #expect(Stack.held(scrolledTo: 299, rowTop: 300) == 0)
        #expect(Stack.held(scrolledTo: 307, rowTop: 300) == 7)
        #expect(Stack.held(scrolledTo: 1300, rowTop: 300) == 1000)
        // Back at the top: in its place again.
        #expect(Stack.held(scrolledTo: 0, rowTop: 300) == 0)
    }

    @Test func theTabsAreCutOnlyUnderTheHeldRow() {
        #expect(Stack.cut(held: 0, spacing: 8) == 0)
        #expect(Stack.cut(held: 5, spacing: 8) == 0)
        // Held 100 pt: the row's bottom is 92 pt into the tabs.
        #expect(Stack.cut(held: 100, spacing: 8) == 92)
    }
}
