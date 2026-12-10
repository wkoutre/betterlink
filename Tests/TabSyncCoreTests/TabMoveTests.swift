import Testing
@testable import TabSyncCore

struct TabMoveTests {
    // Tabs a b c d e at 0...4.
    @Test func movingRightLandsWhereItWasDropped() {
        #expect(TabMove.index(moving: 0, nextTo: 3, after: false) == 2) // a before d: b c a d e
        #expect(TabMove.index(moving: 0, nextTo: 3, after: true) == 3)  // a after d: b c d a e
        #expect(TabMove.index(moving: 1, nextTo: 4, after: true) == 4)  // b to the end
    }

    @Test func movingLeftLandsWhereItWasDropped() {
        #expect(TabMove.index(moving: 4, nextTo: 0, after: false) == 0) // e first
        #expect(TabMove.index(moving: 4, nextTo: 1, after: false) == 1) // e before b
        #expect(TabMove.index(moving: 3, nextTo: 0, after: true) == 1)  // d after a
    }

    @Test func droppingNextToItselfDoesNothing() {
        #expect(TabMove.index(moving: 2, nextTo: 2, after: false) == nil)
        #expect(TabMove.index(moving: 2, nextTo: 2, after: true) == nil)
        #expect(TabMove.index(moving: 2, nextTo: 1, after: true) == nil) // already right after b
        #expect(TabMove.index(moving: 2, nextTo: 3, after: false) == nil) // already right before d
    }
}

/// `TabMove.steps`, checked by playing its moves as the browser does.
struct TabMoveStepsTests {
    func play(_ order: [Int], _ steps: [(tab: Int, index: Int)]) -> [Int] {
        var now = order
        for s in steps {
            now.removeAll { $0 == s.tab }
            now.insert(s.tab, at: s.index)
        }
        return now
    }

    @Test func movesTabsTogetherToTheGap() {
        let order = [1, 2, 3, 4, 5, 6]
        #expect(play(order, TabMove.steps([5, 2], to: 0, in: order)) == [5, 2, 1, 3, 4, 6])
        #expect(play(order, TabMove.steps([1, 6], to: 3, in: order)) == [2, 3, 1, 6, 4, 5])
        #expect(play(order, TabMove.steps([2, 3], to: 6, in: order)) == [1, 4, 5, 6, 2, 3])
        #expect(play(order, TabMove.steps([4], to: 2, in: order)) == [1, 2, 4, 3, 5, 6])
    }

    @Test func leavesTabsAlreadyInPlace() {
        let order = [1, 2, 3, 4]
        #expect(TabMove.steps([2, 3], to: 1, in: order).isEmpty)
        #expect(TabMove.steps([2, 3], to: 2, in: order).isEmpty)
        #expect(TabMove.steps([4], to: 4, in: order).isEmpty)
    }

    @Test func skipsTabsThatAreGone() {
        let order = [1, 2, 3]
        #expect(play(order, TabMove.steps([9, 3, 3], to: 0, in: order)) == [3, 1, 2])
    }

    @Test func everyGapAndPickGivesTheRightOrder() {
        let order = [10, 11, 12, 13, 14]
        for mask in 1..<(1 << order.count) {
            let picked = order.indices.filter { mask & (1 << $0) != 0 }.map { order[$0] }
            for gap in 0...order.count {
                let left = order[..<gap].filter { !picked.contains($0) }
                let right = order[gap...].filter { !picked.contains($0) }
                #expect(play(order, TabMove.steps(picked.reversed(), to: gap, in: order)) == left + picked.reversed() + right)
            }
        }
    }
}
