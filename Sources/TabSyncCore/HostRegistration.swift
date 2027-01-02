import Foundation

/// Registers betterlink's tab host with a Chromium-family browser, or with
/// Firefox and Zen, by writing one JSON file into the NativeMessagingHosts
/// folder the browser reads. That file is
/// the only thing outside betterlink's own folders that Tabs ever writes, and
/// only when the user asks for it per browser.
public enum HostRegistration {
    public static let hostName = "com.wkoutre.betterlink.tabs"
    /// The extension's Chrome Web Store item id. The "key" in
    /// browser-extension/manifest.json is that item's public key, so an unpacked
    /// copy has this id too and both match `allowed_origins`.
    public static let extensionId = "gjjllnebeeegbipppiclhlomdppbnljh"
    /// The extension's page in the Chrome Web Store, where every Chromium
    /// browser installs it from.
    public static let storePage = URL(string: "https://chromewebstore.google.com/detail/\(extensionId)")!
    static var origin: String { "chrome-extension://\(extensionId)/" }
    /// The Firefox add-on's id (browser-extension/firefox/manifest.json), which
    /// a Mozilla helper file allows by `allowed_extensions` instead of an origin.
    public static let geckoId = "tabs@betterlink"

    /// `dataFolder` is the browser's folder under ~/Library/Application Support
    /// (`Browser.dataFolder`, e.g. "Google/Chrome" or "Dia/User Data").
    public static func manifestURL(dataFolder: String, home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL {
        support(home).appendingPathComponent(dataFolder)
            .appendingPathComponent("NativeMessagingHosts/\(hostName).json")
    }

    /// The folder whose NativeMessagingHosts a browser really reads. Brave on
    /// macOS reads Google Chrome's, never its own: verified live on Brave
    /// 1.100 (158) with its default and a custom data folder (its log names
    /// the file it found). Dia does too: on Dia 1.58.2 the extension
    /// connected only once Chrome's file allowed it, with Dia's own file in
    /// place all along (2026-11-29). So these browsers and Chrome share one file.
    ///
    /// Firefox reads only ~/Library/Application Support/Mozilla's, whatever
    /// its own folder, and Zen reads that one too (zen-browser/desktop#13214:
    /// a file in Zen's own folder is not found).
    public static func readFolder(dataFolder: String) -> String {
        if mozillaReaders.contains(dataFolder) { return mozillaFolder }
        return dataFolder.hasPrefix("BraveSoftware/") || dataFolder == diaFolder ? chromeFolder : dataFolder
    }
    static let diaFolder = "Dia/User Data"
    static let chromeFolder = "Google/Chrome"
    static let mozillaFolder = "Mozilla"
    /// The data folders of the Firefox-family browsers whose extension can
    /// reach betterlink (`Browser.dataFolder`).
    static let mozillaReaders: Set<String> = ["Firefox", "zen"]

    /// Whether the browser with this data folder reads a Mozilla helper file,
    /// which names the add-on it allows instead of an extension origin.
    public static func isMozilla(dataFolder: String) -> Bool { readFolder(dataFolder: dataFolder) == mozillaFolder }

    /// The file the browser reads, which `state` checks.
    public static func readURL(dataFolder: String, home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL {
        manifestURL(dataFolder: readFolder(dataFolder: dataFolder), home: home)
    }

    /// The browser's own file, the mark of its own Set Up (`state`). For a
    /// Chromium browser it sits where that browser would read it
    /// (`manifestURL`). For Firefox and Zen it sits beside the shared file in
    /// Mozilla's folder: macOS 27 keeps other apps out of Firefox's own data
    /// folder (writes there fail with EPERM, verified live on macOS 27.2.1),
    /// and neither browser reads a file in its own folder anyway.
    public static func markURL(dataFolder: String, home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL {
        guard isMozilla(dataFolder: dataFolder) else { return manifestURL(dataFolder: dataFolder, home: home) }
        let name = dataFolder.replacingOccurrences(of: "/", with: "-")
        return support(home).appendingPathComponent(mozillaFolder)
            .appendingPathComponent("NativeMessagingHosts/betterlink-setup/\(name).json")
    }

    static func support(_ home: URL) -> URL { home.appendingPathComponent("Library/Application Support") }

    public static func manifest(hostPath: String, mozilla: Bool = false) -> Data {
        var obj: [String: Any] = [
            "name": hostName,
            "description": "betterlink Tabs: live tab sync with the betterlink app",
            "path": hostPath,
            "type": "stdio",
        ]
        if mozilla { obj["allowed_extensions"] = [geckoId] } else { obj["allowed_origins"] = [origin] }
        return try! JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys])
    }

    public enum State: Equatable, Sendable {
        case notInstalled
        case installed
        /// Registered, but not for this betterlink: the host binary is at another
        /// path (an older or moved betterlink), or the file allows another
        /// extension id (written before the extension took its store id).
        case stale(path: String)
    }

    /// Whether the file the browser reads (`readURL`) is set up for this
    /// betterlink. A browser that reads another's folder also needs its own
    /// file, the mark of its own Set Up: Uninstall there then reads as not
    /// set up, though the shared file stays for the other browser.
    public static func state(dataFolder: String, hostPath: String, home: URL = FileManager.default.homeDirectoryForCurrentUser) -> State {
        let own = markURL(dataFolder: dataFolder, home: home), read = readURL(dataFolder: dataFolder, home: home)
        if own != read, !FileManager.default.fileExists(atPath: own.path) { return .notInstalled }
        return ownState(read, hostPath: hostPath, mozilla: isMozilla(dataFolder: dataFolder))
    }

    /// Writes the manifest where the browser reads it and, for a browser that
    /// reads another's (`readFolder`), its mark too (`markURL`), so a Chromium
    /// browser works today and if it starts reading its own folder. Refuses when the
    /// browser's data folder does not exist (the browser was never run), so
    /// we never create a browser's folder for a browser that isn't used.
    public static func install(dataFolder: String, hostPath: String, home: URL = FileManager.default.homeDirectoryForCurrentUser) throws {
        let browserDir = support(home).appendingPathComponent(dataFolder)
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: browserDir.path, isDirectory: &isDir), isDir.boolValue else {
            throw NeverRun(folder: browserDir.path)
        }
        for url in Set([markURL(dataFolder: dataFolder, home: home), readURL(dataFolder: dataFolder, home: home)]) {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try manifest(hostPath: hostPath, mozilla: isMozilla(dataFolder: dataFolder)).write(to: url, options: .atomic)
        }
    }

