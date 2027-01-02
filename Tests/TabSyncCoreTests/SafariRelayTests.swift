import Foundation
import Testing
@testable import TabSyncCore
#if canImport(Darwin)
import Darwin
#endif

/// The relay that stands in for betterlink-tabhost for Safari (`SafariRelay`):
/// each copy of the extension gets a host socket that greets an app as the
/// tab helper does, and the app's commands reach the right copy.
@Suite(.serialized)
struct SafariRelayTests {
    /// A short folder: a socket's path must fit in 104 bytes.
    final class Place {
        let dir: String
        init() {
            dir = "/tmp/blsr-\(UUID().uuidString.prefix(8))"
            try? FileManager.default.createDirectory(atPath: dir + "/hosts", withIntermediateDirectories: true)
        }
        var group: String { dir + "/tabs.sock" }
        var hosts: String { dir + "/hosts" }
        deinit { try? FileManager.default.removeItem(atPath: dir) }
    }

    /// What the relay hands the app's side, by instance.
    final class Commands: @unchecked Sendable {
        private let lock = NSLock()
        private var got: [(String, [String: Any])] = []
        func add(_ instance: String, _ line: Data) {
            let obj = (try? JSONSerialization.jsonObject(with: line) as? [String: Any]) ?? [:]
            lock.withLock { got.append((instance, obj)) }
        }
        var all: [(String, [String: Any])] { lock.withLock { got } }
        func wait(for n: Int) -> [(String, [String: Any])] {
            for _ in 0..<200 where all.count < n { usleep(10_000) }
            return all
        }
    }

    func relay(_ p: Place, _ c: Commands) -> SafariRelay {
        SafariRelay(groupSocketPath: p.group, hostDirectory: p.hosts, safariPid: { 4242 }, onCommand: { c.add($0, $1) })
    }

    func request(_ instance: String, _ messages: [[String: Any]]) -> Data {
        try! JSONSerialization.data(withJSONObject: ["instance": instance, "messages": messages])
    }

