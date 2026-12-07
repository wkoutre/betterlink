import Testing
@testable import Betterlink

/// Find Tab sizes itself to what it shows (Nick, 2026-12-07: the panel was a
/// large empty box with a lone hint at the bottom).
struct FindTabPanelTests {
    let m = FindTabPanel.Metrics(width: 560, header: 56, row: 44, listInset: 8, message: 64, footer: 32)

    @Test func withNothingToShowItIsTheFieldTheMessageAndTheKeys() {
        #expect(FindTabPanel.height(rows: 0, metrics: m, limit: 1000) == 56 + 1 + 64 + 1 + 32)
    }

    @Test func growsWithTheResultsThenScrolls() {
        #expect(FindTabPanel.height(rows: 1, metrics: m, limit: 1000) == 56 + 1 + 44 + 16 + 1 + 32)
        #expect(FindTabPanel.height(rows: 3, metrics: m, limit: 1000) == 56 + 1 + 3 * 44 + 16 + 1 + 32)
        // Past `visibleRows` the list scrolls: the panel stops growing.
        let full = FindTabPanel.height(rows: m.visibleRows, metrics: m, limit: 1000)
        #expect(FindTabPanel.height(rows: 30, metrics: m, limit: 1000) == full)
    }

    @Test func neverTallerThanTheScreenAllows() {
        #expect(FindTabPanel.height(rows: 30, metrics: m, limit: 300) == 300)
    }

    @Test func saysWhatItSearchesUntilSomethingIsTyped() {
        #expect(FindTabPanel.message(query: "", tabs: 42, browsers: 3).detail == "Searches your 42 open tabs in 3 browser profiles.")
        #expect(FindTabPanel.message(query: "  ", tabs: 1, browsers: 1).detail == "Searches your 1 open tab in 1 browser profile.")
        #expect(FindTabPanel.message(query: "zzz", tabs: 42, browsers: 3).title == "No open tab matches")
        #expect(FindTabPanel.message(query: "", tabs: 0, browsers: 0).title == "No browser is connected")
    }
}
