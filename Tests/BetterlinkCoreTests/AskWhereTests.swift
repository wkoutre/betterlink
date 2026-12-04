import Foundation
import Testing
@testable import BetterlinkCore

struct AskWhereTests {
    let chrome = "com.google.Chrome"
    var personal: ProfileRef { ProfileRef(browser: chrome, directory: "Default") }
    var work: ProfileRef { ProfileRef(browser: chrome, directory: "Profile 1") }
    var gone: ProfileRef { ProfileRef(browser: "com.example.gone", directory: "Default") }

    @Test func offUnlessKeysAreChosenAndTheyMustMatchExactly() {
        let d = UserDefaults(suiteName: "AskWhereTests-\(UUID().uuidString)")!
        #expect(AskWhere.keys(in: d).isEmpty)
        #expect(!AskWhere.asks(held: [.option, .shift], keys: AskWhere.keys(in: d)))
        AskWhere.setKeys([.option, .shift], in: d)
        let keys = AskWhere.keys(in: d)
        #expect(keys == [.option, .shift])
        #expect(AskWhere.asks(held: [.option, .shift], keys: keys))
        #expect(!AskWhere.asks(held: [.option], keys: keys))
        #expect(!AskWhere.asks(held: [.option, .shift, .command], keys: keys))
        AskWhere.setKeys([], in: d)
        #expect(AskWhere.keys(in: d).isEmpty)
    }

    @Test func oneKeyOrKeysAModifierRuleUsesAreRefused() {
        #expect(AskWhere.problem([], modifierRules: []) == nil)
        #expect(AskWhere.problem([.command], modifierRules: []) != nil)
        #expect(AskWhere.problem([.option, .shift], modifierRules: []) == nil)
        let rule = ModifierRule(keys: [.option, .shift], profile: "Default")
        #expect(AskWhere.problem([.option, .shift], modifierRules: [rule]) != nil)
        #expect(AskWhere.problem([.shift, .command], modifierRules: [rule]) == nil)
    }

    @Test func backingOutOpensNothingAndOnlyAnUnansweredLinkOpensAsUsual() {
        let open = AskWhere.Choice(kind: .open, title: "Open", detail: nil, opensIn: personal)
        let other = AskWhere.Choice(kind: .sidebarProfile(UUID()), title: "Work", detail: nil, opensIn: work)
        // Esc or a click elsewhere: the link isn't opened anywhere.
        #expect(AskWhere.opensIn(.cancelled, routed: personal) == nil)
        // Picked rows open where they say.
        #expect(AskWhere.opensIn(.chose(open), routed: personal) == personal)
        #expect(AskWhere.opensIn(.chose(other), routed: personal) == work)
        // A second link came before anyone answered: the first isn't lost.
        #expect(AskWhere.opensIn(.replaced, routed: personal) == personal)
    }

    @Test func controlIsRefusedBecauseAControlClickIsARightClick() {
        #expect(AskWhere.problem([.control, .option], modifierRules: []) != nil)
        #expect(AskWhere.problem([.control, .command], modifierRules: []) != nil)
        // Every key the General page offers can be used.
        for keys in AskWhere.presets { #expect(AskWhere.problem(keys, modifierRules: []) == nil) }
    }

    @Test func openComesFirstThenOtherProfilesThenEveryFolder() {
        let inner = SidebarFolder(name: "Later", items: [])
        let reading = SidebarFolder(name: "Reading", items: [.folder(inner), .link(SavedLink(title: "x", url: "https://x.example/"))])
        let catchAll = SidebarProfile(name: "Primary", items: [.folder(reading)])
        let w = SidebarProfile(name: "Work", browserProfiles: [gone, work], items: [.folder(SidebarFolder(name: "Docs"))])
        let lib = SidebarLibrary(profiles: [catchAll, w])
        let c = AskWhere.choices(library: lib, routed: personal) { $0 != gone }

        #expect(c.map(\.title) == ["Open", "Work", "Reading", "Reading › Later", "Docs"])
        #expect(c[0].kind == .open && c[0].opensIn == personal)
        // Work opens in the first of its browser profiles this Mac has.
        #expect(c[1].kind == .sidebarProfile(w.id) && c[1].opensIn == work)
        // Folders open where their Sidebar Profile does; the catch-all where the link was going.
        #expect(c[2].kind == .folder(profile: catchAll.id, folder: reading.id) && c[2].opensIn == personal)
        #expect(c[3].kind == .folder(profile: catchAll.id, folder: inner.id))
        #expect(c[4].opensIn == work)
        #expect(c[2].detail == "Primary" && c[4].detail == "Work")
        #expect(Set(c.map(\.id)).count == c.count)
    }

    /// A Sidebar Profile that would open where Open already does adds no row.
    @Test func noRowThatOpensWhereOpenDoes() {
        let a = SidebarProfile(name: "Personal", browserProfiles: [personal])
        let lib = SidebarLibrary(profiles: [a])
        let c = AskWhere.choices(library: lib, routed: personal) { _ in true }
        #expect(c.map(\.title) == ["Open"])
        #expect(c.allSatisfy { $0.detail == nil })
    }

    @Test func typingFiltersButOpenStays() {
        let lib = SidebarLibrary(profiles: [SidebarProfile(name: "Primary", items: [
            .folder(SidebarFolder(name: "Réading", items: [.folder(SidebarFolder(name: "Later"))])),
            .folder(SidebarFolder(name: "Recipes")),
        ])])
        let c = AskWhere.choices(library: lib, routed: personal) { _ in true }
        #expect(AskWhere.filter(c, "").count == c.count)
        #expect(AskWhere.filter(c, "reading").map(\.title) == ["Open", "Réading", "Réading › Later"])
        #expect(AskWhere.filter(c, "read later").map(\.title) == ["Open", "Réading › Later"])
        #expect(AskWhere.filter(c, "nothing").map(\.title) == ["Open"])
    }

    @Test func aSavedLinkIsNamedByItsHost() {
        let l = AskWhere.savedLink(for: "https://docs.example.com/a/b?c=1")
        #expect(l.title == "docs.example.com" && l.url == "https://docs.example.com/a/b?c=1")
    }
}
