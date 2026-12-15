import Foundation

/// The one matcher for typed searches: the Command Bar, and `betterlink tabs
/// find` and `betterlink bar search` through it. Every word typed must match.
/// A word matches a title as a run of letters (best where a word starts) or as
/// letters in order close together ("bkm" for "Bookmark Manager"); it matches
/// the detail (a tab's address) and the keywords only as a run. A run beats
/// letters in order, a word start beats the middle of a word, the start of the
/// text beats later on, and keywords count for less than what is shown.
public enum FuzzyMatch {
    /// How well something matched, and which of its title's characters
    /// (offsets into `Array(title)`) to draw as matched.
    public struct Hit: Equatable, Sendable {
        public var score: Double
        public var positions: [Int]
    }

    /// What was typed, as lowercased words.
    public static func words(_ query: String) -> [String] {
        query.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
    }

    /// Every word in `title` (any way) or in `detail` or `keywords` (as a run),
    /// or nil. No words: nil, so nothing typed matches nothing.
    public static func match(_ words: [String], title: String, detail: String = "", keywords: String = "") -> Hit? {
        guard !words.isEmpty else { return nil }
        let t = Text(title), d = Text(detail), k = Text(keywords)
        var score = 0.0
        var positions = Set<Int>()
        for word in words {
            let w = Array(word)
            if let hit = t.run(w) ?? t.inOrder(w) {
                score += hit.score
                positions.formUnion(hit.positions)
            } else if let hit = d.run(w) {
                score += hit.score
            } else if let hit = k.run(w) {
                score += hit.score * 0.6
            } else {
                return nil
            }
        }
        return Hit(score: score, positions: positions.sorted())
    }

    /// A text read once: its characters as typed and lowercased.
    struct Text {
        let shown: [Character]
        let lower: [Character]

        init(_ s: String) {
            shown = Array(s)
            // One lowercased character for each shown one, so offsets line up.
            lower = shown.map { Character($0.lowercased().count == 1 ? $0.lowercased() : String($0)) }
        }

        /// A word starts at `i`: the text's start, after a space or mark, or a
        /// capital after a small letter ("camelCase").
        func startsWord(_ i: Int) -> Bool {
            if i == 0 { return true }
            let prev = shown[i - 1], cur = shown[i]
            if !(prev.isLetter || prev.isNumber) { return true }
            return prev.isLowercase && cur.isUppercase
        }

        func run(_ w: [Character]) -> Hit? {
            guard !w.isEmpty, w.count <= lower.count else { return nil }
            var first: Int?
            var i = 0
            while i + w.count <= lower.count {
                if lower[i] == w[0], Array(lower[i..<(i + w.count)]) == w {
                    if first == nil { first = i }
                    if startsWord(i) { first = i; break }
                }
                i += 1
            }
            guard let at = first else { return nil }
            let score = 100 + Double(w.count * 4) + (startsWord(at) ? 40 : 0) - Double(min(at, 30))
            return Hit(score: score, positions: Array(at..<(at + w.count)))
        }

        /// The letters in order, close together: never spread over more than
        /// twice the word's length and two, or every long text would match.
        func inOrder(_ w: [Character]) -> Hit? {
            guard !w.isEmpty else { return nil }
            var positions: [Int] = []
            var score = 20.0
            var from = 0
            var last = -2
            for ch in w {
                guard let found = lower[from...].firstIndex(of: ch) else { return nil }
                if startsWord(found) { score += 8 }
                if found == last + 1 { score += 6 } else if last >= 0 { score -= Double(min(found - last - 1, 6)) }
                positions.append(found)
                last = found
                from = found + 1
            }
            guard positions.last! - positions.first! + 1 <= w.count * 2 + 2 else { return nil }
            return Hit(score: score, positions: positions)
        }
    }
}