    /// Reads lines from a connected socket until `n` came or a second passed.
    func lines(_ fd: Int32, _ n: Int, seconds: Int = 1) -> [[String: Any]] {
        var tv = timeval(tv_sec: seconds, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        var dec = LineDecoder(), out: [[String: Any]] = []
        var buf = [UInt8](repeating: 0, count: 65536)
        while out.count < n {
            let r = read(fd, &buf, buf.count)
            if r <= 0 { break }
            for l in dec.feed(Data(buf[0..<r])) {
                out.append((try? JSONSerialization.jsonObject(with: l) as? [String: Any]) ?? [:])
            }
        }
        return out
    }

    @Test func eachCopyGetsItsOwnHostSocket() throws {
        let p = Place(), c = Commands(), r = relay(p, c)
        defer { r.stop() }
        #expect(r.receive(request("betterlink-instance-aaa", [["type": "event", "kind": "tabActivated", "seq": 1]]))["ok"] as? Bool == true)
        #expect(r.receive(request("betterlink-instance-bbb", [["type": "event", "kind": "tabActivated", "seq": 1]]))["ok"] as? Bool == true)
        #expect(r.instances == ["betterlink-instance-aaa", "betterlink-instance-bbb"])
        let a = try #require(r.hostSocketPath("betterlink-instance-aaa"))
        let b = try #require(r.hostSocketPath("betterlink-instance-bbb"))
        #expect(a != b)
        #expect(a.hasPrefix(p.hosts + "/safari-") && a.hasSuffix(".sock"))

        // An app on A's socket hears A's messages only.
        let fd = connectUnix(a)
        #expect(fd >= 0)
        defer { close(fd) }
        _ = lines(fd, 1) // the host's hello
        _ = r.receive(request("betterlink-instance-bbb", [["type": "event", "kind": "tabRemoved", "seq": 2]]))
        _ = r.receive(request("betterlink-instance-aaa", [["type": "event", "kind": "tabCreated", "seq": 2],
                                                           ["type": "event", "kind": "tabUpdated", "seq": 3]]))
        let got = lines(fd, 2)
        #expect(got.map { $0["kind"] as? String } == ["tabCreated", "tabUpdated"])
    }

    /// The extension runs each command id once (link.js), and the system gives
    /// a closed socket's number to the next one: an app that connects after
    /// another left still gets its snapshot.
    @Test func everyAppsSnapshotIsAskedUnderAnIdOfItsOwn() throws {
        let p = Place(), c = Commands(), r = relay(p, c)
        defer { r.stop() }
        _ = r.receive(request("betterlink-instance-aaa", [["type": "event", "kind": "tabActivated", "seq": 1]]))
        let path = try #require(r.hostSocketPath("betterlink-instance-aaa"))
        for n in 1...3 {
            let fd = connectUnix(path)
            _ = c.wait(for: n)
            close(fd)
        }
        let ids = c.wait(for: 3).filter { $0.1["op"] as? String == "snapshot" }.compactMap { $0.1["id"] as? String }
        #expect(ids.count == 3 && Set(ids).count == 3, "\(ids)")
    }

    /// A page picture for the tab switcher (`preview`, extension 0.9) comes
    /// in a request of its own, some 30 to 60 KB: it reaches the app whole,
    /// through the app extension's ask as through `receive`.
    @Test func aPagePictureReachesTheAppWhole() throws {
        let p = Place(), c = Commands(), r = relay(p, c)
        defer { r.stop() }
        #expect(r.start() == .listening)
        _ = r.receive(request("betterlink-instance-aaa", [["type": "hello", "protocol": 1, "extension": "0.9.0", "instance": "betterlink-instance-aaa"]]))
        let fd = connectUnix(try #require(r.hostSocketPath("betterlink-instance-aaa")))
        defer { close(fd) }
        _ = lines(fd, 2) // the host's hello and the extension's
        let image = "data:image/jpeg;base64," + Data((0..<60_000).map { UInt8($0 % 251) }).base64EncodedString()
        // Asked while the app reads, as a hub always does: the relay writes
        // the line to the app before it answers, and 80 KB is more than a
        // socket's buffer holds.
        final class Answer: @unchecked Sendable { var ok: Bool? }
        let answer = Answer(), done = DispatchSemaphore(value: 0), group = p.group
        Thread.detachNewThread {
            let a = SafariRelay.ask(["instance": "betterlink-instance-aaa",
                                     "messages": [["type": "preview", "tabId": 7, "windowId": 3, "image": image]]], at: group)
            answer.ok = a["ok"] as? Bool
            done.signal()
        }
        let got = lines(fd, 1, seconds: 5)
        #expect(done.wait(timeout: .now() + 5) == .success)
        #expect(answer.ok == true)
        #expect(got.first?["type"] as? String == "preview")
        #expect(got.first?["tabId"] as? Int == 7)
        #expect(got.first?["image"] as? String == image)
    }

    @Test func anAppIsGreetedLikeTheTabHelperGreetsIt() throws {
        let p = Place(), c = Commands(), r = relay(p, c)
        defer { r.stop() }
        _ = r.receive(request("betterlink-instance-aaa", [["type": "hello", "protocol": 1, "extension": "0.4.0", "instance": "betterlink-instance-aaa"]]))
        let fd = connectUnix(try #require(r.hostSocketPath("betterlink-instance-aaa")))
        defer { close(fd) }
        let greet = lines(fd, 2)
        #expect(greet.count == 2)
        #expect(greet.first?["type"] as? String == "host")
        #expect(greet.first?["browser"] as? String == "Safari")
        #expect(greet.first?["browserPid"] as? Int == 4242)
        #expect(greet.first?["pid"] as? Int == Int(getpid()))
        // The extension's hello, replayed, so the app knows its ops and instance.
        #expect(greet.last?["type"] as? String == "hello")
        #expect(greet.last?["extension"] as? String == "0.4.0")
        // And a snapshot asked of that copy for the new app.
        let asked = c.wait(for: 1)
        #expect(asked.count == 1)
        #expect(asked.first?.0 == "betterlink-instance-aaa")
        #expect(asked.first?.1["op"] as? String == "snapshot")
        #expect(asked.first?.1["type"] as? String == "cmd")
    }

    @Test func anAppsCommandsGoToItsCopyOnly() throws {
        let p = Place(), c = Commands(), r = relay(p, c)
        defer { r.stop() }
        _ = r.receive(request("betterlink-instance-aaa", []))
        _ = r.receive(request("betterlink-instance-bbb", []))
        let fd = connectUnix(try #require(r.hostSocketPath("betterlink-instance-bbb")))
        defer { close(fd) }
        _ = lines(fd, 1)
        _ = c.wait(for: 2) // a's ping as b came, and the snapshot asked on connect
        var out = Data(#"{"type":"cmd","id":"x1","op":"close","tabId":7,"t":1}"#.utf8); out.append(0x0A)
        out.append(Data(#"{"type":"ack","id":"nope"}"#.utf8)); out.append(0x0A) // not a command: dropped
        out.append(Data("not json\n".utf8))
        out.append(Data(#"{"type":"cmd","id":"x2","op":"activate","tabId":8,"t":2}"#.utf8)); out.append(0x0A)
        #expect(write(fd, [UInt8](out), out.count) == out.count)
        let got = c.wait(for: 4).filter { $0.1["op"] as? String != "ping" }
        #expect(got.count == 3)
        #expect(got.dropFirst().map(\.0) == ["betterlink-instance-bbb", "betterlink-instance-bbb"])
        #expect(got.dropFirst().map { $0.1["id"] as? String } == ["x1", "x2"])
    }

    @Test func closingTheHostsRemovesTheirSocketsAndEndsTheApps() throws {
        let p = Place(), c = Commands(), r = relay(p, c)
        defer { r.stop() }
        _ = r.receive(request("betterlink-instance-aaa", []))
        let path = try #require(r.hostSocketPath("betterlink-instance-aaa"))
        let fd = connectUnix(path)
        defer { close(fd) }
        _ = lines(fd, 1)
        r.closeHosts()
        #expect(!FileManager.default.fileExists(atPath: path))
        #expect(r.instances.isEmpty)
        var buf = [UInt8](repeating: 0, count: 16)
        #expect(read(fd, &buf, buf.count) == 0) // the app sees the session end
        // The copy's next message opens a socket again.
        _ = r.receive(request("betterlink-instance-aaa", []))
        #expect(r.hostSocketPath("betterlink-instance-aaa") != nil)
    }

    /// A copy Safari stopped running (its add-on set up again under a new id)
    /// stayed connected beside the live one until Safari quit: eleven on
    /// MAC-MINI-16. Each new copy asks the others whether they are there.
    @Test func aCopyThatIsGoneIsLetGoWhenANewOneComes() throws {
        let p = Place(), c = Commands()
        let r = SafariRelay(groupSocketPath: p.group, hostDirectory: p.hosts, silence: 0.5, safariPid: { 4242 }, onCommand: { c.add($0, $1) })
        defer { r.stop() }
        let hello: [String: Any] = ["type": "hello", "extension": "0.9.1", "instance": "betterlink-instance-old"]
        _ = r.receive(request("betterlink-instance-old", [hello]))
        _ = r.receive(request("betterlink-instance-two", [["type": "hello", "instance": "betterlink-instance-two"]]))
        #expect(c.wait(for: 1).first?.0 == "betterlink-instance-old")
        _ = r.receive(request("betterlink-instance-old", [["type": "ack", "ok": true]]))
        usleep(800_000)
        #expect(r.instances == ["betterlink-instance-old", "betterlink-instance-two"], "both answer")

        _ = r.receive(request("betterlink-instance-new", [["type": "hello", "instance": "betterlink-instance-new"]]))
        let asked = c.wait(for: 3).dropFirst()
        #expect(Set(asked.map(\.0)) == ["betterlink-instance-old", "betterlink-instance-two"])
        #expect(asked.allSatisfy { $0.1["op"] as? String == "ping" && $0.1["type"] as? String == "cmd" })
        _ = r.receive(request("betterlink-instance-two", [["type": "ack", "ok": true]]))
        for _ in 0..<300 where r.instances.count > 2 { usleep(10_000) }
        #expect(r.instances == ["betterlink-instance-new", "betterlink-instance-two"])

        // It was only slow: its next message brings it back, known as before.
        _ = r.receive(request("betterlink-instance-old", [["type": "event", "kind": "tabActivated", "seq": 9]]))
        let fd = connectUnix(try #require(r.hostSocketPath("betterlink-instance-old")))
        defer { close(fd) }
        #expect(lines(fd, 2).last?["extension"] as? String == "0.9.1")
    }

    @Test func aRequestItCantReadIsRefused() {
        let p = Place(), c = Commands(), r = relay(p, c)
        defer { r.stop() }
        #expect(r.receive(Data("nope".utf8))["ok"] as? Bool == false)
        #expect(r.receive(request("../../etc", []))["ok"] as? Bool == false)
        #expect(r.receive(try! JSONSerialization.data(withJSONObject: ["instance": "betterlink-instance-a"]))["ok"] as? Bool == false)
        #expect(r.instances.isEmpty)
    }

    @Test func theGroupSocketAnswersEachRequest() throws {
        let p = Place(), c = Commands(), r = relay(p, c)
        defer { r.stop() }
        #expect(r.start() == .listening)
        let fd = connectUnix(p.group)
        #expect(fd >= 0)
        defer { close(fd) }
        var line = request("betterlink-instance-aaa", [["type": "event", "kind": "tabActivated", "seq": 1]]); line.append(0x0A)
        #expect(write(fd, [UInt8](line), line.count) == line.count)
        let answer = lines(fd, 1)
        #expect(answer.first?["ok"] as? Bool == true)
        #expect(r.instances == ["betterlink-instance-aaa"])
    }

    /// The app extension's side: one message out, the relay's answer back;
    /// nobody there answers "betterlink isn't running", so the extension backs off.
    @Test func theAppExtensionsAskReachesTheRelayOrSaysItIsntRunning() {
        let p = Place(), c = Commands(), r = relay(p, c)
        defer { r.stop() }
        let message: [String: Any] = ["instance": "betterlink-instance-aaa", "messages": [["type": "event", "kind": "tabActivated", "seq": 1]]]
        let down = SafariRelay.ask(message, at: p.group, timeout: 0.5)
        #expect(down["ok"] as? Bool == false)
        #expect(down["error"] as? String == "betterlink isn't running")
        #expect(r.start() == .listening)
        #expect(SafariRelay.ask(message, at: p.group)["ok"] as? Bool == true)
        #expect(r.instances == ["betterlink-instance-aaa"])
        #expect(SafariRelay.ask(nil, at: p.group)["ok"] as? Bool == false)
    }

    @Test func anotherLiveRelayKeepsTheGroupSocket() {
        let p = Place(), c = Commands()
        let first = relay(p, c), second = relay(p, c)
        defer { first.stop(); second.stop() }
        #expect(first.start() == .listening)
        #expect(second.start() == .taken)
        // Stopping the one that didn't take it leaves the other's socket.
        second.stop()
        #expect(FileManager.default.fileExists(atPath: p.group))
        first.stop()
        #expect(!FileManager.default.fileExists(atPath: p.group))
    }

    @Test func aCrashedOnesSocketIsReplaced() throws {
        let p = Place(), c = Commands()
        // A socket file nobody listens on, as a crashed betterlink leaves.
        let fd = try #require(try? SafariRelay.listen(at: p.group).get())
        close(fd)
        #expect(FileManager.default.fileExists(atPath: p.group))
        let r = relay(p, c)
        defer { r.stop() }
        #expect(r.start() == .listening)
        let probe = connectUnix(p.group)
        #expect(probe >= 0)
        close(probe)
    }

    @Test func theGroupSocketSitsInTheContainerMacOSGives() {
        let dir = URL(fileURLWithPath: "/Users/someone/Library/Group Containers/JJDAHS4TUV.com.wkoutre.betterlink")
        let path = SafariRelay.groupSocketPath(container: dir)
        #expect(path == "/Users/someone/Library/Group Containers/JJDAHS4TUV.com.wkoutre.betterlink/tabs.sock")
        #expect(path.utf8.count < 104)
    }

    /// The app starts the relay off the main thread, so a quit can stop it
    /// before it listens: it must not listen after that.
    @Test func aRelayStoppedBeforeItStartsNeverListens() {
        let p = Place(), c = Commands()
        let r = relay(p, c)
        r.stop()
        #expect(r.start() == .failed("stopped"))
        #expect(!FileManager.default.fileExists(atPath: p.group))
    }

#if canImport(Security)
    /// The test runner is signed without the app group, so it claims none
    /// (and an ad-hoc betterlink shows "needs a signed copy" without ever
    /// touching a group container).
    @Test func anUnsignedProcessClaimsNoAppGroup() {
        #expect(SafariRelay.claimedAppGroup() == nil)
    }
#endif

    /// macOS 15 asks "would like to access data from other apps", and holds
    /// the call until someone answers, when a Developer ID app reaches its
    /// group container by a path it built itself instead of through
    /// `containerURL(forSecurityApplicationGroupIdentifier:)` (#176). And the
    /// app's main thread never waits on the container.
    @Test func nothingBuildsTheGroupContainerPathByHand() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let sources = root.appendingPathComponent("Sources")
        let files = try #require(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil))
        var swift = 0
        for case let url as URL in files where url.pathExtension == "swift" {
            swift += 1
            let text = try String(contentsOf: url, encoding: .utf8)
            for line in text.split(separator: "\n") where !line.trimmingCharacters(in: .whitespaces).hasPrefix("//") {
                #expect(!line.contains("Group Containers"), "\(url.lastPathComponent): \(line)")
            }
        }
        #expect(swift > 50)
        let bridge = try String(contentsOf: sources.appendingPathComponent("Betterlink/SafariBridge.swift"), encoding: .utf8)
        let start = try #require(bridge.range(of: "func start()"))
        let body = bridge[start.upperBound...]
        let background = try #require(body.range(of: "DispatchQueue.global("))
        let lookup = try #require(body.range(of: "containerURL(forSecurityApplicationGroupIdentifier:"))
        let listen = try #require(body.range(of: "relay.start()"))
        #expect(background.lowerBound < lookup.lowerBound && lookup.lowerBound < listen.lowerBound)
    }
}
