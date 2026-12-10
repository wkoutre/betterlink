import Foundation
import Testing
@testable import BetterlinkCore

struct LinkActivationTests {
    @Test func anActivationAnotherAppAskedForLeavesTheWindowBehind() {
        // A link from Slack or `open`: no event of betterlink's own.
        #expect(LinkActivation.keepsWindowBehind(startedByApp: false, eventWindow: 0, windowVisible: true))
    }

    @Test func theWindowComesForwardWhenThePersonAskedForIt() {
        // A click on the window (or the menu bar icon) carries that window's number.
        #expect(!LinkActivation.keepsWindowBehind(startedByApp: false, eventWindow: 3460, windowVisible: true))
        // Settings…, reopening the app, the updater: betterlink activates itself.
        #expect(!LinkActivation.keepsWindowBehind(startedByApp: true, eventWindow: 0, windowVisible: true))
    }

    @Test func aClosedWindowHasNothingToKeepBehind() {
        #expect(!LinkActivation.keepsWindowBehind(startedByApp: false, eventWindow: 0, windowVisible: false))
    }

    @Test func theWindowGoesBackUnderTheOneThatWasInFrontOfIt() {
        #expect(LinkActivation.windowAbove(30, frontToBack: [10, 20, 30, 40]) == 20)
        // Frontmost, or not on screen: nothing to go under.
        #expect(LinkActivation.windowAbove(10, frontToBack: [10, 20]) == nil)
        #expect(LinkActivation.windowAbove(99, frontToBack: [10, 20]) == nil)
    }
}
