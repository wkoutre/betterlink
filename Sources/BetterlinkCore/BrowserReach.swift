import Foundation

/// Whether a browser answers Accessibility, and what to do when it doesn't.
///
/// Each call the sidebar makes on the main thread waits at most a second. A
/// browser that misses one (still launching, or busy) used to be left alone
/// until it sent an event, and an idle browser behind another app sends none:
/// it never got a sidebar (issue 202). So one ask is left with it, off the
/// main thread, that waits as long as the browser takes: its answer is the
/// word that it can be looked at again. Nothing is asked on a timer while the
/// ask is out, and there is one at a time.
public struct BrowserReach: Equatable, Sendable {
    /// How long the ask that waits may wait. A browser hung for longer is
    /// asked again: the waiting is the browser's, not a poll.
    public static let patience = 60.0
    /// How many times in a row it is looked at again, or asked again after
    /// refusing at once, without a word of its own in between.
    static let limit = 5

    public enum Next: Equatable, Sendable {
        /// It answers: look at it again.
        case look
        /// Ask again, that many seconds from now.
        case ask(after: Double)
        /// Nothing until it is heard from.
        case rest
    }

    /// It missed a call and hasn't been heard from since.
    public private(set) var isStalled = false
    private var asking = false
    private var left = limit

    public init() {}

    /// A call got no answer in time. True when the ask that waits is to be
    /// sent now (none is out).
    public mutating func missed() -> Bool {
        isStalled = true
        guard !asking else { return false }
        asking = true
        return true
    }

    /// The browser sent an event. True when it was stalled: what was missed
    /// meanwhile is looked for.
    public mutating func heard() -> Bool {
        defer { isStalled = false }
        renew()
        return isStalled
    }

    /// Something else says it is there now (it finished launching, its
    /// extension connected): it has its looks afresh.
    public mutating func renew() { left = Self.limit }

    /// The ask that waits is over after `seconds`: answered, or not.
    public mutating func answered(_ answered: Bool, after seconds: Double) -> Next {
        asking = false
        // Heard from meanwhile, and looked at then.
        guard isStalled else { return .rest }
        // It waited its time out: a hung browser. Still waited for.
        if !answered, seconds >= Self.patience / 2 {
            asking = true
            return .ask(after: 0)
        }
        guard left > 0 else { return .rest }
        left -= 1
        if answered {
            isStalled = false
            return .look
        }
        // Refused at once: it is not far enough into its launch to be asked.
        asking = true
        return .ask(after: 1)
    }
}
