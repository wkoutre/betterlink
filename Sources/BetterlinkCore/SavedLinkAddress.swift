import Foundation

extension SavedLink {
    /// A typed address for a saved link (Edit Address, #42), or nil when it
    /// isn't one: a full http or https address with a host, or a bare
    /// "example.com/page" taken as https. The same addresses the CLI's
    /// `sidebar items update --url` takes, plus the bare form people type.
    public static func address(typed raw: String) -> String? {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty, !s.contains(where: \.isWhitespace) else { return nil }
        let full = s.range(of: #"^[a-zA-Z][a-zA-Z0-9+.-]*://"#, options: .regularExpression) != nil ? s : "https://" + s
        guard let u = URL(string: full), ["http", "https"].contains(u.scheme?.lowercased() ?? ""),
              let host = u.host, host.contains(".") || host == "localhost" else { return nil }
        return full
    }
}
