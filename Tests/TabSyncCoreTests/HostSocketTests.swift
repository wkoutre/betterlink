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
}