    /// `install` refused: the browser's data folder isn't there, so the
    /// browser was never run on this Mac.
    public struct NeverRun: Error, Equatable {
        public let folder: String
    }

    /// What Set Up says when `install` throws: a browser never run is told to
    /// open it once; anything else (macOS refusing a write, a full disk)
    /// says what went wrong and nothing more.
    public static func failureText(browser: String, _ error: Error) -> String {
        if error is NeverRun { return "Open \(browser) once first, so its folder exists, then set it up." }
        var why = error.localizedDescription
        while why.hasSuffix(".") { why.removeLast() }
        return "Couldn't set up \(browser): \(why)."
    }

    /// What `uninstall` did.
    public enum Removal: Equatable, Sendable {
        case removed
        /// The shared file stays, because these browsers also read it and
        /// are still set up (`sharers`).
        case keptFor([String])
    }

    /// Removes the browser's own file, and the file it reads unless another
    /// set-up browser reads the same one. `sharers` are the other browsers'
    /// data folders (`Browser.dataFolder`) to weigh.
    @discardableResult
    public static func uninstall(dataFolder: String, sharers: [String] = [], home: URL = FileManager.default.homeDirectoryForCurrentUser) throws -> Removal {
        let own = markURL(dataFolder: dataFolder, home: home), read = readURL(dataFolder: dataFolder, home: home)
        if own != read, FileManager.default.fileExists(atPath: own.path) {
            try FileManager.default.removeItem(at: own)
            // Firefox's and Zen's marks have a folder of their own: gone with the last.
            let marks = own.deletingLastPathComponent()
            if isMozilla(dataFolder: dataFolder), (try? FileManager.default.contentsOfDirectory(atPath: marks.path))?.isEmpty == true {
                try? FileManager.default.removeItem(at: marks)
            }
        }
        let users = sharers.filter { $0 != dataFolder && readFolder(dataFolder: $0) == readFolder(dataFolder: dataFolder) && isSetUp(dataFolder: $0, home: home) }
        if !users.isEmpty { return .keptFor(users) }
        if FileManager.default.fileExists(atPath: read.path) { try FileManager.default.removeItem(at: read) }
        return .removed
    }

    /// Whether a browser still counts as set up for sharing the read file: a
    /// browser that reads another's folder by its own file, the folder's
    /// owner by having been run (its data folder holds Local State).
    static func isSetUp(dataFolder: String, home: URL) -> Bool {
        if readFolder(dataFolder: dataFolder) != dataFolder {
            return FileManager.default.fileExists(atPath: markURL(dataFolder: dataFolder, home: home).path)
        }
        return FileManager.default.fileExists(atPath: support(home).appendingPathComponent(dataFolder).appendingPathComponent("Local State").path)
    }

    /// A browser set up before betterlink knew where it reads (its own file
    /// is there, the read one isn't): writes the read one. Run at launch.
    @discardableResult
    public static func repair(dataFolder: String, hostPath: String, home: URL = FileManager.default.homeDirectoryForCurrentUser) -> Bool {
        let own = markURL(dataFolder: dataFolder, home: home), read = readURL(dataFolder: dataFolder, home: home)
        guard own != read, FileManager.default.fileExists(atPath: own.path), !FileManager.default.fileExists(atPath: read.path),
              ownState(own, hostPath: hostPath, mozilla: isMozilla(dataFolder: dataFolder)) == .installed else { return false }
        do {
            try FileManager.default.createDirectory(at: read.deletingLastPathComponent(), withIntermediateDirectories: true)
            try manifest(hostPath: hostPath, mozilla: isMozilla(dataFolder: dataFolder)).write(to: read, options: .atomic)
            return true
        } catch { return false }
    }

    static func ownState(_ url: URL, hostPath: String, mozilla: Bool) -> State {
        guard let d = try? Data(contentsOf: url),
              let obj = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return .notInstalled }
        let p = obj["path"] as? String ?? ""
        let allows = mozilla ? (obj["allowed_extensions"] as? [String] ?? []).contains(geckoId)
                             : (obj["allowed_origins"] as? [String] ?? []).contains(origin)
        return p == hostPath && allows ? .installed : .stale(path: p)
    }
}
