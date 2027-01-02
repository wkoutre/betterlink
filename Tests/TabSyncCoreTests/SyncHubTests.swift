import Foundation
import Testing
@testable import TabSyncCore

/// What the hub asks a browser for when its lists can't be right.
@Suite(.serialized) struct SyncHubTests {
    /// A message the hub can't read was dropped without a word: a tab or a
    /// whole list missing until something else went wrong. The list is asked
    /// for again, once, until one arrives.
    @Test func aMessageThatCantBeReadAsksForTheListAgain() throws {
        let host = try FakeHost()
        defer { host.close() }
        let hub = SyncHub(directory: host.dir, onChange: { _ in })
        hub.start()
        try host.accept()
        host.send([TabChurnTests.snapshot()])
        try TabChurnTests().wait(hub) { $0.first?.store.hasSnapshot == true }

        let bad = #"{"type":"event","kind":"tabCreated","seq":2,"tab":{"id":"seven"}}"#
        host.send([bad, bad])
        #expect(host.received(within: 5).map(\.op) == ["snapshot"])
        host.send([bad])
        #expect(host.received(within: 0.3).isEmpty, "one is already asked for")

        host.send([TabChurnTests.snapshot()])
        host.send([bad])
        #expect(host.received(within: 5).map(\.op) == ["snapshot"])
    }

    /// A helper lets go of an app that fell too far behind (HostFanout).
    /// The browser is still there, so the app connects again.
    @Test func anAppLetGoConnectsAgain() throws {
        let host = try FakeHost()
        defer { host.close() }
        let hub = SyncHub(directory: host.dir, onChange: { _ in })
        hub.start()
        try host.accept()
        host.send([TabChurnTests.snapshot()])
        try TabChurnTests().wait(hub) { $0.first?.store.hasSnapshot == true }
        #expect(host.hangUp(connectsWithin: 5))
        host.send([TabChurnTests.snapshot()])
        try TabChurnTests().wait(hub) { $0.first?.store.hasSnapshot == true }
    }
}
