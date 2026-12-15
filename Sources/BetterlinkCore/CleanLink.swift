import Foundation

/// A page's address without the parts that only track where it was shared
/// or clicked from (`utm_source`, `fbclid`, a YouTube `si`): what Copy Clean
/// Link puts on the clipboard. Only those query parameters go; the rest of
/// the address, its other parameters in their order and spelling, and the
/// part after `#`, stay exactly as they were.
public enum CleanLink {
    /// Parameters that track and do nothing else, on every site. Compared
    /// without regard to case.
    static let everywhere: Set<String> = [
        // Ad click ids.
        "fbclid", "gclid", "gclsrc", "dclid", "gbraid", "wbraid", "msclkid", "yclid", "twclid", "ttclid",
        "li_fat_id", "rb_clickid", "s_kwcid", "ef_id", "epik", "srsltid", "wickedid",
        // Mail and marketing tools.
        "mc_cid", "mc_eid", "_hsenc", "_hsmi", "__hstc", "__hssc", "__hsfp", "hsctatracking", "mkt_tok",
        "oly_anon_id", "oly_enc_id", "vero_id", "vero_conv", "_openstat", "__s",
        // Analytics links between sites.
        "_gl", "igshid",
    ]
    /// Families of tracking parameters: Google Analytics' `utm_`, Matomo's
    /// `mtm_` and Piwik's `pk_`.
    static let prefixes = ["utm_", "mtm_", "pk_"]
    /// Parameters that track on one site but could mean something on another.
    static let bySite: [(hosts: [String], keys: Set<String>)] = [
        (["youtube.com", "youtu.be", "spotify.com"], ["si"]),
        (["x.com", "twitter.com"], ["s", "t", "ref_src", "ref_url"]),
        (["instagram.com", "threads.net"], ["igsh"]),
        (["linkedin.com"], ["trk", "trackingid", "lipi"]),
        (["reddit.com"], ["share_id", "rdt"]),
        (["tiktok.com"], ["is_from_webapp", "sender_device", "_r", "_t"]),
        (["google.com"], ["ved", "ei", "sxsrf", "sca_esv", "sca_upv", "gs_lcrp", "gs_lp", "oq", "aqs", "sourceid", "sclient", "uact", "iflsig"]),
    ]

    /// `url` without its tracking parameters, and the names of those taken
    /// off in the order they stood. An address that isn't http or https, or
    /// has nothing to take off, comes back unchanged with none.
    public static func clean(_ url: String) -> (url: String, removed: [String]) {
        guard let scheme = url.range(of: "://"), ["http", "https"].contains(url[..<scheme.lowerBound].lowercased()),
              let q = url.firstIndex(of: "?") else { return (url, []) }
        let hash = url[q...].firstIndex(of: "#")
        // A `?` after the `#` is the fragment's own.
        if let h = url.firstIndex(of: "#"), h < q { return (url, []) }
        let query = url[url.index(after: q)..<(hash ?? url.endIndex)]
        let site = host(of: String(url[..<q]))
        let extra = bySite.filter { s in s.hosts.contains { site == $0 || site.hasSuffix("." + $0) } }.reduce(into: Set<String>()) { $0.formUnion($1.keys) }
        var kept: [Substring] = []
        var removed: [String] = []
        for part in query.split(separator: "&", omittingEmptySubsequences: false) {
            let name = String(part.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).first ?? "")
            let key = (name.removingPercentEncoding ?? name).lowercased()
            if !key.isEmpty, everywhere.contains(key) || extra.contains(key) || prefixes.contains(where: { key.hasPrefix($0) }) {
                removed.append(name)
            } else {
                kept.append(part)
            }
        }
        guard !removed.isEmpty else { return (url, []) }
        // Empty pieces left by `&&` or a trailing `&` go too once something was taken off.
        let rest = kept.filter { !$0.isEmpty }.joined(separator: "&")
        let fragment = hash.map { String(url[$0...]) } ?? ""
        return (String(url[..<q]) + (rest.isEmpty ? "" : "?" + rest) + fragment, removed)
    }

    /// What the toast says after a copy, from what `clean` took off.
    public static func summary(_ removed: [String]) -> String {
        switch removed.count {
        case 0: return "Nothing to take off"
        case 1: return "1 tracker taken off"
        default: return "\(removed.count) trackers taken off"
        }
    }

    /// The lowercased host of "scheme://user@host:port/path".
    static func host(of start: String) -> String {
        guard let s = start.range(of: "://") else { return "" }
        var rest = start[s.upperBound...]
        if let slash = rest.firstIndex(of: "/") { rest = rest[..<slash] }
        if let at = rest.lastIndex(of: "@") { rest = rest[rest.index(after: at)...] }
        if rest.hasPrefix("[") { return String(rest).lowercased() }
        if let colon = rest.firstIndex(of: ":") { rest = rest[..<colon] }
        return rest.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
    }
}
