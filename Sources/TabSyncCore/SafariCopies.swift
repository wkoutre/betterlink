import Foundation

/// The copies of betterlink's Safari extension macOS has registered, and how
/// the copy Safari's extension talks to takes the extension back from the
/// others.
///
/// Safari finds an app's extension by its identifier, and every copy of
/// betterlink on the Mac carries one with the same identifier (an old
/// download, a build in another folder). Safari's ExtensionHelper, which
/// answers `SFSafariExtensionManager.getStateOfSafariExtension` and
/// `SFSafariApplication.dispatchMessage`, takes the FIRST copy PlugInKit lists
/// and answers SFErrorNoExtensionFound when that copy isn't the caller's. The
/// order changes from one helper process to the next. Measured on macOS 27
/// (MAC-MINI-16, 2026-12-18) with two notarized copies registered: 10 of 30
/// state calls answered NoExtensionFound, each one exactly when the other
/// copy came first in the helper's list; with one copy, 30 of 30 answered.
/// The app's own helper lives long, so its order sticks: on MAC-MINI-24, with
/// three old builds registered, every command the app sent Safari failed.
///
/// `pluginkit -r` takes a copy out of PlugInKit's registry (opening that copy
/// of betterlink registers it again), so `claim` runs it on every copy but
/// this one. Pure: the app passes a function that runs /usr/bin/pluginkit.
public enum SafariCopies {
    /// The Safari extension's bundle id (browser-extension/safari/Info.plist).
    public static let extensionId = "com.wkoutre.betterlink.safari"

    /// Every registered copy: -A every version, -D every copy of a version
    /// (pkd lists only one of each otherwise), -vvv with its path.
    public static let listArguments = ["-m", "-A", "-D", "-v", "-v", "-v", "-i", extensionId]

    /// The `Path = …` of each copy in pluginkit's listing, in its order.
    public static func paths(inPluginkitOutput text: String) -> [String] {
        text.split(whereSeparator: \.isNewline).compactMap { line in
            let t = line.trimmingCharacters(in: .whitespaces)
            guard t.hasPrefix("Path") else { return nil }
            let rest = t.dropFirst("Path".count).trimmingCharacters(in: .whitespaces)
            guard rest.hasPrefix("=") else { return nil }
            let path = rest.dropFirst().trimmingCharacters(in: .whitespaces)
            return path.isEmpty ? nil : path
        }
    }

    /// The paths that aren't `own`, compared as resolved file paths.
    public static func others(_ paths: [String], own: String) -> [String] {
        let mine = canonical(own)
        return paths.filter { canonical($0) != mine }
    }

    /// Takes every other copy out of the registry, until only `own` is listed
    /// or a copy won't go (then it stops: asking again changes nothing).
    /// Taking one out can bring a twin pkd held back into the list, so it
    /// lists again after each round. Returns the copies that went.
    /// `pluginkit(args)` runs pluginkit and returns what it printed, or nil
    /// when it couldn't run.
    public static func claim(own: String, pluginkit: (_ args: [String]) -> String?) -> [String] {
        var tried: [String] = []
        var left: [String] = []
        for _ in 0..<64 {
            guard let listing = pluginkit(listArguments) else { break }
            left = others(paths(inPluginkitOutput: listing), own: own)
            let fresh = left.filter { !tried.contains($0) }
            if fresh.isEmpty { break }
            for path in fresh {
                tried.append(path)
                _ = pluginkit(["-r", path])
            }
        }
        return tried.filter { !left.contains($0) }
    }

    private static func canonical(_ path: String) -> String {
        URL(fileURLWithPath: path).standardizedFileURL.resolvingSymlinksInPath().path
    }
}
