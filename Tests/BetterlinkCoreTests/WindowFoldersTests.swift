import Foundation
import Testing
@testable import BetterlinkCore

/// Each window's sidebar keeps its own open folders (Nick, 2026-12-10), while
/// sidebar.json says how a new window starts and what the command line set.
struct WindowFoldersTests {
    private func library(_ open: Bool = true) -> (SidebarLibrary, profile: UUID, folder: UUID, inner: UUID) {
        var p = SidebarProfile(name: "Work")
        let a = p.addFolder("Working On"), inner = p.addFolder("Inner", in: a)
        var lib = SidebarLibrary(profiles: [p])
        if !open { SidebarOpenChange.all(profile: p.id, open: false).apply(to: &lib) }
        return (lib, p.id, a, inner)
    }

    private func expanded(_ id: UUID, _ w: WindowFolders, _ lib: SidebarLibrary) -> Bool? {
        w.applied(to: lib).profiles.first?.folder(id)?.expanded
    }

    /// The bug: a click in one window closed the folder in every window of
    /// the same Sidebar Profile. Done as the controller does it.
    @Test func aClickInOneWindowLeavesAnotherWindowAsItWas() {
        var (lib, p, a, _) = library()
        var one = WindowFolders(), two = WindowFolders()
        one.follow(lib); two.follow(lib)
        let close = SidebarOpenChange.folder(profile: p, id: a, open: false)
        two.absorb(close, in: lib)
        one.apply(close, in: lib)
        close.apply(to: &lib) // the file takes the click
        one.follow(lib); two.follow(lib)
        #expect(expanded(a, one, lib) == false)
        #expect(expanded(a, two, lib) == true)
    }

    @Test func optionClickClosesEveryFolderInThatWindowOnly() {
        var (lib, p, a, inner) = library()
        var one = WindowFolders(), two = WindowFolders()
        one.follow(lib); two.follow(lib)
        let all = SidebarOpenChange.all(profile: p, open: false)
        two.absorb(all, in: lib)
        one.apply(all, in: lib)
        all.apply(to: &lib)
        one.follow(lib); two.follow(lib)
        #expect(expanded(a, one, lib) == false && expanded(inner, one, lib) == false)
        #expect(expanded(a, two, lib) == true && expanded(inner, two, lib) == true)
    }

    /// A window seen for the first time starts as the file says: as the last
    /// click left it.
    @Test func aNewWindowStartsAsTheFileSays() {
        let (lib, _, a, _) = library(false)
        var w = WindowFolders()
        w.follow(lib)
        #expect(expanded(a, w, lib) == false)
    }

    /// A change the file makes on its own (`betterlink sidebar expand`, a link
    /// saved into a closed folder) reaches every window.
    @Test func aChangeOnlyTheFileMadeReachesEveryWindow() {
        var (lib, p, a, _) = library()
        var w = WindowFolders()
        w.follow(lib)
        w.apply(.folder(profile: p, id: a, open: false), in: lib)
        #expect(expanded(a, w, lib) == false)
        lib.update(p) { $0.setExpanded(a, false) }
        w.follow(lib)
        lib.update(p) { $0.setExpanded(a, true) }
        w.follow(lib)
        #expect(expanded(a, w, lib) == true)
    }

    /// What a window had is kept across launches: it wins over the file at
    /// the first look, and folders that are gone are not kept.
    @Test func whatAWindowHadComesBackAfterARelaunch() {
        let (lib, p, a, _) = library()
        var w = WindowFolders()
        w.follow(lib)
        w.apply(.folder(profile: p, id: a, open: false), in: lib)
        var gone = w.kept(in: lib)
        gone[UUID()] = true
        var again = WindowFolders(open: gone)
        again.follow(lib)
        #expect(expanded(a, again, lib) == false)
        #expect(again.kept(in: lib).count == 2)
        #expect(again.kept(in: lib)[a] == false)
    }

    /// A folder made after the window first looked starts as the file has it.
    @Test func aNewFolderStartsAsTheFileHasIt() {
        var (lib, p, _, _) = library()
        var w = WindowFolders()
        w.follow(lib)
        var added: UUID?
        lib.update(p) { added = $0.addFolder("New") }
        lib.update(p) { $0.setExpanded(added!, false) }
        w.follow(lib)
        #expect(expanded(added!, w, lib) == false)
    }
}
