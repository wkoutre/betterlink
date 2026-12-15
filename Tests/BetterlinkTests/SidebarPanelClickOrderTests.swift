import AppKit
import Testing
@testable import Betterlink

/// A click never brings the sidebar in front of its browser window: the window
/// server is told to leave the panel where it is each time it is ordered in.
/// (That macOS heeds it shows only live: `WindowServer.holdPlaceWhenClicked`.)
@MainActor @Suite(.serialized) struct SidebarPanelClickOrderTests {
    private func told(_ act: (SidebarPanel) -> Void) -> Int {
        let was = (SidebarPanel.headless, SidebarPanel.holdPlace)
        defer { (SidebarPanel.headless, SidebarPanel.holdPlace) = was }
        SidebarPanel.headless = true
        var n = 0
        SidebarPanel.holdPlace = { _ in n += 1 }
        act(SidebarPanel(contentView: NSView()))
        return n
    }

    @Test func toldEachTimeItIsOrderedIn() {
        #expect(told { $0.order(at: .init(relation: .below, window: 1)) } == 1)
        #expect(told { $0.showNow(at: .init(relation: .below, window: 1)) } == 1)
        // Out and in again, as after a click that gives the keyboard back.
        #expect(told { $0.order(at: .init(relation: .below, window: 1)); $0.reenter(at: .init(relation: .below, window: 1)) } == 2)
    }

    @Test func notToldAsItGoes() {
        #expect(told { $0.order(.out, relativeTo: 0) } == 0)
    }

    @Test func onlyOnSystemsItWasMeasuredOn() {
        #expect(WindowServer.placeHoldVerified == [27])
    }
}
