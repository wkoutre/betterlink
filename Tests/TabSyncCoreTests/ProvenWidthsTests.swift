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
}
