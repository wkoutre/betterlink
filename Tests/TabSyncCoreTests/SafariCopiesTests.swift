import Foundation
import Testing
@testable import TabSyncCore

/// macOS can have several copies of betterlink's Safari extension registered
/// (an old download, a build in another folder). Safari's ExtensionHelper
/// answers getStateOfSafariExtension and dispatchMessage from the FIRST copy
/// PlugInKit lists, and that order changes from one helper process to the
/// next: measured on macOS 27 with two notarized copies registered, 10 of 30
/// calls answered SFErrorNoExtensionFound, each time the other copy came
/// first; with one copy, 30 of 30 answered. `SafariCopies` finds the others
/// so the copy Safari's extension talks to can take the extension back.
struct SafariCopiesTests {
    /// What `pluginkit -mADvvv -i com.wkoutre.betterlink.safari` printed on
    /// MAC-MINI-24 (2026-12-18), four copies, two marked F.
    static let fourCopies = """
         F com.wkoutre.betterlink.safari(1.0.15)
        \t    Path = /Volumes/Storage/Projects/betterlink/.claude/worktrees/ecstatic-bhabha-ba488b/dist/betterlink.app/Contents/PlugIns/betterlink-tabs.appex
        \t    UUID = E2A294F8-9E50-4285-8501-CA76116C1746
        \t    Timestamp = 2026-12-10 03:34:21 +0000
        \t    SDK = com.apple.Safari.web-extension
         F com.wkoutre.betterlink.safari(1.0.19)
        \t    Path = /Volumes/Storage/Projects/betterlink/.claude/worktrees/vigorous-feynman-04ff18/dist/betterlink.app/Contents/PlugIns/betterlink-tabs.appex
        \t    UUID = E827B947-8A48-4E85-8317-54F09419A0B7
           com.wkoutre.betterlink.safari(1.0.12)
        \t    Path = /private/tmp/claude-501/s/350285929763/scratchpad/sdkfix/betterlink.app/Contents/PlugIns/betterlink-tabs.appex
        \t    UUID = A0FE33B6-3111-4ED3-922E-850B4352BB01
           com.wkoutre.betterlink.safari(1.0.59)
        \t    Path = /Applications/betterlink.app/Contents/PlugIns/betterlink-tabs.appex
        \t    UUID = B3975433-0877-4511-883A-7B78F275B6D3

        """

    static let own = "/Applications/betterlink.app/Contents/PlugIns/betterlink-tabs.appex"

    @Test func readsEveryRegisteredPath() {
        let paths = SafariCopies.paths(inPluginkitOutput: Self.fourCopies)
        #expect(paths.count == 4)
        #expect(paths.last == Self.own)
        #expect(paths.first?.hasSuffix("ecstatic-bhabha-ba488b/dist/betterlink.app/Contents/PlugIns/betterlink-tabs.appex") == true)
    }

    @Test func nothingRegisteredIsNoPaths() {
        #expect(SafariCopies.paths(inPluginkitOutput: "").isEmpty)
        #expect(SafariCopies.paths(inPluginkitOutput: "(no matches)\n").isEmpty)
    }

    @Test func othersLeavesOutThisCopyHoweverItIsSpelled() {
        let paths = SafariCopies.paths(inPluginkitOutput: Self.fourCopies)
        let others = SafariCopies.others(paths, own: Self.own + "/")
        #expect(others.count == 3)
        #expect(!others.contains(Self.own))
    }

    /// A fake pluginkit: `registered` is what -m lists (duplicates first
    /// hidden behind the copies listed, as pkd does), -r takes a path off.
    final class FakePluginKit: @unchecked Sendable {
        var registered: [String]
        var hidden: [String]
        var removals: [String] = []
        var refuses: Set<String> = []
        init(_ registered: [String], hidden: [String] = []) { self.registered = registered; self.hidden = hidden }
        func run(_ args: [String]) -> String? {
            if args.first == "-r", args.count == 2 {
                removals.append(args[1])
                if !refuses.contains(args[1]) {
                    registered.removeAll { $0 == args[1] }
                    // What pkd held back as a duplicate shows up once its twin is gone.
                    if !hidden.isEmpty { registered.append(hidden.removeFirst()) }
                }
                return ""
            }
            if args.first == "-m" {
                return registered.map { "     com.wkoutre.betterlink.safari(1.0)\n\t    Path = \($0)\n" }.joined()
            }
            return nil
        }
    }

    @Test func claimRemovesEveryOtherCopyAndKeepsThisOne() {
        let pk = FakePluginKit(SafariCopies.paths(inPluginkitOutput: Self.fourCopies))
        let removed = SafariCopies.claim(own: Self.own, pluginkit: pk.run)
        #expect(removed.count == 3)
        #expect(pk.registered == [Self.own])
        #expect(pk.removals.allSatisfy { $0 != Self.own })
    }

    @Test func claimKeepsGoingWhenRemovingOneShowsAnother() {
        let pk = FakePluginKit(["/a/x.appex", Self.own], hidden: ["/b/x.appex", "/c/x.appex"])
        let removed = SafariCopies.claim(own: Self.own, pluginkit: pk.run)
        #expect(Set(removed) == ["/a/x.appex", "/b/x.appex", "/c/x.appex"])
        #expect(pk.registered == [Self.own])
    }

    @Test func claimStopsWhenACopyWontGo() {
        let pk = FakePluginKit(["/stuck/x.appex", Self.own])
        pk.refuses = ["/stuck/x.appex"]
        let removed = SafariCopies.claim(own: Self.own, pluginkit: pk.run)
        #expect(removed.isEmpty)
        #expect(pk.removals == ["/stuck/x.appex"])
    }

    @Test func claimDoesNothingWithOnlyThisCopy() {
        let pk = FakePluginKit([Self.own])
        #expect(SafariCopies.claim(own: Self.own, pluginkit: pk.run).isEmpty)
        #expect(pk.removals.isEmpty)
    }

    @Test func claimDoesNothingWhenPluginkitFails() {
        #expect(SafariCopies.claim(own: Self.own, pluginkit: { _ in nil }).isEmpty)
    }

    @Test func listsWithDuplicatesAndAllVersions() {
        // -D: every copy, same version or not; -A: every version.
        #expect(SafariCopies.listArguments.contains("-D"))
        #expect(SafariCopies.listArguments.contains("-A"))
        #expect(SafariCopies.listArguments.suffix(2) == ["-i", SafariCopies.extensionId])
    }
}
