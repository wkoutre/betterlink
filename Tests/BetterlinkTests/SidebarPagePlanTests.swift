import Testing
@testable import Betterlink

/// The Sidebar page's order, and what it shows while the sidebar is off.
/// SidebarPage draws its sections and the Sidebar section's rows from this
/// plan, in this order.
@Suite struct SidebarPagePlanTests {
    private let flags = [true, false]

    @Test func theSidebarSectionAndItsSwitchComeFirst() {
        for enabled in flags {
            let plan = SidebarPagePlan(enabled: enabled)
            #expect(plan.sections.first == .sidebar)
            #expect(plan.rows.first == .show)
        }
    }

    /// In the order someone sets it up: on, browsers, how tabs behave, how it
    /// looks, then keys, then imports. Browsers come right after the switch,
    /// never under the shortcuts.
    @Test func onFollowsTheOrderOfSettingItUp() {
        #expect(SidebarPagePlan(enabled: true).sections
            == [.sidebar, .browsers, .tabs, .appearance, .shortcuts, .tabShortcuts, .shortcutNotes, .imports])
    }

    /// Off, the switch is all there is, whatever else is true of this Mac.
    @Test func offShowsOnlyTheSwitch() {
        for apart in flags {
            for corners in flags {
                for trusted in flags {
                    let plan = SidebarPagePlan(enabled: false, canTellWindowsApart: apart, readsWindowCorners: corners, trusted: trusted)
                    #expect(plan.sections == [.sidebar])
                    #expect(plan.rows == [.show])
                    #expect(!plan.cornersNote)
                }
            }
        }
    }

    /// The Sidebar section holds where the sidebar sits and how to reach it;
    /// every shortcut is in a section of its own.
    @Test func onShowsWhereItSitsUnderTheSwitch() {
        #expect(SidebarPagePlan(enabled: true).rows == [.show, .side, .peekOnEdge])
    }

    /// What is wrong on this Mac sits between the switch and the settings,
    /// and only what is wrong. The corner note is information, not a fault
    /// to fix, so it is the section's footer.
    @Test func onSaysWhatThisMacIsMissing() {
        #expect(SidebarPagePlan(enabled: true, trusted: false).rows == [.show, .accessibility, .side, .peekOnEdge])
        #expect(SidebarPagePlan(enabled: true, canTellWindowsApart: false).rows == [.show, .windowsWarning, .side, .peekOnEdge])
        #expect(SidebarPagePlan(enabled: true, readsWindowCorners: false).rows == [.show, .side, .peekOnEdge])
        #expect(SidebarPagePlan(enabled: true, readsWindowCorners: false).cornersNote)
        #expect(!SidebarPagePlan(enabled: true).cornersNote)
        #expect(SidebarPagePlan(enabled: true, canTellWindowsApart: false, readsWindowCorners: false, trusted: false).rows
            == [.show, .windowsWarning, .accessibility, .side, .peekOnEdge])
    }

    /// The page animates when its plan changes, so the plan changes exactly
    /// when the page does.
    @Test func thePlanChangesWithTheSwitch() {
        #expect(SidebarPagePlan(enabled: true) != SidebarPagePlan(enabled: false))
        #expect(SidebarPagePlan(enabled: true) == SidebarPagePlan(enabled: true))
    }
}
