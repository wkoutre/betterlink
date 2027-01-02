import Foundation

/// The fallback rules.json last named, remembered on this Mac: while that file
/// doesn't load, links still open where the person chose.
public enum LastFallback {
    public static let defaultsKey = "lastFallback"

    /// Keeps what a rules.json that loaded names (nil: none chosen).
    public static func remember(_ stored: ProfileRef?, in defaults: UserDefaults) {
        guard stored != remembered(in: defaults) else { return }
        if let stored { defaults.set([stored.browser, stored.directory], forKey: defaultsKey) } else { defaults.removeObject(forKey: defaultsKey) }
    }

    public static func remembered(in defaults: UserDefaults) -> ProfileRef? {
        guard let s = defaults.stringArray(forKey: defaultsKey), s.count == 2 else { return nil }
        return ProfileRef(browser: s[0], directory: s[1])
    }
}
