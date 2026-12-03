/// The tabs a browser profile had in front lately, most recent last, for
/// the sidebar's Previous Tab and Next Tab shortcuts (#46). Like a web
/// page's history: going back and then to another tab drops what was ahead.
/// In memory only, one per browser profile.
public struct TabHistory: Equatable, Sendable {
    public static let capacity = 20
    public private(set) var tabs: [Int] = []
    /// Where Previous and Next have got to: an index into `tabs`.
    public private(set) var at = -1

    public init() {}

    /// The tab now in front. One Previous or Next just went to changes
    /// nothing; any other drops the tabs ahead and becomes the latest.
    public mutating func visited(_ id: Int) {
        if tabs.indices.contains(at), tabs[at] == id { return }
        if at < tabs.count - 1 { tabs.removeSubrange((at + 1)...) }
        tabs.removeAll { $0 == id }
        tabs.append(id)
        if tabs.count > Self.capacity { tabs.removeFirst(tabs.count - Self.capacity) }
        at = tabs.count - 1
    }

    /// The tab Previous goes to, skipping tabs no longer `open`, or nil.
    public mutating func back(open: Set<Int>) -> Int? { step(-1, open: open) }

    /// The tab Next goes to, skipping tabs no longer `open`, or nil.
    public mutating func forward(open: Set<Int>) -> Int? { step(1, open: open) }

    private mutating func step(_ by: Int, open: Set<Int>) -> Int? {
        var i = at + by
        while tabs.indices.contains(i) {
            if open.contains(tabs[i]) { at = i; return tabs[i] }
            i += by
        }
        return nil
    }
}
