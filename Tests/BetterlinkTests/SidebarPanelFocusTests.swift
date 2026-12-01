import AppKit
import Testing
@testable import Betterlink

/// Placing the sidebar never hands the keyboard to a view in it: AppKit's
/// pick of the first key view as the panel is ordered in is refused, so the
/// list's cursor ring never shows on the first row while the person types in
/// the browser (Nick, 2026-12-01).
@MainActor @Suite(.serialized) struct SidebarPanelFocusTests {
    /// A view that takes the keyboard, as the list's keyboard stop does.
    final class Stop: NSView {
        override var acceptsFirstResponder: Bool { true }
        override var canBecomeKeyView: Bool { true }
    }

    private func panel() -> (SidebarPanel, Stop) {
        let content = NSView(frame: NSRect(x: 0, y: 0, width: 200, height: 400))
        let stop = Stop(frame: NSRect(x: 0, y: 0, width: 200, height: 400))
        content.addSubview(stop)
        return (SidebarPanel(contentView: content), stop)
    }

    @Test func orderingInGivesNoViewTheKeyboard() {
        // Headless, as SidebarGuardTests leave it: no panel shows on the Mac running the tests.
        SidebarPanel.headless = true
        let (panel, stop) = panel()
        var took: Bool?
        // Where AppKit picks the first key view on a real order.
        panel.ordering = { p in took = p.makeFirstResponder(stop) }
        panel.order(.below, relativeTo: 0)
        #expect(took == false)
        #expect(panel.firstResponder !== stop)
        // Moved among the windows again while open: still nothing.
        panel.order(.above, relativeTo: 0)
        #expect(panel.firstResponder !== stop)
    }

    @Test func outsideAnOrderTheViewStillTakesTheKeyboard() {
        // Headless, as SidebarGuardTests leave it: no panel shows on the Mac running the tests.
        SidebarPanel.headless = true
        let (panel, stop) = panel()
        // A click or Tab asks outside any order.
        #expect(panel.makeFirstResponder(stop))
        #expect(panel.firstResponder === stop)
        // Giving the keyboard up is never refused, in an order or not.
        var gaveUp: Bool?
        panel.ordering = { p in gaveUp = p.makeFirstResponder(nil) }
        panel.order(.below, relativeTo: 0)
        #expect(gaveUp == true)
    }

    @Test func onlyATakeWhilePlacedAndNotKeyIsRefused() {
        let (panel, stop) = panel()
        #expect(SidebarPanel.refusesFocus(placing: true, key: false, to: stop, window: panel))
        #expect(!SidebarPanel.refusesFocus(placing: true, key: true, to: stop, window: panel))
        #expect(!SidebarPanel.refusesFocus(placing: false, key: false, to: stop, window: panel))
        #expect(!SidebarPanel.refusesFocus(placing: true, key: false, to: nil, window: panel))
        #expect(!SidebarPanel.refusesFocus(placing: true, key: false, to: panel, window: panel))
    }
}
