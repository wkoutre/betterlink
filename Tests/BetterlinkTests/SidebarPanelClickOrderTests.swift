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

    /// What AppKit asks a window before it has macOS carry out a click's
    /// postponed raise (`-[NSWindow _allowsOrdering]`).
    private static func allows(_ w: NSWindow) -> Bool {
        let name = NSSelectorFromString("_allowsOrdering")
        guard w.responds(to: name), let f = w.method(for: name) else { return true }
        return unsafeBitCast(f, to: (@convention(c) (NSWindow, Selector) -> Bool).self)(w, name)
    }

    /// AppKit's own raise ignores the window server's tag (Nick's clicks over
    /// Jump Desktop, 2026-12-15: over the browser for 320 ms), as the mouse
    /// goes down and, for a row, as it comes up, before the panel has the event.
    @Test func appKitMayNeverRaiseIt() {
        let was = (SidebarPanel.headless, SidebarPanel.holdPlace)
        defer { (SidebarPanel.headless, SidebarPanel.holdPlace) = was }
        SidebarPanel.headless = true
        SidebarPanel.holdPlace = { _ in }
        let panel = SidebarPanel(contentView: NSView())
        #expect(!Self.allows(panel))
        panel.order(at: .init(relation: .below, window: 1))
        #expect(!Self.allows(panel))
        #expect(panel.isVisible)
    }

    @Test func onlyOnSystemsItWasMeasuredOn() {
        #expect(WindowServer.placeHoldVerified == [27])
    }
}
