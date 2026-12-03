import Foundation
import Testing
@testable import TabSyncCore

/// Chrome's tab groups in the store and the sidebar's rows (#34).
struct TabGroupTests {
    func decode(_ s: String) -> Inbound { try! JSONDecoder().decode(Inbound.self, from: Data(s.utf8)) }

    /// Tabs 10 and 11 in group 7 ("Work", blue), 12 in none.
    func seeded() -> TabStore {
        var s = TabStore()
        s.apply(decode(#"{"type":"snapshot","seq":1,"windows":[{"id":1,"focused":true,"tabs":[{"id":10,"windowId":1,"index":0,"groupId":7},{"id":11,"windowId":1,"index":1,"groupId":7},{"id":12,"windowId":1,"index":2,"groupId":-1}]}],"groups":[{"id":7,"windowId":1,"title":"Work","color":"blue","collapsed":false}]}"#))
        return s
    }

    @Test func snapshotLoadsGroupsAndEachTabsGroup() {
        let s = seeded()
        let w = s.entry(1)!
        #expect(w.tabs.map(\.groupId) == [7, 7, TabGroup.none])
        #expect(w.groups == [7: TabGroup(id: 7, windowId: 1, title: "Work", color: "blue")])
    }

    /// An extension older than 0.4 says nothing of groups: every tab is in none.
    @Test func olderExtensionHasNoGroups() {
        var s = TabStore()
        s.apply(decode(#"{"type":"snapshot","seq":1,"windows":[{"id":1,"focused":true,"tabs":[{"id":10,"windowId":1,"index":0}]}]}"#))
        #expect(s.tabs[10]?.groupId == TabGroup.none)
        #expect(s.entry(1)!.groups.isEmpty)
    }

    @Test func groupEventsChangeAndRemoveGroups() {
        var s = seeded()
        s.apply(decode(#"{"type":"event","kind":"groupUpdated","seq":2,"group":{"id":7,"windowId":1,"title":"Work","color":"red","collapsed":true}}"#))
        #expect(s.groups[7]?.collapsed == true)
        #expect(s.groups[7]?.color == "red")
        s.apply(decode(#"{"type":"event","kind":"groupRemoved","seq":3,"groupId":7,"windowId":1}"#))
        #expect(s.groups[7] == nil)
        // A tab still naming it shows on its own until its update comes.
        #expect(s.entry(1)!.groups.isEmpty)
    }

    @Test func aTabJoiningAGroupIsATabUpdate() {
        var s = seeded()
        s.apply(decode(#"{"type":"event","kind":"tabUpdated","seq":2,"tab":{"id":12,"windowId":1,"index":2,"groupId":7},"changes":["groupId"]}"#))
        #expect(s.tabs[12]?.groupId == 7)
        #expect(TabGroupRuns.rows(s.entry(1)!.tabs, groups: s.entry(1)!.groups).count == 1)
    }

    @Test func closingTheWindowForgetsItsGroups() {
        var s = seeded()
        s.apply(decode(#"{"type":"event","kind":"windowRemoved","seq":2,"windowId":1}"#))
        #expect(s.groups.isEmpty)
    }

    @Test func runsPutAGroupsTabsUnderOneHeaderInOrder() {
        let g = TabGroup(id: 7, windowId: 1, title: "Work")
        let tabs = [Tab(id: 1, windowId: 1), Tab(id: 2, windowId: 1, groupId: 7), Tab(id: 3, windowId: 1, groupId: 7), Tab(id: 4, windowId: 1)]
        let rows = TabGroupRuns.rows(tabs, groups: [7: g])
        #expect(rows == [.tab(tabs[0]), .group(g, tabs: [tabs[1], tabs[2]]), .tab(tabs[3])])
        #expect(TabGroupRuns.visibleTabs(rows) == [1, 2, 3, 4])
        var shut = g
        shut.collapsed = true
        #expect(TabGroupRuns.visibleTabs(TabGroupRuns.rows(tabs, groups: [7: shut])) == [1, 4])
    }

    /// A group whose description hasn't come yet hides nothing.
    @Test func aTabInAnUnknownGroupShowsOnItsOwn() {
        let tabs = [Tab(id: 1, windowId: 1, groupId: 9)]
        #expect(TabGroupRuns.rows(tabs, groups: [:]) == [.tab(tabs[0])])
    }

    @Test func twoRunsOfOneGroupStillHaveDifferentIds() {
        let g = TabGroup(id: 7, windowId: 1)
        let rows = TabGroupRuns.rows([Tab(id: 1, windowId: 1, groupId: 7), Tab(id: 2, windowId: 1), Tab(id: 3, windowId: 1, groupId: 7)], groups: [7: g])
        #expect(Set(rows.map(\.id)).count == 3)
    }

    @Test func anUnnamedGroupIsLabelledByItsTabs() {
        #expect(TabGroupRuns.label(TabGroup(id: 1, windowId: 1, title: " "), count: 3) == "3 tabs")
        #expect(TabGroupRuns.label(TabGroup(id: 1, windowId: 1), count: 1) == "1 tab")
        #expect(TabGroupRuns.label(TabGroup(id: 1, windowId: 1, title: "Trip"), count: 3) == "Trip")
    }

    @Test func groupCommandsEncodeOnlyWhatIsGiven() throws {
        let c = Command.updateGroup(7, collapsed: true)
        let json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(c)) as! [String: Any]
        #expect(json["op"] as? String == "updateGroup")
        #expect(json["groupId"] as? Int == 7)
        #expect(json["collapsed"] as? Bool == true)
        #expect(json["title"] == nil)
        let g = Command.group([1, 2], title: "Trip", color: "green")
        #expect(g.tabIds == [1, 2] && g.groupId == nil && g.title == "Trip" && g.color == "green")
        #expect(Command.ungroup([3]).tabIds == [3])
    }
}
