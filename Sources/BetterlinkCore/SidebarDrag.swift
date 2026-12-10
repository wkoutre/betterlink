import Foundation

/// What a row dragged from the sidebar carries: its key, as data of a type
/// only betterlink reads. As plain text, a web page the row was dropped on
/// opened "betterlink-saved:…" as an address.
public enum SidebarDrag {
    /// Declared in Info.plist (UTExportedTypeDeclarations) as data only: never
    /// text or a URL, which other apps take.
    public static let typeIdentifier = "com.wkoutre.betterlink.sidebar-item"

    public static func data(for key: String) -> Data { Data(key.utf8) }

    /// Several rows dragged as one (the picked rows): their keys, one to a
    /// line, in the order they are on screen.
    public static func joined(_ keys: [String]) -> String { keys.joined(separator: "\n") }

    /// The keys a drag carries: one, or several picked rows' (`joined`).
    public static func keys(in key: String) -> [String] {
        key.split(separator: "\n").map(String.init)
    }

    /// The start of a saved row's key (a favorite, saved link or folder).
    public static let savedPrefix = "betterlink-saved:"

    /// Whether a drag of `key` holds saved rows only: those go back to being
    /// tabs when dropped among the tabs, and have nothing to save.
    public static func onlySaved(_ key: String) -> Bool {
        let all = keys(in: key)
        return !all.isEmpty && all.allSatisfy { $0.hasPrefix(savedPrefix) }
    }

    /// The key in dropped data, or nil when there is none to read.
    public static func key(from data: Data) -> String? {
        guard !data.isEmpty else { return nil }
        return String(data: data, encoding: .utf8)
    }
}

/// A link dragged in from a web page, the address bar or another app (Notes,
/// Mail, a text file): what the sidebar saves when it is dropped on the
/// Favorites, a folder or between rows. Web addresses only, like the
/// importers: no files, folders or other schemes.
public enum DroppedLink {
    /// The link to save, or nil when nothing dropped is a web address.
    ///
    /// - Parameters:
    ///   - url: the dragged URL (`public.url`), when the drag had one.
    ///   - text: the dragged text, when it had no URL: one line that is an
    ///     http(s) address, nothing else.
    ///   - title: the dragged link's title (`public.url-name`), when given.
    public static func link(url: String?, text: String?, title: String?) -> SavedLink? {
        guard let address = address(url) ?? address(text) else { return nil }
        let name = (title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let host = URLComponents(string: address)?.host ?? address
        return SavedLink(title: name.isEmpty || name.contains("\n") ? host : name, url: address)
    }

    /// `s` as a web address: one http(s) address with a host, and only that.
    static func address(_ s: String?) -> String? {
        guard let s = s?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty,
              !s.contains(where: { $0.isWhitespace || $0.isNewline }),
              SidebarImport.isWeb(s),
              let c = URLComponents(string: s), let host = c.host, !host.isEmpty
        else { return nil }
        return s
    }
}
