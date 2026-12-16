import Foundation

/// Which Space each Dia window shows, as Dia's own AppleScript says.
///
/// Dia's window title ("<Space>: <tab>", the only other place it says) can't
/// be trusted for it. On MAC-MINI-16 (Dia 1.60.1, 2026-12-16), switching a
/// window between Primary and Closet AI with Dia's own Ctrl+1 / Ctrl+2 or a
/// click in its sidebar left the title, both Accessibility's and the window
/// server's, on the old Space on 7 of the 9 switches where it had to change,
/// for as long as anyone watched (22 s), while the window showed the new one.
/// Dia's `active profile of window` was right after all 64 switches, 0.2 to
/// 0.6 s after the key or click. Dia has no Space id to read: the script's
/// profile has a name and a one-based index only, its saved window state
/// (`persistedWindowData`) never changed on a switch, and its databases are
/// encrypted. So a Space is known by its name.
///
/// When to ask: Accessibility's focused-element notification on Dia came on
/// 64 of 64 switches, and on no typing, idling or app switching; it also
/// comes on changing, opening or closing a tab, a reload or ⌘L.
public enum DiaWindows {
    /// What one Dia window shows: its Space's name and one-based index in the
    /// window's list of Spaces, every Space's name in that list, and the
    /// active tab's title and address. Dia's `active tab of window` was the
    /// shown Space's, and current, 2 s after each of 6 switches on
    /// MAC-MINI-16 (2026-12-16) while the window's title still named the old
    /// Space and its tab.
    public struct Shown: Equatable, Sendable {
        public var name: String
        public var index: Int
        public var names: [String]
        public var tabTitle: String
        public var tabURL: String
        public init(name: String, index: Int, names: [String], tabTitle: String = "", tabURL: String = "") {
            self.name = name; self.index = index; self.names = names; self.tabTitle = tabTitle; self.tabURL = tabURL
        }
    }

    /// The AppleScript: for each window, one line
    /// "<window id>\t<index>\t<name>\t<tab URL>\t<names>\t<tab title>",
    /// names joined by U+001F, the tab's title last (it may hold a tab). The Space's index and name come from one Apple
    /// event (`properties`): read apart, a read during a switch once paired
    /// one Space's name with the other's index. Dia is never started by it.
    /// The tab and newline are made outside Dia's tell: inside it, `tab` is
    /// Dia's tab class and printed the word "tab" (MAC-MINI-16).
    public static let script = """
    if application id "company.thebrowser.dia" is not running then return ""
    set sep to character id 9
    set nl to character id 10
    tell application id "company.thebrowser.dia"
      set out to ""
      set AppleScript's text item delimiters to (character id 31)
      repeat with w in windows
        set p to properties of (active profile of w)
        set ns to (name of every profile of w) as text
        set u to ""
        set t to ""
        try
          set a to properties of (active tab of w)
          set u to (URL of a) as text
          set t to (title of a) as text
        end try
        set out to out & (id of w) & sep & (index of p) & sep & (name of p) & sep & u & sep & ns & sep & t & nl
      end repeat
      return out
    end tell
    """

    /// The `osascript` arguments that run `script`.
    public static var osascriptArguments: [String] { ["-e", script] }

    /// What `script` printed, by window id. Nil when a line doesn't hold
    /// together: its name isn't the one at its index in its own list, as when
    /// the window was mid-switch. Then it is read again.
    public static func parse(_ output: String) -> [String: Shown]? {
        var out: [String: Shown] = [:]
        for line in output.split(whereSeparator: \.isNewline) where !line.isEmpty {
            let f = line.split(separator: "\t", maxSplits: 5, omittingEmptySubsequences: false).map(String.init)
            guard f.count == 6, !f[0].isEmpty, let index = Int(f[1]), !f[2].isEmpty else { return nil }
            let names = f[4].split(separator: "\u{1F}", omittingEmptySubsequences: false).map(String.init)
            guard names.indices.contains(index - 1), names[index - 1] == f[2] else { return nil }
            out[f[0]] = Shown(name: f[2], index: index, names: names, tabTitle: f[5], tabURL: f[3])
        }
        return out
    }

    /// The AppleScript window id in a Dia window's Accessibility identifier,
    /// "bigBrowserWindow_<id>" (Dia 1.60.1). Nil for anything else.
    public static func windowID(axIdentifier: String?) -> String? {
        guard let s = axIdentifier, s.hasPrefix(prefix) else { return nil }
        let id = String(s.dropFirst(prefix.count))
        return id.isEmpty ? nil : id
    }
    private static let prefix = "bigBrowserWindow_"

    /// The title a Dia window is paired by: Accessibility's `title` when it
    /// starts with the Space Dia says the window shows (`space`), else that
    /// Space and Dia's active tab title (`tab`). A title naming another Space
    /// is stale in its tab too: it still named the old Space's tab on
    /// MAC-MINI-16, and kept the window paired with the old profile's window
    /// by that tab. The Space a stale title names is the longest of `spaces`
    /// that starts it followed by ": ", else what comes before its first ": ".
    /// Without a tab title from Dia, the stale title's own tab stays.
    public static func title(_ title: String, showing space: String, spaces: [String], tab: String = "") -> String {
        let named: String?, rest: Substring
        if let known = spaces.filter({ !$0.isEmpty && title.hasPrefix($0 + ": ") }).max(by: { $0.count < $1.count }) {
            named = known
            rest = title.dropFirst(known.count + 2)
        } else if let colon = title.range(of: ": ") {
            named = String(title[..<colon.lowerBound])
            rest = title[colon.upperBound...]
        } else {
            named = nil
            rest = Substring(title)
        }
        if named == space { return title }
        return space + ": " + (tab.isEmpty ? rest : Substring(tab))
    }
}
