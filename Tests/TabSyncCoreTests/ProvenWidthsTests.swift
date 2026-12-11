import CoreGraphics
import Testing
@testable import TabSyncCore

@Suite struct ProvenWidthsTests {
    @Test func aWidthIsAllowedOnceAWindowOfThatBrowserWasSeenThatNarrow() {
        var p = ProvenWidths()
        #expect(!p.allows("dia", width: 1440))
        p.saw("dia", width: 1720)
        #expect(p.allows("dia", width: 1720) && p.allows("dia", width: 2000))
        #expect(!p.allows("dia", width: 1440))
        p.saw("dia", width: 1440)
        #expect(p.allows("dia", width: 1440))
        // Wider windows seen later take nothing away.
        p.saw("dia", width: 1900)
        #expect(p.allows("dia", width: 1440))
        // Each browser on its own.
        #expect(!p.allows("chrome", width: 1440))
        // A window with no frame yet says nothing.
        p.saw("chrome", width: 0)
        #expect(!p.allows("chrome", width: 1))
    }

    /// A window that stopped at a width says so for every window of its
    /// browser: Dia and Chrome hold all their windows at 500 pt or wider.
    @Test func aWidthOneWindowStoppedAtIsTheBrowsersMinimum() {
        var p = ProvenWidths()
        #expect(p.minimum("dia") == nil)
        p.stopped("dia", at: 500)
        #expect(p.minimum("dia") == 500 && p.minimum("chrome") == nil)
        p.saw("dia", width: 700)
        #expect(p.minimum("dia") == 500)
        // A window of it seen narrower: no minimum after all.
        p.saw("dia", width: 420)
        #expect(p.minimum("dia") == nil)
    }
}
