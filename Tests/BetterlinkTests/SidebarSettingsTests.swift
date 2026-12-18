import BetterlinkCore
import Foundation
import TabSyncCore
import Testing
@testable import Betterlink

struct SidebarSettingsTests {
    private func suite() -> UserDefaults {
        let name = "SidebarSettingsTests-\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name)!
        d.removePersistentDomain(forName: name)
        return d
    }

    @Test func nothingSavedIsTheDefaults() {
        let s = SidebarSettings.load(suite())
        #expect(s.browsers == nil)
        #expect(!s.enabled)
        #expect(s.side == .right)
        #expect(s.takeOverTabs && s.peekOnEdge && !s.switchToOpenTab && !s.newTabsFirst)
        #expect(s.shortcut == .sidebarDefault && s.findShortcut == .findTabDefault)
        #expect(s.tabPreviews, "Previous Tab and Next Tab show the tab switcher until turned off")
    }

    // `betterlink sidebar settings set --enabled on --browsers chrome` writes
    // both before the app reloads: both are read in one go, so applying the
    // browsers (which saves the app's other settings) can't put enabled back.
    @Test func everySettingTheCommandWritesIsReadAtOnce() {
        let d = suite()
        d.set(true, forKey: "sidebar.enabled")
        d.set(["com.google.Chrome"], forKey: "sidebar.browsers")
        d.set("left", forKey: "sidebar.side")
        d.set(false, forKey: "sidebar.takeOverTabs")
        d.set(false, forKey: "sidebar.peek")
        d.set(true, forKey: RoutedTab.defaultsKey)
        d.set(true, forKey: "sidebar.newTabsFirst")
        d.set(false, forKey: SidebarSettings.tabPreviewsKey)
        let s = SidebarSettings.load(d)
        // What the app does next (save()) can't change what was read.
        d.set(false, forKey: "sidebar.enabled")
        #expect(s.enabled)
        #expect(s.browsers == ["com.google.Chrome"])
        #expect(s.side == .left)
        #expect(!s.takeOverTabs && !s.peekOnEdge && s.switchToOpenTab && s.newTabsFirst)
        #expect(!s.tabPreviews)
    }
}
