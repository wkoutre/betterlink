import Foundation

/// Commands sent to browsers and what each answered, so that a command says
/// it worked only when the browser said so.
public struct CommandAnswers {
    public typealias Answer = (ok: Bool, error: String?)

    /// One command, the browser it goes to, and what it does there ("close tab 12").
    public struct Step {
        public var command: Command
        public var session: BrowserSession
        public var what: String
        public init(_ command: Command, _ session: BrowserSession, _ what: String) {
            self.command = command; self.session = session; self.what = what
        }
    }

    /// How long a browser has to answer.
    public static let seconds = 5.0

    /// Sends every step, then waits for each answer. Nil when every browser
    /// did it, else what went wrong, for the person. A browser that left one
    /// unanswered is given no more time for the others.
    public static func run(_ steps: [Step], send: (Command, String) -> Void, wait: (String, Double) -> Answer?) -> String? {
        for s in steps { send(s.command, s.session.socketPath) }
        var silent = Set<String>(), done = 0
        var problem: String?
        for s in steps {
            guard let a = wait(s.command.id, silent.contains(s.session.id) ? 0.05 : seconds) else {
                silent.insert(s.session.id)
                problem = problem ?? "\(s.session.browser) didn't answer, so betterlink can't tell whether it could \(s.what). tabs list shows what is open now."
                continue
            }
            if a.ok { done += 1; continue }
            problem = problem ?? "\(s.session.browser) couldn't \(s.what): \(reason(a.error)). tabs list shows what is open now."
        }
        guard let problem else { return nil }
        return done == 0 ? problem : problem + " \(done) of \(steps.count) were done."
    }

    /// The browser's own words, without the full stop that ends them.
    static func reason(_ error: String?) -> String {
        var t = (error ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        while t.hasSuffix(".") { t.removeLast() }
        return t.isEmpty ? "it gave no reason" : t
    }
}
