import BetterlinkCore
import SwiftUI
import Testing
@testable import Betterlink

/// The Edit Rules, Edit Keys and Edit Profiles sheets save what changed since
/// they opened. The page behind draws them again whenever the command or sync
/// changes the settings, handing over the newer list, so what they opened with
/// has to be State, which SwiftUI keeps from the first drawing. As a plain
/// value it moved along, and Done deleted a rule added while the sheet was open
/// (audit, 2026-12-28).
@MainActor
struct EditorBaseTests {
    private func isState(_ name: String, _ sheet: Any) -> Bool {
        Mirror(reflecting: sheet).children.contains { $0.label == "_" + name && String(describing: type(of: $0.value)).hasPrefix("State<") }
    }

    @Test func theSheetsKeepWhatTheyOpenedWith() {
        let rules = RulesEditor(initial: [], dismiss: {})
        #expect(isState("initial", rules))
        #expect(isState("key", rules))
        let keys = KeysEditor(initial: [], dismiss: {})
        #expect(isState("initial", keys))
        #expect(isState("elsewhere", keys))
        #expect(isState("initial", ProfilesEditor(initial: [], dismiss: {})))
    }
}
