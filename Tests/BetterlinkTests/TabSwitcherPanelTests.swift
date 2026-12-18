import CoreGraphics
import Testing
@testable import Betterlink

/// Where the tab switcher opens. Seen on MAC-MINI-16 (PR 261): a 1120 pt
/// Chrome with its 280 pt sidebar beside it showed five cards (1240 pt) at
/// the screen's left edge, centered on the browser alone and pushed back on.
@MainActor struct TabSwitcherPanelTests {
    typealias M = TabSwitcherPanel.Metrics
    let screen = CGRect(x: 0, y: 0, width: 1512, height: 944)

    @Test func itCentersOnTheBrowserWithItsSidebar() {
        let pair = CGRect(x: 17, y: 40, width: 1400, height: 860) // browser 17...1137 + sidebar to 1417
        let f = TabSwitcherPanel.frame(over: pair, visible: screen, cards: 5)
        #expect(f.width == M.panelWidth(cards: 5))
        #expect(abs(f.midX - pair.midX) < 0.5, "midX \(f.midX), window's \(pair.midX)")
        #expect(abs(f.midY - pair.midY) < 0.5)
    }

    @Test func itStaysOnTheScreen() {
        let nearEdge = CGRect(x: -300, y: 40, width: 600, height: 860)
        let f = TabSwitcherPanel.frame(over: nearEdge, visible: screen, cards: 5)
        #expect(f.minX == screen.minX)
        #expect(f.maxX <= screen.maxX)
    }

    @Test func manyTabsAreAsWideAsNinetyPercentOfTheScreen() {
        let f = TabSwitcherPanel.frame(over: screen, visible: screen, cards: 40)
        #expect(f.width <= screen.width * 0.9)
        #expect(f.width == M.panelWidth(cards: M.cardsFitting(screen.width * 0.9)))
    }
}
