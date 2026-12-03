import AppKit
import TabSyncCore

/// Brings a hidden sidebar over the page when the pointer rests against the
/// screen's edge on its side (SidebarPeek, #26). Watches the pointer only
/// while it can do something: the sidebar is on, the setting is, an attached
/// browser's window is in front, and that window's sidebar is hidden or the
/// window is in full screen (`SidebarController.updatePeek`). Otherwise no
/// monitor and no timer run.
@MainActor
final class SidebarPeekWatcher {
    private weak var target: SidebarInstance?
    private var peek = SidebarPeek()
    /// The pointer as it moves over other apps' windows, and over ours.
    private var monitors: [Any] = []
    /// While a rest or a leave is timed, and while the sidebar is over the
    /// page (the pointer moving over it is ours, not the browser's).
    private var timer: Timer?
    /// A menu is open (a right-click's in the sidebar, or the gear's): it keeps the sidebar.
    private var menuOpen = false
    private var menuTokens: [NSObjectProtocol] = []

    init() {
        let center = NotificationCenter.default
        menuTokens.append(center.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.menuOpen = true }
        })
        menuTokens.append(center.addObserver(forName: NSMenu.didEndTrackingNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.menuOpen = false; self?.tick() }
        })
    }

    /// Watches for `instance`'s window from now on, or for none. A change of
    /// window takes the sidebar off the page of the one before at once.
    func watch(_ instance: SidebarInstance?) {
        if instance !== target {
            target?.endPeek(now: true)
            peek.reset()
            stopTimer()
            target = instance
        }
        if instance == nil { stopMonitors() } else { startMonitors() }
    }

    private func startMonitors() {
        guard monitors.isEmpty else { return }
        if let m = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved], handler: { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }) { monitors.append(m) }
        if let m = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved], handler: { [weak self] e in
            MainActor.assumeIsolated { self?.tick() }
            return e
        }) { monitors.append(m) }
    }

    private func stopMonitors() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
    }

    private func tick() {
        guard let i = target else { return stopTimer() }
        guard let places = i.peekPlaces() else {
            // Shown beside its window now, minimized, or on its way: never over the page too.
            if peek.isShown { i.endPeek(now: true) }
            peek.reset()
            return stopTimer()
        }
        let panel = i.peekPanel.flatMap { $0.isVisible ? $0.peekRest?.frame : nil }
        let change = peek.step(pointer: NSEvent.mouseLocation, zone: places.zone, panel: panel,
                               buttonsDown: NSEvent.pressedMouseButtons != 0, holding: menuOpen, now: CACurrentMediaTime())
        switch change {
        case .show: i.showPeek(at: places.frame)
        case .hide: i.endPeek()
        case .none: break
        }
        if peek.isTiming { startTimer() } else { stopTimer() }
    }

    private func startTimer() {
        guard timer == nil else { return }
        let t = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(t, forMode: .common) // also while a menu tracks
        timer = t
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }
}
