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
public final class HostFanout: @unchecked Sendable {
    public typealias Writer = @Sendable (Int32, Data) -> Bool
    public typealias Closer = @Sendable (Int32) -> Void

    private let hostHello: Data
    private let write: Writer
    private let closeFd: Closer
    private let lock = NSLock()
    private var clients: [Int32] = []
    private var hello: Data?
    private var closed = false

    /// `write` and `close` are the system's unless given (tests pass their own).
    public init(hostHello: Data, write: Writer? = nil, close: Closer? = nil) {
        self.hostHello = hostHello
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
        clients.append(client)
        return true
    }

    /// One message from the browser, sent on to every app. A hello is kept
    /// for the apps that connect later in the same step.
    public func fromBrowser(_ line: Data, isHello: Bool) {
        var framed = line; framed.append(0x0A)
        var gone: [Int32] = []
        if isHello {
            // Kept and sent under the lock: an app being greeted right now
            // either has it in its greeting or is in this list, not neither.
            lock.lock()
            hello = line
            for c in clients where !write(c, framed) { gone.append(c) }
            lock.unlock()
        } else {
            for c in lock.withLock({ clients }) where !write(c, framed) { gone.append(c) }
        }
        for c in gone { drop(c) }
    }

    public func drop(_ client: Int32) {
        let had = lock.withLock { () -> Bool in
            let had = clients.contains(client)
            clients.removeAll { $0 == client }
            return had
        }
        if had { closeFd(client) }
    }

    /// Stops taking apps; answers the ones connected, for the caller to wake.
    public func close() -> [Int32] {
        lock.withLock {
            closed = true
            return clients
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
