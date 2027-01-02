import Foundation
#if canImport(Security)
import Security
#endif
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

/// Safari's side of Tabs: what betterlink-tabhost is for a Chromium browser,
/// run inside the app.
///
/// Safari starts no helper of betterlink's. Its copy of the Tabs extension
/// rides in betterlink.app as an app extension, and Safari hands each of its
/// native messages to that app extension (`SafariWebExtensionHandler`), a
/// sandboxed process that lives for one message. It passes the message to
/// this relay over a socket in the app group's container, which both may use:
///
///   extension --sendNativeMessage--> app extension --group socket, one line--> relay
///   relay --host socket, NDJSON--> SyncHub (the app's and the command line's)
///   SyncHub --cmd--> relay --onCommand--> SafariBridge --dispatchMessage--> extension
///
/// Each copy of the extension (one per Safari profile) says which it is
/// (`instance`), and gets a host socket of its own in `SocketDirectory` that
/// behaves exactly like betterlink-tabhost's: it greets each app that connects
/// with the host's hello and the extension's last hello, asks the extension
/// for a snapshot for it, and hands the app's commands on. So the hubs see
/// Safari as one more browser and nothing in them knows the difference.
///
/// Safari never says that a copy stopped running (the extension was turned
/// off and on, or set up again under a new id), so when a copy it hasn't
/// heard from before sends its first message, the relay asks the others
/// whether they are there (`ping`) and lets go of those that stay silent.
///
/// Nothing here polls: every socket is read by a thread blocked in accept or
/// read.
public final class SafariRelay: @unchecked Sendable {
    /// The socket the app extension connects to, in the app group's
    /// container. `container` must come from
    /// `FileManager.containerURL(forSecurityApplicationGroupIdentifier:)`,
    /// never a path put together by hand: since macOS 15 a group container is
    /// protected, and macOS lets a Developer ID app in without asking only when
    /// it claims the group in its signature AND found the container through
    /// that call. Touching the folder any other way shows "would like to
    /// access data from other apps" and holds the call until someone answers.
    public static func groupSocketPath(container: URL) -> String {
        container.appendingPathComponent("tabs.sock").path
    }

#if canImport(Security)
    /// The app group this process is signed into (the first one its
    /// `com.apple.security.application-groups` entitlement claims), or nil
    /// for a build signed ad hoc or without the group. Read from the running
    /// process's own signature, so it is the group macOS will check, not one
    /// guessed from a certificate.
    public static func claimedAppGroup() -> String? {
        guard let task = SecTaskCreateFromSelf(nil),
              let groups = SecTaskCopyValueForEntitlement(task, "com.apple.security.application-groups" as CFString, nil) as? [String]
        else { return nil }
        return groups.first { !$0.isEmpty }
    }
#endif

    /// What the browser is called in a session (`BrowserSession.browser`).
    public static let browserName = "Safari"

    /// How starting went.
    public enum Start: Equatable, Sendable {
        case listening
        /// Another betterlink answers on the group socket: it keeps it.
        case taken
        case failed(String)
    }

    private let groupPath: String
    private let hostDir: String
    private let safariPid: @Sendable () -> Int
    private let onCommand: @Sendable (_ instance: String, _ command: Data) -> Void
    private let q = DispatchQueue(label: "betterlink.safari-relay")
    private var group: DispatchSourceRead?
    /// The group socket file this relay made, to remove only that one.
    private var groupIno: ino_t = 0
    private var hosts: [String: Host] = [:]
    /// How long a copy has to answer that it is there.
    private let silence: Double
    /// The last hello of each copy let go: a copy that was only slow says no
    /// new one with its next message.
    private var hellos: [String: Data] = [:]
    /// Set by `stop()`: a `start()` that runs after it (the app starts the
    /// relay off the main thread, so a quit can come first) listens no more.
    private var stopped = false

    /// `onCommand` gets every command an app sends one copy of the extension,
    /// as its JSON line, on the relay's queue. `safariPid` is Safari's process,
    /// for the host's hello (`BrowserSession.browserPid`).
    public init(groupSocketPath: String, hostDirectory: String = SocketDirectory.path, silence: Double = 10,
                safariPid: @escaping @Sendable () -> Int,
                onCommand: @escaping @Sendable (_ instance: String, _ command: Data) -> Void) {
        self.groupPath = groupSocketPath
        self.hostDir = hostDirectory
        self.silence = silence
        self.safariPid = safariPid
        self.onCommand = onCommand
    }

