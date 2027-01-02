import Foundation

/// Chrome native messaging framing: a 32-bit length in native byte order
/// (little-endian on every Mac), then that many bytes of UTF-8 JSON.
public enum NativeFraming {
    /// Chrome refuses host -> browser messages over 1 MB.
    public static let maxOutbound = 1024 * 1024

    public static func encode(_ json: Data) -> Data {
        var len = UInt32(json.count).littleEndian
        var out = Data(bytes: &len, count: 4)
        out.append(json)
        return out
    }

    /// Accumulates bytes from the browser's stdout pipe and yields whole messages.
    public struct Decoder {
        private var buf = Data()
        public init() {}
        public mutating func feed(_ chunk: Data) -> [Data] {
            buf.append(chunk)
            var out: [Data] = []
            while buf.count >= 4 {
                let b = [UInt8](buf.prefix(4))
                let len = Int(UInt32(b[0]) | UInt32(b[1]) << 8 | UInt32(b[2]) << 16 | UInt32(b[3]) << 24)
                guard buf.count >= 4 + len else { break }
                out.append(Data(buf.dropFirst(4).prefix(len)))
                buf = Data(buf.dropFirst(4 + len))
            }
            return out
        }
    }
}

/// Newline-delimited JSON, used on the host <-> app Unix socket.
/// JSON.stringify and JSONEncoder never emit a raw newline, so "\n" is a safe delimiter.
public struct LineDecoder {
    private var buf = Data()
    public init() {}
    public mutating func feed(_ chunk: Data) -> [Data] {
        buf.append(chunk)
        var out: [Data] = []
        while let nl = buf.firstIndex(of: 0x0A) {
            let line = buf[buf.startIndex..<nl]
            if !line.isEmpty { out.append(Data(line)) }
            buf = Data(buf[buf.index(after: nl)...])
        }
        return out
    }
}

/// Where hosts put their sockets and the app looks for them.
public enum SocketDirectory {
    /// `BETTERLINK_TABS_SOCKET_DIR` moves it; under `BETTERLINK_HOME` (tests
    /// and development) it is one of that folder's own, so such a run never
    /// reaches the browsers the installed betterlink is connected to. The
    /// browser starts the host, so a browser under test is started with the
    /// same variables as the app.
    public static var path: String { path(environment: ProcessInfo.processInfo.environment) }

    static func path(environment: [String: String]) -> String {
        if let o = environment["BETTERLINK_TABS_SOCKET_DIR"], !o.isEmpty { return o }
        if let home = environment["BETTERLINK_HOME"], !home.isEmpty {
            let folder = URL(fileURLWithPath: (home as NSString).expandingTildeInPath, isDirectory: true).standardizedFileURL.path
            let inside = folder + "/tabs-sockets"
            // Room for a few letters of the browser's name and any process
            // id. Else a short folder named after this one, the same in
            // every process (TMPDIR, or a seeded hash, would not be).
            if hostSocket(in: inside, browser: "browser", pid: 9_999_999)?.contains("/brow") == true { return inside }
            let hash = folder.utf8.reduce(0xcbf2_9ce4_8422_2325 as UInt64) { ($0 ^ UInt64($1)) &* 0x100_0000_01b3 }
            return "/tmp/betterlink-\(getuid())-\(String(hash, radix: 16))"
        }
        #if os(macOS)
        return NSHomeDirectory() + "/Library/Application Support/betterlink-tabs/sockets"
        #else
        return NSTemporaryDirectory() + "betterlink-tabs-sockets"
        #endif
    }

    /// The longest path a Unix socket's address holds, less its closing 0:
    /// 103 bytes on macOS, 107 on Linux.
    public static let longestPath = 103

    /// A tab host's socket in `dir`: named after its browser (`slug`) and its
    /// process, the browser's name cut short so the path fits a socket's
    /// address, and nil when even one letter of it doesn't. A host's socket
    /// is found by its folder and ".sock", never by its name. A long browser
    /// name in a long folder (Chrome for Testing's 22 letters in a test's
    /// temporary folder, MAC-MINI-16, 2026-12-11) went past 103 bytes, and the
    /// host stopped at its first line, the browser saying only that the
    /// native host had exited.
    public static func hostSocket(in dir: String, browser slug: String, pid: Int, longest: Int = longestPath) -> String? {
        let tail = "-\(pid).sock"
        let room = longest - dir.utf8.count - 1 - tail.utf8.count
        guard room >= 1 else { return nil }
        var name = ""
        for c in slug.isEmpty ? "browser" : slug {
            guard name.utf8.count + String(c).utf8.count <= room else { break }
            name.append(c)
        }
        // A first letter longer than the room (a name in another script): its process alone names it.
        return "\(dir)/\(name.isEmpty ? "b" : name)\(tail)"
    }
}
