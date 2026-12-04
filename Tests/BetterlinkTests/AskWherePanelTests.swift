import Testing
@testable import Betterlink

/// The Ask Where panel keeps the keyboard until it is answered, so Esc
/// always reaches it (Nick, 2026-12-04): when a second link arrives without a
/// click, the first one's browser comes to the front and took the keyboard.
struct AskWherePanelTests {
    @Test func takesTheKeyboardBackOnlyWhileStillAskingAndNotDuringAClick() {
        // Another app came to the front by itself: the panel takes the keyboard back.
        #expect(AskWherePanel.takesKeyboardBack(stillAsking: true, visible: true, mouseDown: false))
        // A click outside is the person backing out: the click monitor closes it.
        #expect(!AskWherePanel.takesKeyboardBack(stillAsking: true, visible: true, mouseDown: true))
        // Answered or closed: the keyboard belongs to whoever has it.
        #expect(!AskWherePanel.takesKeyboardBack(stillAsking: false, visible: true, mouseDown: false))
        #expect(!AskWherePanel.takesKeyboardBack(stillAsking: true, visible: false, mouseDown: false))
    }
}
