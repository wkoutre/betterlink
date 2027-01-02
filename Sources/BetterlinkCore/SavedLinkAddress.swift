import Foundation

extension SavedLink {
    /// A typed address for a saved link (Edit Address, #42), or nil when it
    /// isn't one: a full http or https address with a host, or a bare
    /// "example.com/page" taken as https. What `sidebar add-link` and
    /// `sidebar update --url` take too. A bare one needs a dot (or to be
    /// localhost), so a word isn't taken for a site; with its http:// any host
    /// is fine, such as an office's "https://wiki/page".
    public static func address(typed raw: String) -> String? {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty, !s.contains(where: \.isWhitespace) else { return nil }
        let bare = s.range(of: #"^[a-zA-Z][a-zA-Z0-9+.-]*://"#, options: .regularExpression) == nil
        // "mailto:a@b.example" is another kind of address; "localhost:3000" has a port.
        if bare, s.range(of: #"^[a-zA-Z][a-zA-Z0-9+.-]*:(?![0-9]+([/?#]|$))"#, options: .regularExpression) != nil { return nil }
        let full = bare ? "https://" + s : s
        guard let u = URL(string: full), ["http", "https"].contains(u.scheme?.lowercased() ?? ""),
              let host = u.host, !host.isEmpty, !bare || host.contains(".") || host == "localhost" else { return nil }
        return full
    }
}
