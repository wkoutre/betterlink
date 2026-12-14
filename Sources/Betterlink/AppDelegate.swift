import AppKit
import BetterlinkCore
import Combine
import SwiftUI

private let kInternetEventClass = AEEventClass(0x4755524C)  // 'GURL'
private let kAEGetURL = AEEventID(0x4755524C)               // 'GURL'
private let keyDirectObject = AEKeyword(0x2D2D2D2D)         // '----'
private let keySenderPID = AEKeyword(0x73706964)            // 'spid'
private let kAEOpenApp = AEEventID(0x6F617070)              // 'oapp'
private let keyLaunchProperty = AEKeyword(0x70726474)       // 'prdt'
private let kLaunchedAsLoginItem = OSType(0x6C676974)       // 'lgit'

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, NSWindowDelegate {
    let model = AppModel()
    private var statusItem: NSStatusItem?
    private(set) var window: NSWindow?
    private var routedAtLaunch = false
    private var menuBarSetting: AnyCancellable?
    private var textSizeSetting: AnyCancellable?
    /// The last click anywhere on the Mac and the keys it was made with (`ClickKeys`).
    private var lastClick: ClickKeys?
    private var clickMonitor: Any?
    /// betterlink is activating itself (`activateSelf`), so the window comes forward.
    private var activatingSelf = false
    /// The window stepped out of the way of an activation it wasn't asked
    /// for (`LinkActivation`); it goes back under `above`, the window that
    /// was in front of it (nil: nothing was).
    private var keptBehind: KeptBehind?
    /// `before`: the app that was active when the link's activation came.
    private struct KeptBehind { var above: Int?; var before: NSRunningApplication? }
    /// The last app other than betterlink to be the active app.
    private var lastOtherApp: NSRunningApplication?

    /// SIGTERM, SIGINT and SIGHUP, turned into an ordinary quit.
    private var quitSignals: [DispatchSourceSignal] = []

    func applicationWillFinishLaunching(_ notification: Notification) {
        // This Mac's browser profiles, for a second Sidebar Profile to keep
        // the first showing where it did (SidebarLibrary.keepingShown).
        SidebarLibraryModel.shared.browserProfiles = { [model] in
            model.catalog.addingPlain(installed: model.browsers).profiles.map(\.ref)
        }
        // `kill`, `killall`, Ctrl-C in a terminal or a closed terminal end the
        // process without applicationWillTerminate, so the browser windows the
        // sidebar narrowed stayed narrow (280 pt per run, MAC-MINI-16,
        // 2026-12-11). Such a signal now quits the way the menu does.
        for sig in [SIGTERM, SIGINT, SIGHUP] {
            signal(sig, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: sig, queue: .main)
            source.setEventHandler {
                MainActor.assumeIsolated {
                    DragTrace.log("quit: signal \(sig), quitting the way the menu does")
                    NSApp.terminate(nil)
                }
            }
            source.resume()
            quitSignals.append(source)
        }
        NSAppleEventManager.shared().setEventHandler(self, andSelector: #selector(handleURL(_:reply:)),
                                                     forEventClass: kInternetEventClass, andEventID: kAEGetURL)
        // The app a link is clicked in, to give it the front back when the link goes nowhere.
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] n in
            guard let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return }
            MainActor.assumeIsolated { self?.lastOtherApp = app }
        }
        // Clicks in other apps, for the keys a link was clicked with. Mouse
        // events need no permission, unlike key events.
        clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseUp, .otherMouseUp]) { [weak self] e in
            let click = ClickKeys(at: e.timestamp, keys: Self.modifierKeys(e.modifierFlags))
            MainActor.assumeIsolated { self?.lastClick = click }
        }
    }

    /// Quitting gives the browser windows the sidebar narrowed their space back.
    func applicationWillTerminate(_ notification: Notification) {
        // A folder opened or closed a moment ago is in the file before the app is gone.
        SidebarLibraryModel.shared.flush()
        DragTrace.log("quit: giving the browser windows their space back")
        SidebarController.shared.giveSpaceBack()
        // Safari's sessions end in every hub now, not when one next fails to connect.
        SafariBridge.shared.stop()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        ProModel.shared.start()
        // Development aids for screenshots: BETTERLINK_APPEARANCE=light|dark.
        switch ProcessInfo.processInfo.environment["BETTERLINK_APPEARANCE"] {
        case "light": NSApp.appearance = NSAppearance(named: .aqua)
        case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
        default: break
        }
        // Listen before loading settings: loading can report a problem.
        NotificationCenter.default.addObserver(forName: .betterlinkNeedsAttention, object: nil, queue: .main) { _ in
            // A problem to read: not the moment for the first-run tour.
            Task { @MainActor in self.showWindow(offerTour: false) }
        }
        model.startConfig(resourceDirectory: Bundle.main.resourceURL ?? Bundle.main.bundleURL)
        model.listenForCLIChanges()
        setupMainMenu()
        NavInput.install { [weak self] in self?.window }
        _ = Updater.shared  // starts Sparkle's hourly check when it is on
        UsageStatsSender.shared.start(model: model)  // the daily anonymous note, unless turned off
        SidebarController.shared.restore()  // the Tabs sidebar, if it was on
        // Adds the menu bar icon now (unless it is turned off) and whenever
        // the setting changes, from the window or the CLI.
        menuBarSetting = model.$showsMenuBarIcon.removeDuplicates().receive(on: DispatchQueue.main).sink { [weak self] shown in
            MainActor.assumeIsolated { self?.setStatusItemShown(shown) }
        }
        // The window's smallest size follows the text size (BetterlinkWindow.minSize):
        // when a larger one is chosen, in the window or with the CLI, a window
        // now under it grows to it.
        textSizeSetting = model.$textSize.removeDuplicates().dropFirst().receive(on: DispatchQueue.main).sink { [weak self] _ in
            MainActor.assumeIsolated { self?.growToSmallestSize() }
        }
        // Started by macOS at login, not by the person: the window still opens
        // as it always has, but that is not the moment for the first-run tour.
        let launch = NSAppleEventManager.shared().currentAppleEvent
        let atLogin = launch?.eventID == kAEOpenApp
            && launch?.paramDescriptor(forKeyword: keyLaunchProperty)?.enumCodeValue == kLaunchedAsLoginItem
        // Opened by hand (not by a link): show the window. macOS says which
        // it was: a launch to open a link or a file is not a default launch.
        // (It used to wait 0.5 s for a link to arrive, which held the window
        // back that long on every launch by hand.)
        let byHand = notification.userInfo?[NSApplication.launchIsDefaultUserInfoKey] as? Bool ?? true
        // Once the menu bar icon has been drawn and handed to the window
        // server: building the window takes a few hundred ms, and a block
        // queued for "the next turn" still ran before that turn's drawing,
        // so the icon waited for the window (measured: icon 280-312 ms with
        // the old 0.5 s wait, 528-574 ms with an async block).
        if byHand { Self.afterNextCommit { if !self.routedAtLaunch { self.showWindow(offerTour: !atLogin) } } }
    }

    /// Runs `body` once, right after the run loop's next Core Animation
    /// commit (the order after CA's own before-waiting observer, 2000000),
    /// so whatever was laid out and drawn this turn is on its way to the
    /// screen before `body` starts.
    static func afterNextCommit(_ body: @escaping @MainActor () -> Void) {
        let observer = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, false, 2_000_001) { _, _ in
            MainActor.assumeIsolated { body() }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
    }

    // MARK: Activation

    /// An app that hands betterlink a link makes it the active app first
    /// (`LinkActivation`). Before AppKit brings the window forward for that,
    /// the window steps out, and the person sees only where the link opens.
    func applicationWillBecomeActive(_ notification: Notification) {
        guard let w = window, LinkActivation.keepsWindowBehind(startedByApp: activatingSelf,
                                                              eventWindow: NSApp.currentEvent?.windowNumber ?? 0,
                                                              windowVisible: w.isVisible) else { return }
        keptBehind = KeptBehind(above: LinkActivation.windowAbove(w.windowNumber, frontToBack: Self.onScreenWindows()),
                                before: lastOtherApp)
        w.orderOut(nil)
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        activatingSelf = false
    }

    /// The browser (or whatever comes next) is in front: the window goes back
    /// where it was, under the window that was in front of it.
    func applicationDidResignActive(_ notification: Notification) {
        guard let kept = keptBehind, let w = window else { return }
        keptBehind = nil
        if let above = kept.above, Self.onScreenWindows().contains(above) {
            w.order(.below, relativeTo: above)
        } else if kept.above == nil {
            w.orderFront(nil)  // nothing was in front of it; doesn't activate
        } else {
            w.orderBack(nil)
        }
    }

    /// Makes betterlink the active app on purpose, with its window in front.
    func activateSelf() {
        if !NSApp.isActive { activatingSelf = true }
        keptBehind = nil
        NSApp.activate(ignoringOtherApps: true)
    }

    /// A link made betterlink active and nothing came of it (Ask Where was
    /// cancelled): the app the link came from gets the front back, instead
    /// of betterlink staying active with nothing on screen.
    func linkWentNowhere(opener: String?) {
        // A click elsewhere cancelled it: the clicked app takes the front itself.
        guard let kept = keptBehind, NSApp.isActive, NSEvent.pressedMouseButtons == 0 else { return }
        // The app that was in front when the link came, else the one that sent
        // it. `NSApp.deactivate()` alone left betterlink active with nothing
        // on screen (macOS 27), so it is only the last resort.
        let back = [kept.before, opener.flatMap { NSRunningApplication.runningApplications(withBundleIdentifier: $0).first }]
            .compactMap { $0 }.first { !$0.isTerminated }
        if let back { back.activate() } else { NSApp.deactivate() }
    }

    /// Numbers of the normal on-screen windows, front to back.
    private static func onScreenWindows() -> [Int] {
        let info = (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]) ?? []
        return info.filter { ($0[kCGWindowLayer as String] as? Int) == 0 }.compactMap { $0[kCGWindowNumber as String] as? Int }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showWindow()
        return false
    }

    // MARK: Links

    @objc func handleURL(_ event: NSAppleEventDescriptor, reply: NSAppleEventDescriptor) {
        // Read the keys first: they are only held for a moment after the click.
        let keys = linkKeys()
        guard let raw = event.paramDescriptor(forKeyword: keyDirectObject)?.stringValue else { return }
        routedAtLaunch = true
        model.open(raw, opener: opener(of: event), modifiers: keys)
    }

    /// Local .html files: macOS hands those to the default browser too.
    func application(_ application: NSApplication, open urls: [URL]) {
        let keys = linkKeys()
        routedAtLaunch = true
        let event = NSAppleEventManager.shared().currentAppleEvent
        for url in urls { model.open(url.absoluteString, opener: event.flatMap(opener(of:)), modifiers: keys) }
    }

    /// The keys the link arriving now was clicked with (`ClickKeys`).
    private func linkKeys() -> ModifierKeys {
        ClickKeys.forLink(lastClick: lastClick, arrivedAt: ProcessInfo.processInfo.systemUptime, heldNow: Self.heldModifierKeys())
    }

    /// The modifier keys held down right now, anywhere on the Mac (the click
    /// happened in another app). Caps Lock and fn are left out.
    static func heldModifierKeys() -> ModifierKeys {
        modifierKeys(NSEvent.modifierFlags)
    }

    static func modifierKeys(_ flags: NSEvent.ModifierFlags) -> ModifierKeys {
        var keys: ModifierKeys = []
        if flags.contains(.control) { keys.insert(.control) }
        if flags.contains(.option) { keys.insert(.option) }
        if flags.contains(.shift) { keys.insert(.shift) }
        if flags.contains(.command) { keys.insert(.command) }
        return keys
    }

    /// Bundle id of the app that sent the link, when it is an app.
    private func opener(of event: NSAppleEventDescriptor) -> String? {
        let mine = Bundle.main.bundleIdentifier
        if let pid = event.attributeDescriptor(forKeyword: keySenderPID)?.int32Value, pid > 0,
           let id = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier, id != mine {
            return id
        }
        let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        return front == mine ? nil : front
    }

    // MARK: Window

    /// - Parameter offerTour: whether the first-run tour may open with the
    ///   window (once, until it is finished or skipped). Off when the window
    ///   opens to show something particular: a problem, or a page asked for.
    func showWindow(offerTour: Bool = true) {
        // `refreshPermissions`, below, reads the browsers' profiles and the
        // default browser too: once is enough.
        if window == nil {
            let w = NSWindow(contentRect: NSRect(origin: .zero, size: BetterlinkWindow.defaultSize),
                             styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                             backing: .buffered, defer: false)
            w.title = "betterlink"
            w.titleVisibility = .hidden
            w.titlebarAppearsTransparent = true
            w.isReleasedWhenClosed = false
            let host = NSHostingController(rootView: RootView().environmentObject(model))
            host.sizingOptions = []  // the window, not the content, sets the size
            w.contentViewController = host
            w.setContentSize(BetterlinkWindow.defaultSize)
            // Development aid for screenshots of a whole page: BETTERLINK_WINDOW_SIZE=880x1900.
            if let size = ProcessInfo.processInfo.environment["BETTERLINK_WINDOW_SIZE"]?.split(separator: "x").compactMap({ Double($0) }),
               size.count == 2 { w.setContentSize(NSSize(width: size[0], height: size[1])) }
            // The smallest size is held in windowWillResize, below.
            w.delegate = self
            // Closing the window on the tour ends the tour, like Skip.
            // The window lives as long as the app, so the observer is never removed.
            _ = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: w, queue: .main) { _ in
                MainActor.assumeIsolated { TourModel.shared.windowClosed() }
            }
            w.center()
            // AppKit keeps the frame in the app's own preferences: not from a
            // development or test run (MenuBarIcon.defaults).
            if (ProcessInfo.processInfo.environment["BETTERLINK_HOME"] ?? "").isEmpty { w.setFrameAutosaveName("betterlink.main.v4") }
            window = w
            // A frame saved at a smaller text size may be under today's smallest.
            growToSmallestSize()
        }
        model.refreshPermissions()
        activateSelf()
        window?.makeKeyAndOrderFront(nil)
        TourModel.shared.windowOpened(offer: offerTour)
    }

    /// Holds the window's smallest size: dragged smaller, it clips the page's
    /// edges (and the tour's buttons). `contentMinSize` can't hold it: the
    /// hosting view writes the window's size limits from its own on its first
    /// layout, and with `sizingOptions = []` those are zero.
    func windowWillResize(_ sender: NSWindow, to frameSize: NSSize) -> NSSize {
        let least = sender.frameRect(forContentRect: NSRect(origin: .zero, size: BetterlinkWindow.minSize)).size
        return NSSize(width: max(frameSize.width, least.width), height: max(frameSize.height, least.height))
    }

    /// Grows the window to its smallest size when it is under it, keeping its
    /// top left corner where it is and the window on its screen. The smallest
    /// size is larger at a larger text size, so a window can be under it
    /// without having been dragged there.
    private func growToSmallestSize() {
        guard let w = window else { return }
        let least = w.frameRect(forContentRect: NSRect(origin: .zero, size: BetterlinkWindow.minSize)).size
        let now = w.frame
        guard now.width < least.width || now.height < least.height else { return }
        var frame = NSRect(x: now.minX, y: now.maxY - max(now.height, least.height),
                           width: max(now.width, least.width), height: max(now.height, least.height))
        if let area = (w.screen ?? NSScreen.main)?.visibleFrame {
            frame.size.width = min(frame.width, area.width)
            frame.size.height = min(frame.height, area.height)
            frame.origin.x = min(max(frame.minX, area.minX), area.maxX - frame.width)
            frame.origin.y = min(max(frame.minY, area.minY), area.maxY - frame.height)
        }
        w.setFrame(frame, display: true, animate: w.isVisible)
    }

    // MARK: Keyboard menu

    /// betterlink runs without a Dock icon, so this menu bar is never on
    /// screen, but macOS still looks here for key equivalents while the window
    /// is in front. Without it, ⌘W, ⌘C, ⌘V and the rest do nothing.
    private func setupMainMenu() {
        let main = NSMenu()
        func submenu(_ title: String, _ items: [NSMenuItem]) -> NSMenu {
            let menu = NSMenu(title: title)
            items.forEach(menu.addItem)
            let holder = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            holder.submenu = menu
            main.addItem(holder)
            return menu
        }
        func item(_ title: String, _ action: Selector, _ key: String, _ mods: NSEvent.ModifierFlags = .command) -> NSMenuItem {
            let mi = NSMenuItem(title: title, action: action, keyEquivalent: key)
            mi.keyEquivalentModifierMask = mods
            return mi
        }
        _ = submenu("betterlink", [
            item("Hide betterlink", #selector(NSApplication.hide(_:)), "h"),
            item("Quit betterlink", #selector(NSApplication.terminate(_:)), "q"),
        ])
        _ = submenu("Edit", [
            item("Undo", Selector(("undo:")), "z"),
            item("Redo", Selector(("redo:")), "z", [.command, .shift]),
            .separator(),
            item("Cut", #selector(NSText.cut(_:)), "x"),
            item("Copy", #selector(NSText.copy(_:)), "c"),
            item("Paste", #selector(NSText.paste(_:)), "v"),
            item("Select All", #selector(NSText.selectAll(_:)), "a"),
        ])
        // Back and Forward through the window's pages, as in Finder and
        // browsers. The mouse's side buttons and trackpad swipes do the same (NavInput).
        let back = item("Back", #selector(goBack(_:)), "["), forward = item("Forward", #selector(goForward(_:)), "]")
        back.target = self
        forward.target = self
        _ = submenu("Go", [back, forward])
        let window = submenu("Window", [
            item("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"),
            // Same as the red button: the window hides and betterlink keeps running.
            item("Close", #selector(NSWindow.performClose(_:)), "w"),
        ])
        NSApp.mainMenu = main
        NSApp.windowsMenu = window
    }

    @objc func goBack(_ sender: Any?) { WindowNavigator.shared.goBack() }
    @objc func goForward(_ sender: Any?) { WindowNavigator.shared.goForward() }

    // MARK: Menu bar

    private func setStatusItemShown(_ shown: Bool) {
        if shown {
            if statusItem == nil { setupStatusItem() }
        } else if let item = statusItem {
            NSStatusBar.system.removeStatusItem(item)
            statusItem = nil
        }
    }

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = Self.menuBarGlyph()
        item.button?.setAccessibilityLabel("betterlink")
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        statusItem = item
    }

    /// The app icon's fork as an 18pt template image: macOS tints it for
    /// light and dark menu bars.
    static func menuBarGlyph() -> NSImage {
        let img = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { _ in
            NSColor.black.setStroke()
            NSColor.black.setFill()
            let stem = NSBezierPath()
            stem.lineWidth = 1.8; stem.lineCapStyle = .round
            stem.move(to: NSPoint(x: 3.5, y: 9)); stem.line(to: NSPoint(x: 8, y: 9))
            stem.stroke()
            for endY in [4.0, 14.0] {
                let p = NSBezierPath()
                p.lineWidth = 1.8; p.lineCapStyle = .round
                p.move(to: NSPoint(x: 8, y: 9))
                p.curve(to: NSPoint(x: 14, y: endY), controlPoint1: NSPoint(x: 10.5, y: 9), controlPoint2: NSPoint(x: 11.5, y: endY))
                p.stroke()
                NSBezierPath(ovalIn: NSRect(x: 13.2, y: endY - 1.8, width: 3.6, height: 3.6)).fill()
            }
            NSBezierPath(ovalIn: NSRect(x: 1.2, y: 6.7, width: 4.6, height: 4.6)).fill()
            return true
        }
        img.isTemplate = true
        return img
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        menu.addItem(withTitle: "Open betterlink…", action: #selector(openWindow), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Edit config.ts", action: #selector(editConfig), keyEquivalent: "").target = self
        // The way back into the tour for people who live in the menu bar.
        menu.addItem(withTitle: TourModel.shared.news.isEmpty ? "Show the Tour…" : "What's New…",
                     action: #selector(showTour), keyEquivalent: "").target = self
        let updater = Updater.shared
        if let ready = updater.readyVersion {
            let item = menu.addItem(withTitle: "Restart to Update to \(ready)", action: #selector(restartToUpdate), keyEquivalent: "")
            item.target = self
            item.toolTip = "Downloaded and checked. It also installs by itself the next time the Mac is left alone for two minutes, or when betterlink quits."
        } else if let found = updater.foundVersion {
            menu.addItem(withTitle: "Update to betterlink \(found)…", action: #selector(checkForUpdates), keyEquivalent: "").target = self
        } else if updater.isAvailable {
            menu.addItem(withTitle: "Check for Updates…", action: #selector(checkForUpdates), keyEquivalent: "").target = self
        }
        let sidebar = SidebarController.shared
        if sidebar.enabled {
            // The window in front's; with no browser in front, every window's.
            let item = menu.addItem(withTitle: sidebar.toggleTitle, action: #selector(toggleSidebar), keyEquivalent: "")
            item.target = self
            item.toolTip = "For the browser window in front: \(sidebar.shortcut.display) does the same. With no browser in front, for every window."
        }
        menu.addItem(.separator())
        let recent = model.log.recentLinks(10)
        let header = NSMenuItem(title: recent.isEmpty ? "No links yet" : "Recent links", action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)
        for e in recent {
            let title = "\(e.profileName ?? "not opened")  ·  \(e.link ?? "")"
            let mi = NSMenuItem(title: String(title.prefix(80)), action: #selector(copyLink(_:)), keyEquivalent: "")
            mi.target = self
            mi.representedObject = e.link
            mi.toolTip = e.message + "\nClick to copy the link."
            menu.addItem(mi)
        }
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit betterlink", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    }

    @objc private func openWindow() { showWindow() }
    @objc private func editConfig() { model.editConfig() }
    @objc private func showTour() {
        showWindow(offerTour: false)
        TourModel.shared.start(TourModel.shared.news.isEmpty ? .replay : .whatsNew)
    }
    @objc private func toggleSidebar() { SidebarController.shared.toggle() }
    @objc private func checkForUpdates() { Updater.shared.checkNow() }
    @objc private func restartToUpdate() { Updater.shared.restartToUpdate() }
    @objc private func copyLink(_ sender: NSMenuItem) {
        guard let s = sender.representedObject as? String else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(s, forType: .string)
    }
}

extension AppDelegate: NSMenuItemValidation {
    /// Back and Forward only while the window is in front with somewhere to
    /// go and nothing (a sheet, the tour) over its pages; every other item
    /// stays as it was.
    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(goBack(_:)): NavInput.available(in: window) && WindowNavigator.shared.can(.back)
        case #selector(goForward(_:)): NavInput.available(in: window) && WindowNavigator.shared.can(.forward)
        default: true
        }
    }
}
