import Foundation
import Testing
@testable import TabSyncCore

struct SetupGuideTests {
    private func guide(helper: Bool, running: Bool = true, _ sessions: [(name: String?, version: String?)] = []) -> TabsSetupGuide {
        TabsSetupGuide(helperSetUp: helper, connections: ExtensionConnections(running: running, sessions: sessions, folderVersion: "0.4.0"))
    }

    @Test func startsAtTheHelperFile() {
        let g = guide(helper: false)
        #expect(g.current == .helper)
        #expect(TabsSetupGuide.Step.allCases.map(g.status) == [.current, .later, .later])
    }

    @Test func withTheHelperItWaitsForTheExtension() {
        let g = guide(helper: true)
        #expect(g.current == .addExtension)
        #expect(TabsSetupGuide.Step.allCases.map(g.status) == [.done, .current, .later])
        #expect(g.connectLine(browser: "Google Chrome").hasPrefix("Waiting for the extension"))
    }

    @Test func aClosedBrowserIsAskedToOpen() {
        let g = guide(helper: true, running: false)
        #expect(g.current == .addExtension)
        #expect(g.connectLine(browser: "Brave Browser") == "Open Brave Browser. Each profile the extension connects in shows here.")
    }

    @Test func aConnectionFinishesIt() {
        let g = guide(helper: true, [("Work", "0.4.0")])
        #expect(g.current == nil)
        #expect(TabsSetupGuide.Step.allCases.map(g.status) == [.done, .done, .done])
        #expect(g.connectLine(browser: "Google Chrome") == "Connected: Work (0.4.0).")
    }

    @Test func anOlderCopyStopsAtTheLastStep() {
        let g = guide(helper: true, [("Work", "0.3.0")])
        #expect(g.current == .connect)
        #expect(TabsSetupGuide.Step.allCases.map(g.status) == [.done, .done, .current])
        #expect(g.connectLine(browser: "Google Chrome").contains("Reload the Tabs extension"))
    }

    // A browser that connected before its helper file went stale: the file
    // comes first, and the connection still reads as done, not greyed out.
    @Test func theHelperFileComesFirstEvenWhenConnected() {
        let g = guide(helper: false, [("Work", "0.4.0")])
        #expect(g.current == .helper)
        #expect(TabsSetupGuide.Step.allCases.map(g.status) == [.current, .done, .done])
    }
}