    deinit { stop() }

    /// Starts listening on the group socket. A socket there that another
    /// process answers on is left alone (another betterlink, a second copy
    /// of the app); one nobody answers on is a crashed one's and is replaced.
    public func start() -> Start {
        q.sync {
            guard !stopped else { return .failed("stopped") }
            guard group == nil else { return .listening }
            let dir = (groupPath as NSString).deletingLastPathComponent
            try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true,
                                                     attributes: [.posixPermissions: 0o700])
            let probe = connectUnix(groupPath)
            if probe >= 0 { sysClose(probe); return .taken }
            switch Self.listen(at: groupPath) {
            case .failure(let why): return .failed(why.description)
            case .success(let fd):
                var st = stat()
                if stat(groupPath, &st) == 0 { groupIno = st.st_ino }
                group = Self.acceptSource(fd, queue: q) { [weak self] client in self?.request(client) }
                return .listening
            }
        }
    }

    /// Stops listening and closes every host socket.
    public func stop() {
        q.sync {
            stopped = true
            if let g = group {
                var st = stat()
                if stat(groupPath, &st) == 0, st.st_ino == groupIno { unlink(groupPath) }
                g.cancel()
                group = nil
            }
            closeHostsOnQueue()
        }
    }

    /// Closes and removes every host socket (Safari quit: its copies are
    /// gone, and so are their sessions in every hub). They come back with the
    /// extension's next message.
    public func closeHosts() { q.sync { closeHostsOnQueue() } }

    /// The instances that have a host socket now, for tests and the trace.
    public var instances: [String] { q.sync { hosts.keys.sorted() } }

    /// The host socket for `instance`, once one exists.
    public func hostSocketPath(_ instance: String) -> String? { q.sync { hosts[instance]?.path } }

    /// Takes one request as the app extension sends it: one JSON object,
    /// `{instance, messages: [...]}`. Answers what the app extension hands back
    /// to the extension. Public for tests; the group socket calls it.
    public func receive(_ request: Data) -> [String: Any] {
        guard let obj = try? JSONSerialization.jsonObject(with: request) as? [String: Any],
              let instance = obj["instance"] as? String, Self.validInstance(instance),
              let messages = obj["messages"] as? [Any] else {
            return ["ok": false, "error": "not a betterlink Tabs request"]
        }
        return q.sync {
            guard let host = host(for: instance) else { return ["ok": false, "error": "betterlink couldn't open a socket for Safari"] }
            host.heard += 1
            for m in messages {
                guard let m = m as? [String: Any], JSONSerialization.isValidJSONObject(m),
                      let line = try? JSONSerialization.data(withJSONObject: m) else { continue }
                host.apps.fromBrowser(line, isHello: m["type"] as? String == "hello")
            }
            return ["ok": true]
        }
    }

    /// An instance id as the extension makes it: letters, digits and dashes,
    /// so it can go in a file name.
    static func validInstance(_ s: String) -> Bool {
        !s.isEmpty && s.count <= 100 && s.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
    }

    // MARK: - The app extension's side

    /// What the app extension does with one native message from Safari:
    /// sends it to the relay at `path` as one line and returns the answer.
    /// Nobody listening (betterlink isn't running), or no answer within
    /// `timeout` seconds, answers `{ok: false}` so the extension backs off.
    public static func ask(_ message: Any?, at path: String, timeout: Double = 2) -> [String: Any] {
        let notRunning: [String: Any] = ["ok": false, "error": "betterlink isn't running"]
        guard let message, JSONSerialization.isValidJSONObject(message),
              var line = try? JSONSerialization.data(withJSONObject: message) else {
            return ["ok": false, "error": "not a betterlink Tabs request"]
        }
        line.append(0x0A)
        let fd = connectUnix(path)
        guard fd >= 0 else { return notRunning }
        defer { sysClose(fd) }
        var tv = timeval()
        tv.tv_sec = .init(Int(timeout))
        tv.tv_usec = .init((timeout - Double(Int(timeout))) * 1_000_000)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        guard writeAllBytes(fd, line), let reply = readLine(fd),
              let obj = try? JSONSerialization.jsonObject(with: reply) as? [String: Any] else { return notRunning }
        return obj
    }

    // MARK: - Group socket (the app extension's requests)

    /// One request a connection: its line, then the answer. On a thread of
    /// its own: the app extension may be slow to write.
    private func request(_ fd: Int32) {
        Thread.detachNewThread { [weak self] in
            defer { sysClose(fd) }
            guard let line = Self.readLine(fd), let self else { return }
            var answer = (try? JSONSerialization.data(withJSONObject: pooled { self.receive(line) })) ?? Data()
            answer.append(0x0A)
            _ = writeAllBytes(fd, answer)
        }
    }

    // MARK: - Host sockets (what the hubs connect to)

    private func host(for instance: String) -> Host? {
        if let h = hosts[instance] { return h }
        try? FileManager.default.createDirectory(atPath: hostDir, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        // Short, so the path stays well inside a socket address.
        let tag = String(instance.replacingOccurrences(of: "betterlink-instance-", with: "").prefix(12))
        let path = "\(hostDir)/safari-\(tag)-\(getpid()).sock"
        guard case .success(let fd) = Self.listen(at: path) else { return nil }
        let hello: [String: Any] = ["type": "host", "browser": Self.browserName, "pid": Int(getpid()),
                                    "browserPid": safariPid(), "origin": "safari-web-extension"]
        let h = Host(path: path, hostHello: (try? JSONSerialization.data(withJSONObject: hello)) ?? Data())
        h.source = Self.acceptSource(fd, queue: q) { [weak self, weak h] client in
            guard let self, let h else { sysClose(client); return }
            self.app(client, joined: h, instance: instance)
        }
        if let hello = hellos.removeValue(forKey: instance) { h.apps.fromBrowser(hello, isHello: true) }
        askTheOthers()
        hosts[instance] = h
        return h
    }

    /// Asks every copy there is whether it still runs, and lets go of those
    /// that say nothing at all within `silence` seconds.
    private func askTheOthers() {
        guard !hosts.isEmpty, let ping = try? JSONEncoder().encode(Command.ping()) else { return }
        let asked = hosts.mapValues { (host: $0, heard: $0.heard) }
        for instance in asked.keys { onCommand(instance, ping) }
        q.asyncAfter(deadline: .now() + silence) { [weak self] in
            guard let self else { return }
            for (instance, a) in asked where a.host.heard == a.heard && self.hosts[instance] === a.host {
                self.hellos[instance] = a.host.apps.lastHello
                self.hosts[instance] = nil
                a.host.close()
            }
        }
    }

    /// An app connected to `instance`'s host socket (on the queue).
    private func app(_ fd: Int32, joined h: Host, instance: String) {
        guard h.apps.add(fd) else { sysClose(fd); return }
        // A new app needs the whole picture, as from betterlink-tabhost.
        // An id of its own: the extension runs each id once (link.js), and a
        // socket's number is used again.
        let ask: [String: Any] = ["type": "cmd", "id": "host-\(UUID().uuidString)", "op": "snapshot", "t": nowMs()]
        if let cmd = try? JSONSerialization.data(withJSONObject: ask) { onCommand(instance, cmd) }
        Thread.detachNewThread { [weak self] in
            var dec = LineDecoder()
            var buf = [UInt8](repeating: 0, count: 64 * 1024)
            while true {
                let n = read(fd, &buf, buf.count)
                if n <= 0 { if n < 0 && errno == EINTR { continue }; break }
                let lines = pooled { dec.feed(Data(buf[0..<n])) }
                for line in lines {
                    // Only well-formed commands go to the browser.
                    guard let obj = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                          obj["type"] as? String == "cmd", let self else { continue }
                    self.q.async { self.onCommand(instance, line) }
                }
            }
            h.apps.drop(fd)
        }
    }

    private func closeHostsOnQueue() {
        for h in hosts.values { h.close() }
        hosts = [:]
    }

    /// One instance's host socket and the apps connected to it.
    private final class Host: @unchecked Sendable {
        let path: String
        let apps: HostFanout
        var source: DispatchSourceRead?
        /// How many requests its copy sent.
        var heard = 0

        init(path: String, hostHello: Data) {
            self.path = path
            apps = HostFanout(hostHello: hostHello, close: { sysClose($0) })
        }

        func close() {
            let all = apps.close()
            unlink(path)
            source?.cancel()
            source = nil
            // Wakes each reader, which then drops its client.
            for c in all { shutdown(c, Int32(SHUT_RDWR)) }
        }
    }

    // MARK: - POSIX

    /// Binds and listens at `path`, giving the socket its name only once it is
    /// listening (as betterlink-tabhost does: a hub that finds a socket it
    /// can't connect to takes it for a crashed host's and removes it).
    static func listen(at path: String) -> Result<Int32, ListenError> {
        #if canImport(Darwin)
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        #else
        let fd = socket(AF_UNIX, Int32(SOCK_STREAM.rawValue), 0)
        #endif
        guard fd >= 0 else { return .failure(ListenError("socket() failed: \(errno)")) }
        let pending = path + ".new"
        unlink(pending)
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(pending.utf8)
        let fits = withUnsafeMutableBytes(of: &addr.sun_path) { raw -> Bool in
            guard bytes.count < raw.count else { return false }
            raw.copyBytes(from: bytes); raw[bytes.count] = 0
            return true
        }
        guard fits else { sysClose(fd); return .failure(ListenError("socket path too long: \(path)")) }
        #if canImport(Darwin)
        addr.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        #endif
        let bound = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard bound == 0 else { let e = errno; sysClose(fd); return .failure(ListenError("bind(\(pending)) failed: \(e)")) }
        chmod(pending, 0o600)
        guard sysListen(fd, 16) == 0 else { let e = errno; sysClose(fd); unlink(pending); return .failure(ListenError("listen failed: \(e)")) }
        guard rename(pending, path) == 0 else { let e = errno; sysClose(fd); unlink(pending); return .failure(ListenError("rename to \(path) failed: \(e)")) }
        return .success(fd)
    }

    struct ListenError: Error, CustomStringConvertible {
        let description: String
        init(_ d: String) { description = d }
    }

    /// Accepts on a listening socket whenever one is waiting, without a
    /// thread blocked in accept: cancelling the source closes the socket.
    static func acceptSource(_ fd: Int32, queue: DispatchQueue, onClient: @escaping (Int32) -> Void) -> DispatchSourceRead {
        _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)
        let src = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        src.setEventHandler {
            while true {
                let c = accept(fd, nil, nil)
                if c < 0 { if errno == EINTR { continue }; return }
                // An accepted socket takes the listener's O_NONBLOCK on macOS;
                // its reader blocks in read.
                _ = fcntl(c, F_SETFL, fcntl(c, F_GETFL) & ~O_NONBLOCK)
                noSigpipe(c)
                onClient(c)
            }
        }
        src.setCancelHandler { sysClose(fd) }
        src.resume()
        return src
    }

    static func noSigpipe(_ fd: Int32) {
        #if canImport(Darwin)
        var one: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
        #endif
    }

    /// Reads one line, at most 4 MB, from a socket that sends one.
    static func readLine(_ fd: Int32) -> Data? {
        var out = Data()
        var buf = [UInt8](repeating: 0, count: 64 * 1024)
        while out.count < 4 << 20 {
            let n = read(fd, &buf, buf.count)
            if n < 0 { if errno == EINTR { continue }; return nil }
            if n == 0 { return out.isEmpty ? nil : out }
            if let nl = buf[0..<n].firstIndex(of: 0x0A) {
                out.append(contentsOf: buf[0..<nl])
                return out
            }
            out.append(contentsOf: buf[0..<n])
        }
        return nil
    }
}

@inline(__always) private func sysClose(_ fd: Int32) {
    #if canImport(Darwin)
    _ = Darwin.close(fd)
    #else
    _ = Glibc.close(fd)
    #endif
}

@inline(__always) private func sysListen(_ fd: Int32, _ backlog: Int32) -> Int32 {
    #if canImport(Darwin)
    return Darwin.listen(fd, backlog)
    #else
    return Glibc.listen(fd, backlog)
    #endif
}
