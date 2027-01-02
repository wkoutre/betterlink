import Testing
@testable import TabSyncCore

/// A tab host's socket path always fits a socket's address.
@Suite struct HostSocketTests {
    @Test func aShortPathKeepsTheBrowsersWholeName() {
        let p = SocketDirectory.hostSocket(in: "/Users/nick/Library/Application Support/betterlink-tabs/sockets", browser: "googlechrome", pid: 4242)
        #expect(p == "/Users/nick/Library/Application Support/betterlink-tabs/sockets/googlechrome-4242.sock")
    }

    /// Chrome for Testing in a test's long temporary folder (MAC-MINI-16,
    /// 2026-12-11): the name is cut short, and the path fits.
    @Test func aLongBrowserNameIsCutToFit() {
        let dir = "/private/tmp/claude-501/s/265703287132/scratchpad/p223/s-pr-cft-half/sockets-dir"
        let p = SocketDirectory.hostSocket(in: dir, browser: "googlechromefortesting", pid: 61234)
        #expect(p != nil)
        #expect((p?.utf8.count ?? 999) <= SocketDirectory.longestPath, "\(p ?? "nil")")
        #expect(p?.hasPrefix(dir + "/goog") == true && p?.hasSuffix("-61234.sock") == true, "\(p ?? "nil")")
    }

    @Test func aFolderTooLongForAnyNameGivesNone() {
        let dir = "/" + String(repeating: "d", count: 100)
        #expect(SocketDirectory.hostSocket(in: dir, browser: "dia", pid: 1) == nil)
    }

    @Test func aNameInAnotherScriptIsCutOnACharacter() {
        let dir = "/" + String(repeating: "d", count: 88)
        let p = SocketDirectory.hostSocket(in: dir, browser: "ブラウザブラウザ", pid: 7)
        #expect(p != nil && (p?.utf8.count ?? 999) <= SocketDirectory.longestPath, "\(p ?? "nil")")
    }

    private func dir(_ env: [String: String]) -> String { SocketDirectory.path(environment: env) }

    /// A test run on its own folder used to share the installed betterlink's
    /// sockets, and so drive the tabs of the person's real browsers.
    @Test func aTestHomeHasItsOwnSockets() {
        #expect(dir(["BETTERLINK_HOME": "/tmp/h"]) == "/tmp/h/tabs-sockets")
        #expect(dir(["BETTERLINK_HOME": ""]) == dir([:]))
        #expect(dir(["BETTERLINK_HOME": "/tmp/h/"]) == dir(["BETTERLINK_HOME": "/tmp/h"]))
    }

    @Test func theSocketFoldersOwnVariableStillWins() {
        #expect(dir(["BETTERLINK_HOME": "/tmp/h", "BETTERLINK_TABS_SOCKET_DIR": "/tmp/s"]) == "/tmp/s")
    }

    /// `mktemp -d` on a Mac is 49 letters before anything is in it, and a
    /// test's folder is often deeper: a folder too long for a socket's
    /// address gets a short one, the same for the app and for the browser's
    /// helper, and another home's is another.
    @Test func aLongHomeGetsAShortFolderOfItsOwn() {
        let mac = "/var/folders/zz/zyxvpxvq6csfxvn_n0000000000000/T/tmp.AbCdEfGhIj"
        #expect(dir(["BETTERLINK_HOME": mac]) == mac + "/tabs-sockets")
        let long = "/private/tmp/claude-501/" + String(repeating: "deep/", count: 15) + "home"
        let short = dir(["BETTERLINK_HOME": long])
        #expect(short.hasPrefix("/tmp/betterlink-"))
        #expect(short == dir(["BETTERLINK_HOME": long]))
        #expect(short == dir(["BETTERLINK_HOME": long + "/"]))
        #expect(short != dir(["BETTERLINK_HOME": long + "2"]))
        let socket = SocketDirectory.hostSocket(in: short, browser: "googlechromefortesting", pid: 4_194_304)
        #expect(socket?.contains("googlechromefortesting") == true, "\(socket ?? "nil")")
    }
}
