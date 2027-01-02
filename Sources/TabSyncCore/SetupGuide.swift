import Foundation

/// Where the guided Tabs setup for one Chromium browser stands: the helper
/// file, then the extension, then a connection from it. The setup sheet and
/// `betterlink tabs helpers` read the same facts; this only orders them.
public struct TabsSetupGuide: Equatable, Sendable {
    public enum Step: Int, CaseIterable, Sendable {
        /// Set Up: the file that lets the browser start betterlink's helper.
        case helper = 1
        /// Added from the Chrome Web Store (an add-on file in Firefox and
        /// Zen), once per browser profile.
        case addExtension
        /// The extension said hello, and doesn't need reloading by hand.
        case connect
    }

    public enum Status: Equatable, Sendable { case done, current, later }

    public let helperSetUp: Bool
    public let connections: ExtensionConnections

    public init(helperSetUp: Bool, connections: ExtensionConnections) {
        self.helperSetUp = helperSetUp
        self.connections = connections
    }

    /// The step to do next, or nil when every step is done.
    public var current: Step? { Step.allCases.first { !isDone($0) } }

    /// Whether a step's own fact holds, whatever the steps before it say: a
    /// browser connected before its helper file went stale shows its
    /// connection as done, not greyed out.
    public func isDone(_ step: Step) -> Bool {
        switch step {
        case .helper: return helperSetUp
        case .addExtension: return !connections.profiles.isEmpty
        case .connect: return connections.state == .connected
        }
    }

    public func status(_ step: Step) -> Status {
        if isDone(step) { return .done }
        return step == current ? .current : .later
    }

    /// What the last step says: which profiles are connected, or what it waits for.
    /// `addOn`: Firefox or Zen (`ExtensionConnections.line`).
    public func connectLine(browser: String, addOn: Bool = false) -> String {
        switch connections.state {
        case .notRunning:
            return "Open \(browser). Each profile the extension connects in shows here."
        case .none:
            return helperSetUp
                ? "Waiting for the extension. This turns green a moment after you add it."
                : "Each profile the extension connects in shows here."
        case .connected, .outdated:
            return connections.line(browser: browser, helperSetUp: helperSetUp, addOn: addOn) ?? ""
        }
    }
}
