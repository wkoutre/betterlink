import Foundation
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

/// The apps connected to one host socket (betterlink-tabhost's, or a Safari
/// profile's in SafariRelay), and what a new one is greeted with.
///
/// The extension says hello once, when it connects; an app that connects
/// later gets that hello replayed in its greeting. Greeting an app and adding
/// it to the list happen under one lock, and so do keeping a hello and sending
/// it on, so every app gets the extension's hello exactly once: in its
/// greeting or as it is sent, never neither. betterlink-tabhost used to read
/// the kept hello and add the app under two different locks, so a hello that
/// arrived between them reached no one: the app that had just connected (a
/// helper the browser started while betterlink was running) then never
/// learned which profile or version it was talking to. Live on MAC-MINI-24,
/// 2026-12-16: Dia's UTILITY profile showed as an unnamed profile with no
/// Sidebar Profile while `betterlink tabs helpers`, connecting later, named it.
///
/// Each app has a writer of its own, so one that stops reading holds up no
/// other and never the browser. It is let go once `limit` bytes wait for it;
/// an app that is let go connects again and asks for the whole list
/// (`SyncHub.rescan`).
public final class HostFanout: @unchecked Sendable {
    public typealias Writer = @Sendable (Int32, Data) -> Bool
    public typealias Closer = @Sendable (Int32) -> Void

    private let hostHello: Data
    private let write: Writer
    private let wake: Closer
    private let closeFd: Closer
    private let limit: Int
    private let lock = NSLock()
    private var clients: [Client] = []
    private var hello: Data?
    private var closed = false

    /// A connected app and what waits to be written to it.
    private final class Client: @unchecked Sendable {
        let fd: Int32
        let writer: DispatchQueue
        /// Bytes not written yet. Under the fan-out's lock.
        var waiting = 0
        /// Taken off the list: nothing more is written to it. Under the lock.
        var gone = false
        init(_ fd: Int32) { self.fd = fd; writer = DispatchQueue(label: "betterlink.tabs.app-\(fd)") }
    }

    /// `limit`: how many bytes may wait for one app; a snapshot of a few
    /// hundred tabs with their icons is some 2 MB. `write`, `wake` (ends a
    /// read or write under way) and `close` are the system's unless given
    /// (tests pass their own).
    public init(hostHello: Data, limit: Int = 32 << 20, write: Writer? = nil, wake: Closer? = nil, close: Closer? = nil) {
        self.hostHello = hostHello
        self.limit = limit
        self.wake = wake ?? { shutdown($0, Int32(SHUT_RDWR)) }
        self.write = write ?? { writeAllBytes($0, $1) }
        self.closeFd = close ?? { fd in
            #if canImport(Darwin)
            _ = Darwin.close(fd)
            #else
            _ = Glibc.close(fd)
            #endif
        }
    }

    /// The extension's hello, as kept for apps that connect later.
    public var lastHello: Data? { lock.withLock { hello } }

    /// Greets an app that connected (the host's hello, then the extension's
    /// last) and adds it. False when it went away at once or the host closed;
    /// the caller closes it then.
    public func add(_ client: Int32) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard !closed else { return false }
        var greet = hostHello; greet.append(0x0A)
        if let hello { greet.append(hello); greet.append(0x0A) }
        guard write(client, greet) else { return false }
        clients.append(Client(client))
        return true
    }

    /// One message from the browser, sent on to every app. A hello is kept
    /// for the apps that connect later in the same step.
    public func fromBrowser(_ line: Data, isHello: Bool) {
        var framed = line; framed.append(0x0A)
        // Kept and handed to the writers under the lock: an app being greeted
        // right now either has it in its greeting or is in this list, not neither.
        let behind = lock.withLock { () -> [Client] in
            if isHello { hello = line }
            for c in clients {
                c.waiting += framed.count
                if c.waiting <= limit { send(framed, to: c) }
            }
            return clients.filter { $0.waiting > limit }
        }
        for c in behind { drop(c.fd) }
    }

    /// Writes `data` to `c` after what already waits for it.
    private func send(_ data: Data, to c: Client) {
        c.writer.async { [self] in
            guard !lock.withLock({ c.gone }) else { return }
            let ok = write(c.fd, data)
            lock.withLock { c.waiting -= data.count }
            if !ok { drop(c.fd) }
        }
    }

    public func drop(_ client: Int32) {
        let had = lock.withLock { () -> Client? in
            guard let i = clients.firstIndex(where: { $0.fd == client }) else { return nil }
            clients[i].gone = true
            return clients.remove(at: i)
        }
        guard let had else { return }
        wake(client)
        // After a write under way: its number may be another's once closed.
        had.writer.async { [closeFd] in closeFd(client) }
    }

    /// Stops taking apps; answers the ones connected, for the caller to wake.
    public func close() -> [Int32] {
        lock.withLock {
            closed = true
            return clients.map(\.fd)
        }
    }

    /// Whether `line` is the extension's hello: read only when it could be.
    public static func isHello(_ line: Data) -> Bool {
        guard line.range(of: helloMark) != nil,
              let obj = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { return false }
        return obj["type"] as? String == "hello"
    }
    private static let helloMark = Data("\"hello\"".utf8)
}
