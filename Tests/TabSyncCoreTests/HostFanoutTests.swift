import Foundation
import Testing
@testable import TabSyncCore

/// Every app connected to a host socket gets the extension's hello exactly
/// once, whenever it connects (HostFanout).
@Suite struct HostFanoutTests {
    /// What each app was sent, and a way to hold one write open.
    final class Pipes: @unchecked Sendable {
        let lock = NSLock()
        var sent: [Int32: Data] = [:]
        var held: Int32?
        var closed: [Int32] = []
        let writing = DispatchSemaphore(value: 0)
        let release = DispatchSemaphore(value: 0)

        func write(_ fd: Int32, _ data: Data) -> Bool {
            let hold = lock.withLock { () -> Bool in
                guard held == fd else { return false }
                held = nil
                return true
            }
            if hold {
                writing.signal()
                release.wait()
            }
            lock.withLock { sent[fd, default: Data()].append(data) }
            return true
        }

        /// The lines `fd` was sent, once there are `n` (each app has a writer of its own).
        func lines(_ fd: Int32, _ n: Int) -> [String] {
            for _ in 0..<500 where lines(fd).count < n { usleep(10_000) }
            return lines(fd)
        }

        func lines(_ fd: Int32) -> [String] {
            let d = lock.withLock { sent[fd] ?? Data() }
            return String(decoding: d, as: UTF8.self).split(separator: "\n").map(String.init)
        }
    }

    static let host = Data(#"{"type":"host","browser":"Dia"}"#.utf8)
    static let hello = Data(#"{"type":"hello","instance":"betterlink-instance-u","extension":"0.6.0"}"#.utf8)
    static let event = Data(#"{"type":"event","kind":"tabUpdated","seq":1}"#.utf8)

    func fanout(_ p: Pipes) -> HostFanout {
        HostFanout(hostHello: Self.host, limit: 1000, write: { p.write($0, $1) }, wake: { _ in },
                   close: { fd in p.lock.withLock { p.closed.append(fd) } })
    }

    @Test func anAppThatConnectsAfterTheHelloGetsItInItsGreeting() {
        let p = Pipes()
        let f = fanout(p)
        f.fromBrowser(Self.hello, isHello: true)
        #expect(f.add(5))
        #expect(p.lines(5) == [String(decoding: Self.host, as: UTF8.self), String(decoding: Self.hello, as: UTF8.self)])
    }

    @Test func anAppConnectedBeforeTheHelloGetsItAsItComes() {
        let p = Pipes()
        let f = fanout(p)
        #expect(f.add(5))
        f.fromBrowser(Self.hello, isHello: true)
        f.fromBrowser(Self.event, isHello: false)
        #expect(p.lines(5, 3).filter { $0.contains("\"hello\"") }.count == 1)
        #expect(p.lines(5).last?.contains("tabUpdated") == true)
    }

    /// The MAC-MINI-24 case (2026-12-16): Dia started a helper while
    /// betterlink ran, so the app connected the moment the socket appeared,
    /// and the extension's hello came while the app was being greeted. The
    /// old host had read the kept hello (none yet) and not yet listed the app,
    /// so the hello went to no one and the app never learned the profile.
    @Test func aHelloThatComesWhileAnAppIsBeingGreetedReachesItOnce() {
        let p = Pipes()
        let f = fanout(p)
        p.lock.withLock { p.held = 5 }
        let greeted = DispatchSemaphore(value: 0)
        let sent = DispatchSemaphore(value: 0)
        // Threads of their own: the shared pool can be busy with other tests.
        Thread.detachNewThread { _ = f.add(5); greeted.signal() }
        #expect(p.writing.wait(timeout: .now() + 5) == .success, "the greeting never started")
        Thread.detachNewThread { f.fromBrowser(Self.hello, isHello: true); sent.signal() }
        // Give the hello every chance to slip past the greeting.
        Thread.sleep(forTimeInterval: 0.2)
        p.release.signal()
        #expect(greeted.wait(timeout: .now() + 5) == .success)
        #expect(sent.wait(timeout: .now() + 5) == .success)
        let hellos = p.lines(5, 2).filter { $0.contains("\"hello\"") }
        #expect(hellos.count == 1, "\(p.lines(5))")
        #expect(f.lastHello == Self.hello)
    }

    /// An app that stops reading (stopped in a debugger, hung) held up every
    /// message to the others, and in the end the browser's own.
    @Test func anAppThatStopsReadingHoldsUpNoOther() {
        let p = Pipes()
        let f = fanout(p)
        #expect(f.add(5))
        #expect(f.add(6))
        p.lock.withLock { p.held = 5 }
        let sent = DispatchSemaphore(value: 0)
        Thread.detachNewThread {
            for _ in 0..<3 { f.fromBrowser(Self.event, isHello: false) }
            sent.signal()
        }
        #expect(sent.wait(timeout: .now() + 5) == .success, "the browser's messages waited for it")
        #expect(p.lines(6, 4).count == 4)
        #expect(p.lines(5).count == 1)
        // It reads again: it gets everything, in order.
        p.release.signal()
        #expect(p.lines(5, 4) == p.lines(6))
    }

    /// What waits for it is kept only so far: past that it is let go, and
    /// takes the whole list again when it connects again.
    @Test func anAppTooFarBehindIsLetGo() {
        let p = Pipes()
        let f = fanout(p)
        #expect(f.add(5))
        #expect(f.add(6))
        p.lock.withLock { p.held = 5 }
        for _ in 0..<40 { f.fromBrowser(Self.event, isHello: false); usleep(1000) }
        #expect(p.lines(6, 41).count == 41)
        #expect(p.lock.withLock { p.closed } == [], "never closed while it is written to")
        p.release.signal()
        for _ in 0..<500 where p.lock.withLock({ p.closed.isEmpty }) { usleep(10_000) }
        #expect(p.lock.withLock { p.closed } == [5])
        #expect(p.lines(5).count <= 2, "nothing more goes to it")
    }

    @Test func aClosedHostTakesNoApps() {
        let p = Pipes()
        let f = fanout(p)
        #expect(f.add(5))
        #expect(f.close() == [5])
        #expect(!f.add(6))
    }

    @Test func onlyAHelloIsTakenForOne() {
        #expect(HostFanout.isHello(Self.hello))
        #expect(!HostFanout.isHello(Self.event))
        #expect(!HostFanout.isHello(Data(#"{"type":"event","title":"\"hello\""}"#.utf8)))
    }
}
