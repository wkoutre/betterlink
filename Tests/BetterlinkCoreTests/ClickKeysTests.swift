import Foundation
import Testing
@testable import BetterlinkCore

struct ClickKeysTests {
    @Test func aLinkTakesTheKeysOfTheClickThatOpenedItEvenAfterTheyAreLetGo() {
        let click = ClickKeys(at: 100, keys: [.option, .shift])
        // The keys were released before the link arrived: the click's keys count.
        #expect(ClickKeys.forLink(lastClick: click, arrivedAt: 100.3, heldNow: []) == [.option, .shift])
        // A plain click stays plain, whatever is pressed by the time the link arrives.
        #expect(ClickKeys.forLink(lastClick: ClickKeys(at: 100, keys: []), arrivedAt: 100.3, heldNow: [.command]) == [])
    }

    @Test func withoutARecentClickTheKeysHeldNowCount() {
        // No click seen (betterlink was started by the link): the keys held now.
        #expect(ClickKeys.forLink(lastClick: nil, arrivedAt: 50, heldNow: [.option, .shift]) == [.option, .shift])
        // A click long before: the link came some other way (the keyboard, a script).
        let old = ClickKeys(at: 10, keys: [.option, .shift])
        #expect(ClickKeys.forLink(lastClick: old, arrivedAt: 10 + ClickKeys.window + 0.1, heldNow: []) == [])
        // A click from after the link arrived didn't open it.
        #expect(ClickKeys.forLink(lastClick: ClickKeys(at: 20, keys: [.shift, .command]), arrivedAt: 19.9, heldNow: []) == [])
    }
}
