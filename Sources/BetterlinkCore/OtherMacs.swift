import Foundation

/// What the Link Rules page and the editors say about rules and modifier
/// keys for a browser or profile this Mac doesn't have. They come from
/// another Mac through Sync: links pass them over here (`Router`), and they
/// stay as they are, so they keep working on the Macs they were made for.
public enum OtherMacs {
    /// The page's title for those rules, and the row that opens it.
    public static let title = "Rules for Other Macs"

    /// Under the title.
    public static let explanation = "These rules name a browser or profile this Mac doesn't have. They came from your other Macs through Sync and still work there. Here, links pass them over and go to the next rule that matches."

    /// Under one such rule.
    public static let ruleNote = "For a browser or profile this Mac doesn't have, so links pass it over here. It stays for your other Macs."

    /// On the page of one such profile.
    public static func profileNote(_ name: String) -> String {
        "This Mac doesn't have \(name), so links pass these rules over here. They stay for the Macs that have it."
    }

    /// Below the modifier keys this Mac uses, when some are for other Macs.
    public static func keysNote(_ count: Int) -> String {
        count == 1
            ? "1 more modifier key is for a browser or profile this Mac doesn't have. It stays for your other Macs and is passed over here."
            : "\(count) more modifier keys are for a browser or profile this Mac doesn't have. They stay for your other Macs and are passed over here."
    }
}
