import AppKit
import Testing
@testable import Betterlink

/// The sidebar is part of its browser window: Mission Control and App Exposé
/// never show it as a betterlink window of its own.
@MainActor @Suite struct SidebarPanelCollectionTests {
    @Test func missionControlAndExposeLeaveItOut() {
        let panel = SidebarPanel(contentView: NSView())
        #expect(panel.collectionBehavior == SidebarPanel.collection)
        #expect(panel.collectionBehavior.contains(.transient))
        #expect(!panel.collectionBehavior.contains(.managed))
        #expect(!panel.collectionBehavior.contains(.stationary))
        // Not on every Space, and never in the window cycle.
        #expect(!panel.collectionBehavior.contains(.canJoinAllSpaces))
        #expect(panel.collectionBehavior.contains(.ignoresCycle))
        #expect(panel.collectionBehavior.contains(.fullScreenNone))
        // Among the normal windows, beside its browser window.
        #expect(panel.level == .normal)
    }
}
