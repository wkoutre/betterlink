/// Reordering a window's tabs by dragging one next to another.
public enum TabMove {
    /// The index to hand the browser's tab move so the tab now at `from` ends
    /// up just before (or, with `after`, just after) the tab now at `target`.
    /// The browser counts the index in the window as it is after the tab
    /// leaves, so moving right lands one lower. Nil when it is there already.
    public static func index(moving from: Int, nextTo target: Int, after: Bool) -> Int? {
        var to = after ? target + 1 : target
        if from < to { to -= 1 }
        return to == from ? nil : to
    }
}

extension TabMove {
    /// The moves that put `moving` (tab ids, in the order they should end up)
    /// together at `gap` in a window whose tabs are `order` (ids, left to
    /// right): `gap` is the place before the tab now at that position, or
    /// `order.count` for the end. Each move is the browser's (the index
    /// counted with the tab already taken out), to be sent in turn. Ids not
    /// in `order` are left out; a tab already where it belongs is not moved.
    public static func steps(_ moving: [Int], to gap: Int, in order: [Int]) -> [(tab: Int, index: Int)] {
        let present = Set(order)
        var seen = Set<Int>()
        let moving = moving.filter { present.contains($0) && seen.insert($0).inserted }
        let going = Set(moving)
        let g = min(max(gap, 0), order.count)
        let before = order[..<g].filter { !going.contains($0) }
        let after = order[g...].filter { !going.contains($0) }
        let final = before + moving + after
        var now = order
        var out: [(tab: Int, index: Int)] = []
        for (k, tab) in moving.enumerated() {
            let at = before.count + k
            let was = now.firstIndex(of: tab)
            now.removeAll { $0 == tab }
            // Just after what comes before it in the end: a tab staying put, or the last one placed.
            let index = at == 0 ? 0 : (now.firstIndex(of: final[at - 1]) ?? -1) + 1
            now.insert(tab, at: index)
            if was == index { continue }
            out.append((tab, index))
        }
        return out
    }
}
