import AppKit
import TabSyncCore

/// Asks Dia which Space each of its windows shows (`DiaWindows`), when
/// Accessibility says something in Dia took the focus: Dia's window title
/// can't be trusted for it. One question at a time, off the main thread:
/// a question asked while one runs is asked once more when it ends, and an
/// answer that changed is asked once more, so a burst of focus changes ends
/// on an answer two reads agree on. Only while macOS already lets betterlink
/// control Dia (the tour's dia-automation step): this never makes macOS ask.
@MainActor
final class DiaSpaceReader {
    static let shared = DiaSpaceReader()

    /// The Dia watchers, told each new answer.
    private var watchers: [ObjectIdentifier: () -> BrowserWatcher?] = [:]
    private var running = false
    private var again = false
    /// Answers in a row that couldn't be read (mid-switch, -1719): asked again,
    /// up to a few, then left for the next focus change.
    private var misses = 0
    private(set) var last: [String: DiaWindows.Shown] = [:]
    private let queue = DispatchQueue(label: "betterlink.dia-windows", qos: .userInitiated)

    func register(_ watcher: BrowserWatcher) {
        watchers[ObjectIdentifier(watcher)] = { [weak watcher] in watcher }
        request()
    }

    func unregister(_ watcher: BrowserWatcher) { watchers[ObjectIdentifier(watcher)] = nil }

    /// Something in Dia took the focus: ask which Space its windows show.
    func request() {
        guard !watchers.isEmpty else { return }
        if running { again = true; return }
        running = true
        queue.async {
            let answer = Self.read()
            Task { @MainActor in self.finished(answer) }
        }
    }

    private enum Answer { case shown([String: DiaWindows.Shown]), unreadable, notAllowed }

    private func finished(_ answer: Answer) {
        running = false
        switch answer {
        case .shown(let shown):
            misses = 0
            if shown != last {
                last = shown
                for w in watchers.values.compactMap({ $0() }) { w.diaShown(shown) }
                // Read once more: the answer stands when two reads agree.
                again = true
            }
        case .unreadable:
            misses += 1
            if misses <= 3 { again = true }
        case .notAllowed:
            again = false
        }
        if again {
            again = false
            request()
        }
    }

    private nonisolated static func read() -> Answer {
        // Never makes macOS ask: only once betterlink may control Dia.
        let target = NSAppleEventDescriptor(bundleIdentifier: "company.thebrowser.dia")
        guard AEDeterminePermissionToAutomateTarget(target.aeDesc, typeWildCard, typeWildCard, false) == noErr else { return .notAllowed }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        p.arguments = DiaWindows.osascriptArguments
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return .unreadable }
        // A Dia that doesn't answer holds up no later question for long.
        let stop = DispatchWorkItem { if p.isRunning { p.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + 5, execute: stop)
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        stop.cancel()
        guard p.terminationStatus == 0, let shown = DiaWindows.parse(String(decoding: data, as: UTF8.self)) else { return .unreadable }
        return .shown(shown)
    }
}
