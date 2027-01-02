import AppKit
import BetterlinkCore
import SwiftUI

/// A place in the window: a page and, on Link Rules, which of its views.
struct WindowPlace: Equatable {
    var page: RootView.Page
    var rules: RulesView = .profiles

    init(_ page: RootView.Page, rules: RulesView = .profiles) {
        self.page = page
        self.rules = page == .rules ? rules : .profiles
    }
}

/// The window's Back and Forward, the one owner of which page shows: the
/// navigation column, Link Rules' own views, the sidebar's "Sidebar
/// Settings…" and the tour all go through `go(to:)`, and ⌘[ / ⌘], a mouse's
/// side buttons and a trackpad swipe go Back and Forward (`NavInput`).
@MainActor
final class WindowNavigator: ObservableObject {
    static let shared = WindowNavigator()

    @Published private(set) var history: NavHistory<WindowPlace>

    var place: WindowPlace { history.current }
    var page: RootView.Page { history.current.page }

    /// Opens on the page last open (remembered between launches).
    /// BETTERLINK_PAGE picks the first page (a development aid for screenshots).
    private init() {
        let raw = ProcessInfo.processInfo.environment["BETTERLINK_PAGE"]
            ?? MenuBarIcon.defaults().string(forKey: "page") ?? RootView.Page.rules.rawValue
        history = NavHistory(WindowPlace(RootView.Page(rawValue: raw) ?? .rules))
    }

    func go(to place: WindowPlace) { update { $0.go(to: place) } }
    func go(to page: RootView.Page) { go(to: WindowPlace(page)) }
    /// A page's own back chevron: Back when it leads where Back would.
    func goUp(to place: WindowPlace) { update { $0.goUp(to: place) } }
    func goBack() { update { $0.goBack() } }
    func goForward() { update { $0.goForward() } }
    func go(_ direction: NavDirection) { direction == .back ? goBack() : goForward() }

    func can(_ direction: NavDirection) -> Bool {
        direction == .back ? history.canGoBack : history.canGoForward
    }

    /// Link Rules views that no longer exist (a profile whose last rule went
    /// away, the other-Macs list with nothing left in it) drop out of history.
    func removeRulesViews(where gone: @escaping (RulesView) -> Bool) {
        update { $0.removeAll(where: { $0.page == .rules && gone($0.rules) }, fallback: WindowPlace(.rules)) }
    }

    /// A page that isn't shown any more (the Log, turned off in General) drops
    /// out of history; a window on it goes to `fallback`.
    func removePage(_ gone: RootView.Page, fallback: RootView.Page) {
        update { $0.removeAll(where: { $0.page == gone }, fallback: WindowPlace(fallback)) }
    }

    private func update(_ change: (inout NavHistory<WindowPlace>) -> Void) {
        var h = history
        change(&h)
        guard h != history else { return }
        history = h
        MenuBarIcon.defaults().set(h.current.page.rawValue, forKey: "page")
    }
}

/// Back and Forward from the keyboard, the mouse and the trackpad, for the
/// main window only and never under a sheet or the tour:
/// - ⌘[ and ⌘] (the Go menu, which macOS reads key equivalents from)
/// - a mouse's side buttons (buttons 3 and 4)
/// - a three-finger swipe, when Trackpad settings swipe between pages with three fingers
/// - a two-finger sideways swipe, when they swipe with two (the default), tracked like Safari's
@MainActor
enum NavInput {
    private static var monitor: Any?

    /// Whether the window may go Back or Forward now: it is in front with
    /// nothing over its pages.
    static func available(in window: NSWindow?) -> Bool {
        guard let window, window.isKeyWindow, window.attachedSheet == nil else { return false }
        return TourModel.shared.session == nil
    }

    static func install(window: @escaping () -> NSWindow?) {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.otherMouseDown, .otherMouseUp, .swipe, .scrollWheel]) { event in
            MainActor.assumeIsolated { handle(event, window: window()) }
        }
    }

    /// Returns nil for an event it used, so nothing else acts on it.
    private static func handle(_ event: NSEvent, window: NSWindow?) -> NSEvent? {
        guard let window, event.window === window, available(in: window) else { return event }
        let nav = WindowNavigator.shared
        switch event.type {
        case .otherMouseDown, .otherMouseUp:
            guard let dir = NavDirection.mouseButton(event.buttonNumber) else { return event }
            // Act once, on the press, as browsers do; the release goes nowhere.
            if event.type == .otherMouseDown { nav.go(dir) }
            return nil
        case .swipe:
            guard let dir = NavDirection.swipe(deltaX: Double(event.deltaX)) else { return event }
            nav.go(dir)
            return nil
        case .scrollWheel:
            return trackScrollSwipe(event, nav: nav) ? nil : event
        default:
            return event
        }
    }

    /// Starts a two-finger swipe between pages on the first scroll of a
    /// sideways gesture with somewhere to go, and goes there when the fingers
    /// lift past the halfway mark; AppKit draws nothing, so the page simply
    /// changes, like System Settings.
    private static func trackScrollSwipe(_ event: NSEvent, nav: WindowNavigator) -> Bool {
        guard event.phase == .began, event.hasPreciseScrollingDeltas, NSEvent.isSwipeTrackingFromScrollEventsEnabled,
              let dir = NavDirection.scrollSwipe(deltaX: Double(event.scrollingDeltaX), deltaY: Double(event.scrollingDeltaY)),
              nav.can(dir) else { return false }
        var done = false
        event.trackSwipeEvent(options: [.lockDirection, .clampGestureAmount],
                              dampenAmountThresholdMin: dir == .back ? 0 : -1,
                              max: dir == .back ? 1 : 0) { _, phase, _, _ in
            guard phase == .ended, !done else { return }
            done = true
            MainActor.assumeIsolated { nav.go(dir) }
        }
        return true
    }
}
