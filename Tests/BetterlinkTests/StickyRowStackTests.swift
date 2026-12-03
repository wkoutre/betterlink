import SwiftUI
import Testing
@testable import Betterlink

@Suite struct StickyRowStackTests {
    private typealias Stack = StickyRowStack<EmptyView, EmptyView>

    @Test func theTabsAreCutOnlyUnderTheHeldRow() {
        // Not scrolled to it: nothing hidden.
        #expect(Stack.cut(held: 0, spacing: 8) == 0)
        // Held less than the gap between them: still nothing.
        #expect(Stack.cut(held: 5, spacing: 8) == 0)
        // Held 100 pt: the row's bottom is 92 pt into the tabs.
        #expect(Stack.cut(held: 100, spacing: 8) == 92)
    }
}
