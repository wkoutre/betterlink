import Foundation
import Testing
@testable import TabSyncCore

struct SidebarPeekTests {
    private let display = CGRect(x: 0, y: 0, width: 1440, height: 900)
    /// Full screen: the window is the screen.
    private var full: CGRect { display }
    private var zone: CGRect { SidebarPeek.zone(window: full, display: display, side: .right)! }
    private var panel: CGRect { SidebarPeek.frame(window: full, width: 280, side: .right) }
    private let edge = CGPoint(x: 1439.5, y: 450)
    private let page = CGPoint(x: 700, y: 450)

    @Test func theZoneIsTheScreensEdgeOnTheSidebarsSide() {
        #expect(zone.contains(CGPoint(x: 1439.9, y: 10)))
        #expect(zone.contains(CGPoint(x: 1437.5, y: 899)))
        #expect(!zone.contains(CGPoint(x: 1430, y: 450)))
        let left = SidebarPeek.zone(window: full, display: display, side: .left)!
        #expect(left.contains(CGPoint(x: 0, y: 450)))
        #expect(!left.contains(CGPoint(x: 5, y: 450)))
    }

    /// A window with room beside it keeps its edge for resizing.
    @Test func noZoneForAWindowAwayFromTheEdge() {
        let window = CGRect(x: 100, y: 100, width: 1000, height: 700)
        #expect(SidebarPeek.zone(window: window, display: display, side: .right) == nil)
        #expect(SidebarPeek.zone(window: window, display: display, side: .left) == nil)
        // Snapped to the right half: only the right edge.
        let half = CGRect(x: 720, y: 0, width: 721, height: 875)
        #expect(SidebarPeek.zone(window: half, display: display, side: .right) != nil)
        #expect(SidebarPeek.zone(window: half, display: display, side: .left) == nil)
        // Only the window's own height.
        #expect(!SidebarPeek.zone(window: half, display: display, side: .right)!.contains(CGPoint(x: 1439.5, y: 890)))
    }

    @Test func itLiesOverThePageNeverWiderThanTheWindow() {
        #expect(panel == CGRect(x: 1160, y: 0, width: 280, height: 900))
        #expect(SidebarPeek.frame(window: full, width: 280, side: .left) == CGRect(x: 0, y: 0, width: 280, height: 900))
        #expect(SidebarPeek.frame(window: CGRect(x: 0, y: 0, width: 200, height: 300), width: 280, side: .right).width == 200)
    }

    @Test func restingOnTheEdgeBringsItAndMovingAwayTakesItBack() {
        var p = SidebarPeek()
        #expect(p.step(pointer: edge, zone: zone, panel: nil, buttonsDown: false, holding: false, now: 0) == .none)
        #expect(p.phase == .resting(since: 0))
        #expect(p.step(pointer: edge, zone: zone, panel: nil, buttonsDown: false, holding: false, now: 0.1) == .none)
        #expect(p.step(pointer: edge, zone: zone, panel: nil, buttonsDown: false, holding: false, now: 0.16) == .show)
        #expect(p.isShown)
        // Over the sidebar it stays.
        #expect(p.step(pointer: CGPoint(x: 1200, y: 300), zone: zone, panel: panel, buttonsDown: false, holding: false, now: 1) == .none)
        #expect(p.phase == .shown)
        // Off it: it lingers, then goes.
        #expect(p.step(pointer: page, zone: zone, panel: panel, buttonsDown: false, holding: false, now: 2) == .none)
        #expect(p.phase == .leaving(since: 2))
        #expect(p.step(pointer: page, zone: zone, panel: panel, buttonsDown: false, holding: false, now: 2.2) == .none)
        #expect(p.step(pointer: page, zone: zone, panel: panel, buttonsDown: false, holding: false, now: 2.31) == .hide)
        #expect(p.phase == .away)
    }

    @Test func passingOverTheEdgeDoesNotBringIt() {
        var p = SidebarPeek()
        _ = p.step(pointer: edge, zone: zone, panel: nil, buttonsDown: false, holding: false, now: 0)
        #expect(p.step(pointer: page, zone: zone, panel: nil, buttonsDown: false, holding: false, now: 0.05) == .none)
        #expect(p.phase == .away)
        // Coming back starts the rest over.
        _ = p.step(pointer: edge, zone: zone, panel: nil, buttonsDown: false, holding: false, now: 1)
        #expect(p.step(pointer: edge, zone: zone, panel: nil, buttonsDown: false, holding: false, now: 1.1) == .none)
    }

    @Test func aPressOnTheEdgeIsNoRest() {
        var p = SidebarPeek()
        _ = p.step(pointer: edge, zone: zone, panel: nil, buttonsDown: true, holding: false, now: 0)
        #expect(p.phase == .away)
        _ = p.step(pointer: edge, zone: zone, panel: nil, buttonsDown: false, holding: false, now: 1)
        #expect(p.step(pointer: edge, zone: zone, panel: nil, buttonsDown: true, holding: false, now: 1.2) == .none)
        #expect(p.phase == .away)
    }

    @Test func aSlipOffItsEdgeDoesNotTakeItAway() {
        var p = shown()
        _ = p.step(pointer: CGPoint(x: 1155, y: 450), zone: zone, panel: panel, buttonsDown: false, holding: false, now: 1)
        #expect(p.phase == .shown) // within the margin
        _ = p.step(pointer: CGPoint(x: 1100, y: 450), zone: zone, panel: panel, buttonsDown: false, holding: false, now: 2)
        #expect(p.phase == .leaving(since: 2))
        _ = p.step(pointer: CGPoint(x: 1200, y: 450), zone: zone, panel: panel, buttonsDown: false, holding: false, now: 2.2)
        #expect(p.phase == .shown)
    }

    /// A menu of its own, or a tab dragged out of it, keeps it.
    @Test func aMenuOrADragKeepsIt() {
        var p = shown()
        #expect(p.step(pointer: page, zone: zone, panel: panel, buttonsDown: false, holding: true, now: 1) == .none)
        #expect(p.step(pointer: page, zone: zone, panel: panel, buttonsDown: false, holding: true, now: 5) == .none)
        #expect(p.phase == .shown)
        #expect(p.step(pointer: page, zone: zone, panel: panel, buttonsDown: true, holding: false, now: 6) == .none)
        #expect(p.step(pointer: page, zone: zone, panel: panel, buttonsDown: true, holding: false, now: 9) == .none)
        #expect(p.phase == .shown)
    }

    @Test func noZoneMeansNoRest() {
        var p = SidebarPeek()
        _ = p.step(pointer: edge, zone: nil, panel: nil, buttonsDown: false, holding: false, now: 0)
        #expect(p.phase == .away)
    }

    @Test func itSlidesFromOutside() {
        #expect(SidebarPeek.slid(panel, side: .right, by: 24).minX == 1184)
        #expect(SidebarPeek.slid(panel, side: .left, by: 24).minX == 1136)
    }

    private func shown() -> SidebarPeek {
        var p = SidebarPeek()
        _ = p.step(pointer: edge, zone: zone, panel: nil, buttonsDown: false, holding: false, now: 0)
        _ = p.step(pointer: edge, zone: zone, panel: nil, buttonsDown: false, holding: false, now: 0.2)
        return p
    }
}
