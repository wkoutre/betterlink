import Foundation

/// Which browser profile a command means when it names no window: the one you
/// used last. Run from a terminal or by an agent, no browser window has the
/// focus, and the first connected by name was taken instead.
public enum FrontFirst {
    /// A window on screen, as the window server lists them, front to back.
    public struct OnScreen: Equatable, Sendable {
        public var pid: Int
        public var bounds: WindowBounds
        public init(pid: Int, bounds: WindowBounds) { self.pid = pid; self.bounds = bounds }
    }

    /// The sessions, the one in front first and the rest as they were: the
    /// one with the focused window in the app in front, then the one whose
    /// window is highest on screen. A browser's profiles share one process, so
    /// there its window is known by its frame; where no frame fits, the
    /// process says it alone. A window said to be focused counts only when
    /// nothing on screen tells.
    public static func order(_ sessions: [BrowserSession], frontPid: Int?, onScreen: [OnScreen]) -> [BrowserSession] {
        func focused(_ s: BrowserSession) -> Bool { s.store.windows.values.contains(where: \.focused) }
        guard let first = sessions.first(where: { $0.browserPid == frontPid && focused($0) })
                ?? onScreen.lazy.compactMap({ shown($0, sessions) }).first
                ?? onScreen.lazy.compactMap({ w in sessions.first { $0.browserPid == w.pid } }).first
                ?? sessions.first(where: focused) else { return sessions }
        return [first] + sessions.filter { $0.id != first.id }
    }

    /// The session a window on screen belongs to, when its frame says so or
    /// its process has one session only.
    private static func shown(_ w: OnScreen, _ sessions: [BrowserSession]) -> BrowserSession? {
        let of = sessions.filter { $0.browserPid == w.pid }
        if of.count == 1 { return of[0] }
        // Four edges, each within a point or so.
        let fits = of.filter { s in s.store.windows.values.contains { ($0.bounds?.distance(to: w.bounds)).map { $0 <= 8 } == true } }
        return fits.count == 1 ? fits[0] : nil
    }
}
