/// The tabs a browser profile had in front, most recent first, for the tab
/// switcher (the Previous Tab and Next Tab shortcuts with previews on).
/// Unlike `TabHistory` nothing is dropped when you go back: every tab that
/// comes to the front moves to the head, the way Arc's and Dia's Control-Tab
/// order their tabs. In memory only, one per browser profile.
public struct TabRecency: Equatable, Sendable {
    /// More than a window holds in practice; the oldest go first.
    public static let capacity = 300
    /// Most recent first.
    public private(set) var tabs: [Int] = []

    public init() {}

    /// The tab now in front.
    public mutating func visited(_ id: Int) {
        if tabs.first == id { return }
        tabs.removeAll { $0 == id }
        tabs.insert(id, at: 0)
        if tabs.count > Self.capacity { tabs.removeLast(tabs.count - Self.capacity) }
    }

    /// The order the switcher shows one window's tabs in: the one in front
    /// (`active`) first, then the rest most recent first, then the tabs never
    /// in front since betterlink started, in the window's own order.
    /// `window`: the window's tabs in the browser's order.
    public func order(window: [Int], active: Int?) -> [Int] {
        let open = Set(window)
        var out = tabs.filter { open.contains($0) && $0 != active }
        if let active, open.contains(active) { out.insert(active, at: 0) }
        let seen = Set(out)
        out += window.filter { !seen.contains($0) }
        return out
    }
}

/// One use of the tab switcher: the window's tabs in `TabRecency` order and
/// the one chosen. Next Tab moves the choice one card on (its first press:
/// the tab you were on before), Previous Tab one card back (its first press:
/// the tab used longest ago); both wrap. Letting go switches to the chosen tab.
public struct TabSwitcher: Equatable, Sendable {
    /// The tab in front first.
    public let tabs: [Int]
    /// An index into `tabs`.
    public private(set) var selected: Int

    /// Nil when the window has no other tab to go to.
    public init?(tabs: [Int], forward: Bool) {
        guard tabs.count >= 2 else { return nil }
        self.tabs = tabs
        selected = forward ? 1 : tabs.count - 1
    }

    /// The tab letting go switches to.
    public var chosen: Int { tabs[selected] }

    /// One more press of Next Tab (`forward`) or Previous Tab.
    public mutating func step(forward: Bool) {
        let n = tabs.count
        selected = (selected + (forward ? 1 : n - 1)) % n
    }

    /// Chooses `id` (a click on its card). False when it isn't one of them.
    @discardableResult
    public mutating func choose(_ id: Int) -> Bool {
        guard let i = tabs.firstIndex(of: id) else { return false }
        selected = i
        return true
    }

    /// Carbon's Shift mask (`Shortcut.shift`).
    static let shift: UInt32 = 512

    /// The modifier keys that keep the switcher open, from the modifiers of
    /// the shortcut that opened it (Carbon masks): all of them but Shift, so
    /// that Previous Tab as ⌃⇧⇥ beside Next Tab as ⌃⇥ moves back and forth
    /// while ⌃ stays down. A valid shortcut always has ⌘, ⌃ or ⌥.
    public static func held(by modifiers: UInt32) -> UInt32 { modifiers & ~shift }

    /// Every one of the keys that keep it open is up: time to switch.
    /// `down`: the modifier keys down now (Carbon masks).
    public static func letGo(down: UInt32, hold: UInt32) -> Bool { down & hold == 0 }

    /// Which way an arrow key moves the choice while it is open: back for ←
    /// (key code 123), on for → (124), nil for any other key, or when the
    /// keys that keep it open aren't all down with it (Shift may come and go;
    /// no other modifier may join). `down`: Carbon masks.
    public static func arrow(keyCode: Int, down: UInt32, hold: UInt32) -> Bool? {
        guard keyCode == 123 || keyCode == 124 else { return nil }
        let shift: UInt32 = 512
        guard down & ~shift == hold else { return nil }
        return keyCode == 124
    }
}
