// motion-lab: a throwaway prototype that tries sidebar show/hide motions on a
// real browser window and measures each the same way. Not part of the app.
//
//   swiftc -O scripts/motion-lab.swift -o .build/motion-lab
//   .build/motion-lab --mode glide|cdp|standin --browser chrome|brave|dia [options]
//
// Modes:
//   glide    the browser resized through Accessibility every frame, the next
//            frame sent once the last is on screen (main's per-frame glide:
//            left show = position then size, left hide = size then position).
//   cdp      the same per-frame resize, but each frame is one
//            Browser.setWindowBounds over the DevTools protocol, which is the
//            call chrome.windows.update makes inside the browser (one atomic
//            setFrame instead of two Accessibility calls).
//   standin  a picture of the browser (ScreenCaptureKit) shown in a window of
//            ours over it and animated at full frame rate; the real browser
//            is resized once underneath, then the picture fades away.
//
// The sidebar is a plain colored panel of ours, revealed like betterlink's.
// --browser chrome|brave|dia launches a SEPARATE throwaway instance of that
// browser (its own temporary profile, a DevTools port) and quits only that
// instance at the end; the person's own browser windows are never touched.
// --pid N uses that app's front window instead (glide and standin only); it is
// put back where it was at the end.
//
// Needs Accessibility for the app this runs from, and Screen Recording for
// standin. Writes <out>/<label>.csv (every tick) and <out>/<label>.json
// (one line per motion), and prints a summary.
import AppKit
import ApplicationServices
import Foundation
import QuartzCore
import ScreenCaptureKit

setvbuf(stdout, nil, _IOLBF, 0)

// MARK: - Options

struct Options {
    var mode = "glide"
    var browser = "chrome"
    var pid: pid_t = 0
    var side = "left"
    var width: CGFloat = 280
    var runs = 10
    var port = 9333
    var cut = "middle"          // standin: middle | translate | crop
    var fadeMs = 80.0
    var duration = 0.22
    var frame = CGRect(x: 160, y: 120, width: 1280, height: 820) // closed frame, global top-left points
    var fill = false
    var out = "/tmp/motion-lab"
    var url = "https://en.wikipedia.org/wiki/Window_manager"
    var keep = false
    var label = ""
    var pause = 0.35

    static func parse() -> Options {
        var o = Options()
        var a = Array(CommandLine.arguments.dropFirst())
        func value() -> String {
            guard !a.isEmpty else { die("missing value") }
            return a.removeFirst()
        }
        while !a.isEmpty {
            let k = a.removeFirst()
            switch k {
            case "--mode": o.mode = value()
            case "--browser": o.browser = value()
            case "--pid": o.pid = pid_t(value()) ?? 0; o.browser = "pid"
            case "--side": o.side = value()
            case "--width": o.width = CGFloat(Double(value()) ?? 280)
            case "--runs": o.runs = Int(value()) ?? 10
            case "--port": o.port = Int(value()) ?? 9333
            case "--cut": o.cut = value()
            case "--fade-ms": o.fadeMs = Double(value()) ?? 80
            case "--duration": o.duration = Double(value()) ?? 0.22
            case "--frame":
                let p = value().split(separator: ",").compactMap { Double($0) }
                guard p.count == 4 else { die("--frame x,y,w,h") }
                o.frame = CGRect(x: p[0], y: p[1], width: p[2], height: p[3])
            case "--fill": o.fill = true
            case "--out": o.out = value()
            case "--url": o.url = value()
            case "--keep": o.keep = true
            case "--label": o.label = value()
            case "--pause": o.pause = Double(value()) ?? 0.35
            default: die("unknown option \(k)")
            }
        }
        if o.label.isEmpty { o.label = "\(o.mode)-\(o.browser)-\(o.side)\(o.fill ? "-fill" : "")\(o.mode == "standin" ? "-\(o.cut)" : "")" }
        return o
    }
}

func die(_ s: String) -> Never {
    FileHandle.standardError.write((s + "\n").data(using: .utf8)!)
    exit(1)
}

func now() -> Double { CACurrentMediaTime() }

func ease(_ f: Double) -> Double {
    let x = min(max(f, 0), 1)
    return x < 0.5 ? 4 * x * x * x : 1 - pow(-2 * x + 2, 3) / 2
}

// MARK: - Window server and Accessibility

typealias GetWindow = @convention(c) (AXUIElement, UnsafeMutablePointer<CGWindowID>) -> AXError
let axGetWindow = unsafeBitCast(dlsym(dlopen(nil, RTLD_NOW), "_AXUIElementGetWindow"), to: GetWindow.self)

func shownBounds(_ wid: CGWindowID) -> CGRect? {
    guard let list = CGWindowListCopyWindowInfo([.optionIncludingWindow], wid) as? [[String: Any]],
          let d = list.first?[kCGWindowBounds as String] else { return nil }
    return CGRect(dictionaryRepresentation: d as! CFDictionary)
}

func same(_ a: CGRect?, _ b: CGRect?, _ tol: CGFloat = 0.6) -> Bool {
    guard let a, let b else { return false }
    return abs(a.minX - b.minX) <= tol && abs(a.minY - b.minY) <= tol && abs(a.width - b.width) <= tol && abs(a.height - b.height) <= tol
}

struct AXWin {
    let app: AXUIElement
    let win: AXUIElement
    let wid: CGWindowID

    static func front(of pid: pid_t, timeout: Double = 15) -> AXWin? {
        AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), 0.5)
        let app = AXUIElementCreateApplication(pid)
        let end = now() + timeout
        while now() < end {
            var v: CFTypeRef?
            if AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &v) == .success, let wins = v as? [AXUIElement] {
                for w in wins {
                    var sub: CFTypeRef?
                    AXUIElementCopyAttributeValue(w, kAXSubroleAttribute as CFString, &sub)
                    guard (sub as? String) == kAXStandardWindowSubrole as String else { continue }
                    var id: CGWindowID = 0
                    if axGetWindow(w, &id) == .success, id != 0 { return AXWin(app: app, win: w, wid: id) }
                }
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        return nil
    }

    func setPosition(_ p: CGPoint) {
        var p = p
        AXUIElementSetAttributeValue(win, kAXPositionAttribute as CFString, AXValueCreate(.cgPoint, &p)!)
    }

    func setSize(_ s: CGSize) {
        var s = s
        AXUIElementSetAttributeValue(win, kAXSizeAttribute as CFString, AXValueCreate(.cgSize, &s)!)
    }

    /// Main's per-frame order: narrowing on the left, position first; widening on the left, size first.
    func set(_ r: CGRect, from cur: CGRect) {
        let narrowing = r.width < cur.width - 0.5
        let moves = abs(r.minX - cur.minX) > 0.5 || abs(r.minY - cur.minY) > 0.5
        let sizes = abs(r.width - cur.width) > 0.5 || abs(r.height - cur.height) > 0.5
        if narrowing {
            if moves { setPosition(r.origin) }
            if sizes { setSize(r.size) }
        } else {
            if sizes { setSize(r.size) }
            if moves { setPosition(r.origin) }
        }
    }

    var enhancedUI: Bool? {
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, "AXEnhancedUserInterface" as CFString, &v) == .success else { return nil }
        return (v as? Bool)
    }

    func setEnhancedUI(_ on: Bool) {
        AXUIElementSetAttributeValue(app, "AXEnhancedUserInterface" as CFString, (on ? kCFBooleanTrue : kCFBooleanFalse) as CFTypeRef)
    }
}

/// Global top-left points to Cocoa's bottom-left.
func cocoa(_ r: CGRect) -> NSRect {
    let h = NSScreen.screens.first?.frame.height ?? 0
    return NSRect(x: r.minX, y: h - r.minY - r.height, width: r.width, height: r.height)
}

// MARK: - Display ticks

@MainActor final class Frames: NSObject {
    private var link: CADisplayLink!
    private var waiters: [CheckedContinuation<Double, Never>] = []
    private(set) var period = 1.0 / 60

    init(screen: NSScreen) {
        super.init()
        link = screen.displayLink(target: self, selector: #selector(tick(_:)))
        link.add(to: .main, forMode: .common)
    }

    @objc func tick(_ l: CADisplayLink) {
        let p = l.targetTimestamp - l.timestamp
        if p > 0.001 { period = p }
        let w = waiters
        waiters = []
        for c in w { c.resume(returning: l.timestamp) }
    }

    func next() async -> Double { await withCheckedContinuation { waiters.append($0) } }
}

// MARK: - DevTools protocol

@MainActor final class CDP {
    private let task: URLSessionWebSocketTask
    private var nextID = 1
    private var pending: [Int: CheckedContinuation<[String: Any], Never>] = [:]
    private var sentAt: [Int: Double] = [:]
    private(set) var acks: [Double] = []

    init(url: URL) {
        task = URLSession.shared.webSocketTask(with: url)
        task.maximumMessageSize = 64 << 20
        task.resume()
        receive()
    }

    private func receive() {
        task.receive { [weak self] r in
            if case .success(.string(let s)) = r, let d = s.data(using: .utf8),
               let obj = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] {
                Task { @MainActor in self?.handle(obj) }
            }
            if case .failure = r { return }
            Task { @MainActor in self?.receive() }
        }
    }

    private func handle(_ obj: [String: Any]) {
        guard let id = obj["id"] as? Int else { return }
        if let t = sentAt.removeValue(forKey: id) { acks.append((now() - t) * 1000) }
        pending.removeValue(forKey: id)?.resume(returning: obj)
    }

    private func send(_ method: String, _ params: [String: Any]) -> Int {
        let id = nextID
        nextID += 1
        let d = try! JSONSerialization.data(withJSONObject: ["id": id, "method": method, "params": params])
        sentAt[id] = now()
        task.send(.string(String(data: d, encoding: .utf8)!)) { _ in }
        return id
    }

    func call(_ method: String, _ params: [String: Any] = [:]) async -> [String: Any] {
        let id = send(method, params)
        return await withCheckedContinuation { pending[id] = $0 }
    }

    func fire(_ method: String, _ params: [String: Any]) { _ = send(method, params) }

    static func connect(port: Int, timeout: Double = 20) async -> CDP? {
        let end = now() + timeout
        let url = URL(string: "http://127.0.0.1:\(port)/json/version")!
        while now() < end {
            if let (d, _) = try? await URLSession.shared.data(from: url),
               let obj = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any],
               let ws = obj["webSocketDebuggerUrl"] as? String, let u = URL(string: ws) {
                return CDP(url: u)
            }
            try? await Task.sleep(nanoseconds: 250_000_000)
        }
        return nil
    }

    func setBounds(window: Int, _ r: CGRect) {
        fire("Browser.setWindowBounds", ["windowId": window, "bounds": ["left": Int(r.minX), "top": Int(r.minY), "width": Int(r.width), "height": Int(r.height)]])
    }
}

// MARK: - Our windows

@MainActor final class Panel {
    let window: NSPanel
    let fill = CALayer()
    let rect: CGRect
    let left: Bool

    init(rect: CGRect, left: Bool) {
        self.rect = rect
        self.left = left
        window = NSPanel(contentRect: cocoa(rect), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.level = .normal
        window.collectionBehavior = [.managed, .fullScreenNone, .ignoresCycle]
        let v = NSView(frame: NSRect(origin: .zero, size: rect.size))
        v.wantsLayer = true
        fill.backgroundColor = NSColor(calibratedRed: 0.30, green: 0.33, blue: 0.80, alpha: 1).cgColor
        fill.cornerRadius = 10
        v.layer?.addSublayer(fill)
        window.contentView = v
        reveal(to: left ? rect.minX : rect.maxX)
    }

    /// Shown from its outer edge up to `inner` (global x).
    func reveal(to inner: CGFloat) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if left {
            fill.frame = CGRect(x: 0, y: 0, width: max(0, min(rect.width, inner - rect.minX)), height: rect.height)
        } else {
            let w = max(0, min(rect.width, rect.maxX - inner))
            fill.frame = CGRect(x: rect.width - w, y: 0, width: w, height: rect.height)
        }
        CATransaction.commit()
    }

    func show(above wid: Int) {
        window.order(.above, relativeTo: wid)
    }

    func hide() { window.orderOut(nil) }
}

/// The stand-in: a picture of the wide browser, sliced to any width.
@MainActor final class Overlay {
    let window: NSWindow
    let rect: CGRect          // the wide (closed) frame, global
    let near = CALayer(), far = CALayer(), start = CALayer()
    let cut: String
    let nearIsLeft: Bool
    var image: CGImage?

    init(rect: CGRect, nearIsLeft: Bool, cut: String) {
        self.rect = rect
        self.nearIsLeft = nearIsLeft
        self.cut = cut
        window = NSWindow(contentRect: cocoa(rect), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        window.ignoresMouseEvents = true
        window.level = .normal
        window.isReleasedWhenClosed = false
        window.collectionBehavior = [.managed, .fullScreenNone, .ignoresCycle]
        let v = NSView(frame: NSRect(origin: .zero, size: rect.size))
        v.wantsLayer = true
        v.layer?.masksToBounds = true
        for l in [near, far, start] {
            l.contentsGravity = .resize
            l.contentsScale = NSScreen.main?.backingScaleFactor ?? 2
            v.layer?.addSublayer(l)
        }
        window.contentView = v
    }

    /// The slices for the browser shown from local x `l` to `r`: (source, destination) in points.
    static func slices(cut: String, nearIsLeft: Bool, l: CGFloat, r: CGFloat, w: CGFloat) -> [(src: ClosedRange<CGFloat>, dst: ClosedRange<CGFloat>)] {
        let vis = max(0, r - l)
        switch cut {
        case "translate":
            return nearIsLeft ? [(0...vis, l...r)] : [((w - vis)...w, l...r)]
        case "crop":
            return [(l...r, l...r)]
        default: // middle: the picture's two halves pinned to its two edges, its middle cut
            let h = (vis / 2).rounded(.down)
            return [(0...h, l...(l + h)), ((w - (vis - h))...w, (l + h)...r)]
        }
    }

    func layout(l: CGFloat, r: CGFloat) {
        let w = rect.width, h = rect.height
        let s = Overlay.slices(cut: cut, nearIsLeft: nearIsLeft, l: l, r: r, w: w)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (i, layer) in [near, far].enumerated() {
            guard i < s.count else { layer.isHidden = true; continue }
            layer.isHidden = false
            let (src, dst) = s[i]
            layer.contentsRect = CGRect(x: src.lowerBound / w, y: 0, width: (src.upperBound - src.lowerBound) / w, height: 1)
            layer.frame = CGRect(x: dst.lowerBound, y: 0, width: dst.upperBound - dst.lowerBound, height: h)
        }
        CATransaction.commit()
    }

    func setImage(_ img: CGImage) {
        image = img
        near.contents = img
        far.contents = img
    }

    /// A picture of the narrow browser at local x `x`, faded with `opacity`.
    func setStart(_ img: CGImage?, x: CGFloat, width: CGFloat, opacity: Float) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        start.contents = img
        start.isHidden = img == nil
        start.contentsRect = CGRect(x: 0, y: 0, width: 1, height: 1)
        start.frame = CGRect(x: x, y: 0, width: width, height: rect.height)
        start.opacity = opacity
        CATransaction.commit()
    }

    func setAlpha(_ a: CGFloat) { window.alphaValue = a }

    /// What the overlay draws from local x `l` to `r`, as one picture of that width.
    func compose(l: CGFloat, r: CGFloat) -> CGImage? {
        guard let img = image else { return nil }
        let scale = CGFloat(img.width) / rect.width
        let pw = Int(((r - l) * scale).rounded()), ph = img.height
        guard pw > 0, let ctx = CGContext(data: nil, width: pw, height: ph, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        for (src, dst) in Overlay.slices(cut: cut, nearIsLeft: nearIsLeft, l: l, r: r, w: rect.width) {
            let sr = CGRect(x: src.lowerBound * scale, y: 0, width: (src.upperBound - src.lowerBound) * scale, height: CGFloat(ph)).integral
            guard let part = img.cropping(to: sr) else { continue }
            ctx.draw(part, in: CGRect(x: (dst.lowerBound - l) * scale, y: 0, width: sr.width, height: CGFloat(ph)))
        }
        return ctx.makeImage()
    }
}

// MARK: - Pictures

@MainActor final class Capturer {
    var window: SCWindow?

    func lookup(_ wid: CGWindowID) async -> Double {
        let t = now()
        let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        window = content?.windows.first { $0.windowID == wid }
        return (now() - t) * 1000
    }

    func capture() async -> CGImage? {
        guard let window else { return nil }
        let filter = SCContentFilter(desktopIndependentWindow: window)
        let cfg = SCStreamConfiguration()
        let scale = CGFloat(filter.pointPixelScale)
        // The SCWindow is looked up once, so its frame is the size at lookup time; a window
        // resized since then would come back on that old canvas. Size the picture to the
        // window as it is now.
        let size = currentSize(window.windowID) ?? filter.contentRect.size
        cfg.sourceRect = CGRect(origin: .zero, size: size)
        cfg.width = Int(size.width * scale)
        cfg.height = Int(size.height * scale)
        cfg.showsCursor = false
        cfg.ignoreShadowsSingleWindow = true
        cfg.captureResolution = .best
        return try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: cfg)
    }
}

func currentSize(_ wid: CGWindowID) -> CGSize? {
    guard let info = (CGWindowListCopyWindowInfo([.optionIncludingWindow], wid) as? [[String: Any]])?.first,
          let b = info[kCGWindowBounds as String] as? [String: CGFloat],
          let w = b["Width"], let h = b["Height"] else { return nil }
    return CGSize(width: w, height: h)
}

func pixels(_ img: CGImage, width: Int) -> (buf: [UInt8], w: Int, h: Int) {
    let h = max(1, Int(Double(img.height) * Double(width) / Double(img.width)))
    var buf = [UInt8](repeating: 0, count: width * h * 4)
    buf.withUnsafeMutableBytes { p in
        let ctx = CGContext(data: p.baseAddress, width: width, height: h, bitsPerComponent: 8, bytesPerRow: width * 4,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.interpolationQuality = .medium
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: width, height: h))
    }
    return (buf, width, h)
}

/// Mean difference (0-1) and the share of pixels that visibly differ.
func difference(_ a: CGImage, _ b: CGImage) -> (mean: Double, changed: Double) {
    let pa = pixels(a, width: 320), pb = pixels(b, width: 320)
    let n = min(pa.buf.count, pb.buf.count) / 4
    var sum = 0, changed = 0
    for i in 0..<n {
        var m = 0
        for c in 0..<3 {
            let d = abs(Int(pa.buf[i * 4 + c]) - Int(pb.buf[i * 4 + c]))
            sum += d
            m = max(m, d)
        }
        if m > 40 { changed += 1 }
    }
    return (Double(sum) / Double(max(1, n * 3)) / 255, Double(changed) / Double(max(1, n)))
}

/// Nearly one color: a browser that hasn't painted.
func blank(_ a: CGImage) -> Bool {
    let p = pixels(a, width: 96)
    var counts: [UInt32: Int] = [:]
    let n = p.buf.count / 4
    for i in 0..<n {
        let k = UInt32(p.buf[i * 4] >> 4) << 8 | UInt32(p.buf[i * 4 + 1] >> 4) << 4 | UInt32(p.buf[i * 4 + 2] >> 4)
        counts[k, default: 0] += 1
    }
    return Double(counts.values.max() ?? 0) / Double(max(1, n)) > 0.97
}

func savePNG(_ img: CGImage?, _ path: String) {
    guard let img else { return }
    let rep = NSBitmapImageRep(cgImage: img)
    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
}

// MARK: - Results

struct Motion: Codable {
    var mode = "", browser = "", side = "", dir = "", cut = ""
    var run = 0
    var startDelayMs = 0.0      // press to the first frame that moves on screen
    var totalMs = 0.0           // press to the end state on screen
    var edgeLagMaxPt = 0.0      // the browser's near edge behind the slide's curve (glide, cdp)
    var edgeLagP95Pt = 0.0
    var stalls = 0              // ticks the curve moved but the browser's edge did not
    var backsteps = 0           // ticks the edge moved against the motion
    var farEdgeMaxPt = 0.0      // the far edge away from where it stays
    var missedTicks = 0         // our own display ticks missed during the motion
    var landedAsAsked = false
    var lookupMs: Double?       // standin: finding the window for capture
    var captureMs: Double?      // standin: the picture
    var landMs: Double?         // standin: the one resize on screen
    var repaintMs: Double?      // standin: the browser repainted at its new size
    var popMean: Double?        // standin: picture vs real browser at the swap
    var popChanged: Double?
    var blankAfter: Bool?
    var ackMs: Double?          // cdp: median reply time
}

func percentile(_ xs: [Double], _ p: Double) -> Double {
    guard !xs.isEmpty else { return 0 }
    let s = xs.sorted()
    return s[min(s.count - 1, Int(Double(s.count - 1) * p))]
}

// MARK: - The lab

@MainActor final class Lab {
    let o: Options
    var frames: Frames!
    var ax: AXWin!
    var cdp: CDP?
    var cdpWindow = 0
    var launched: Process?
    var profile: String?
    var original: CGRect?
    var flagWas: Bool?
    var closed = CGRect.zero, open = CGRect.zero, panelRect = CGRect.zero
    var left: Bool { o.side == "left" }
    var csv = "label,run,dir,t_ms,ideal,near,far,width,tick_gap_ms\n"
    var results: [Motion] = []
    var capturer = Capturer()

    init(_ o: Options) { self.o = o }

    func run() async {
        try? FileManager.default.createDirectory(atPath: o.out, withIntermediateDirectories: true)
        guard AXIsProcessTrusted() else { die("Allow the app this runs from under Privacy & Security > Accessibility.") }
        if o.mode == "standin", !CGPreflightScreenCaptureAccess() {
            die("standin needs Screen Recording for the app this runs from (Privacy & Security > Screen Recording).")
        }
        guard let screen = NSScreen.main else { die("no screen") }
        frames = Frames(screen: screen)
        if o.fill {
            let h = NSScreen.screens[0].frame.height
            let v = screen.visibleFrame
            closed = CGRect(x: v.minX, y: h - v.maxY, width: v.width, height: v.height)
        } else {
            closed = o.frame
        }
        open = left ? CGRect(x: closed.minX + o.width, y: closed.minY, width: closed.width - o.width, height: closed.height)
                    : CGRect(x: closed.minX, y: closed.minY, width: closed.width - o.width, height: closed.height)
        panelRect = left ? CGRect(x: closed.minX, y: closed.minY, width: o.width, height: closed.height)
                         : CGRect(x: closed.maxX - o.width, y: closed.minY, width: o.width, height: closed.height)

        let pid = await startBrowser()
        guard let w = AXWin.front(of: pid) else { cleanup(); die("no standard window for pid \(pid)") }
        ax = w
        original = shownBounds(w.wid)
        flagWas = w.enhancedUI
        if flagWas == true { w.setEnhancedUI(false) }
        print("window \(w.wid) of pid \(pid) at \(original.map { "\($0)" } ?? "?"), AXEnhancedUserInterface was \(flagWas.map { "\($0)" } ?? "unset")")
        if o.mode == "cdp" { await findCDPWindow() }
        if o.mode == "standin" {
            let ms = await capturer.lookup(w.wid)
            print(String(format: "capture lookup %.0f ms (once, before the first press)", ms))
        }

        await place(closed)
        try? await Task.sleep(nanoseconds: 1_500_000_000) // the page settles at this size

        for i in 1...o.runs {
            for show in [true, false] {
                var m = o.mode == "standin" ? await standin(show: show, run: i) : await glide(show: show, run: i)
                m.mode = o.mode; m.browser = o.browser; m.side = o.side; m.dir = show ? "show" : "hide"; m.run = i
                m.cut = o.mode == "standin" ? o.cut : ""
                results.append(m)
                print(line(m))
                try? await Task.sleep(nanoseconds: UInt64(o.pause * 1e9))
            }
        }
        write()
        summary()
        cleanup()
    }

    // MARK: browser

    func startBrowser() async -> pid_t {
        if o.browser == "pid" {
            guard o.pid > 0 else { die("--pid N") }
            if o.mode == "cdp" { die("cdp needs a browser this lab launches (--browser chrome|brave|dia)") }
            return o.pid
        }
        let apps = ["chrome": "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome",
                    "brave": "/Applications/Brave Browser.app/Contents/MacOS/Brave Browser",
                    "dia": "/Applications/Dia.app/Contents/MacOS/Dia"]
        guard let path = apps[o.browser], FileManager.default.isExecutableFile(atPath: path) else { die("no \(o.browser) at the usual path") }
        let dir = NSTemporaryDirectory() + "motion-lab-\(o.browser)-\(getpid())"
        profile = dir
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        let f = closed
        p.arguments = ["--user-data-dir=\(dir)", "--remote-debugging-port=\(o.port)", "--no-first-run", "--no-default-browser-check",
                       "--disable-features=Translate", "--window-position=\(Int(f.minX)),\(Int(f.minY))",
                       "--window-size=\(Int(f.width)),\(Int(f.height))", "--new-window", o.url]
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { die("couldn't start \(path): \(error)") }
        launched = p
        print("started a throwaway \(o.browser) (pid \(p.processIdentifier), profile \(dir))")
        if let c = await CDP.connect(port: o.port) {
            cdp = c
        } else if o.mode == "cdp" {
            cleanup()
            die("\(o.browser) didn't open its DevTools port")
        }
        return p.processIdentifier
    }

    func findCDPWindow() async {
        guard let cdp else { return }
        let targets = await cdp.call("Target.getTargets")
        let infos = ((targets["result"] as? [String: Any])?["targetInfos"] as? [[String: Any]]) ?? []
        guard let page = infos.first(where: { $0["type"] as? String == "page" })?["targetId"] as? String else { cleanup(); die("no page target") }
        let r = await cdp.call("Browser.getWindowForTarget", ["targetId": page])
        guard let id = (r["result"] as? [String: Any])?["windowId"] as? Int else { cleanup(); die("no window for the page: \(r)") }
        cdpWindow = id
    }

    func send(_ r: CGRect) {
        if o.mode == "cdp" {
            cdp?.setBounds(window: cdpWindow, r)
        } else {
            ax.set(r, from: shownBounds(ax.wid) ?? r)
        }
    }

    /// Puts the browser at `r` and waits until it is there.
    func place(_ r: CGRect) async {
        for _ in 0..<3 {
            send(r)
            let end = now() + 1.5
            while now() < end {
                _ = await frames.next()
                if same(shownBounds(ax.wid), r) { return }
            }
        }
        print("warning: the browser didn't take \(r), it is at \(shownBounds(ax.wid).map { "\($0)" } ?? "?")")
    }

    func cleanup() {
        if let original, o.browser == "pid", let ax { ax.set(original, from: shownBounds(ax.wid) ?? original) }
        if let flagWas, flagWas, let ax { ax.setEnhancedUI(true) }
        if let p = launched, !o.keep, p.isRunning {
            p.terminate() // only the throwaway instance this lab started
            p.waitUntilExit()
        }
        if let profile, !o.keep { try? FileManager.default.removeItem(atPath: profile) }
    }

    // MARK: geometry

    /// The browser's frame and its near edge at shown fraction q.
    func frameAt(_ q: Double) -> CGRect {
        let d = (o.width * CGFloat(q)).rounded()
        return left ? CGRect(x: closed.minX + d, y: closed.minY, width: closed.width - d, height: closed.height)
                    : CGRect(x: closed.minX, y: closed.minY, width: closed.width - d, height: closed.height)
    }

    func idealEdge(_ q: Double) -> CGFloat {
        left ? closed.minX + o.width * CGFloat(q) : closed.maxX - o.width * CGFloat(q)
    }

    func nearEdge(_ r: CGRect) -> CGFloat { left ? r.minX : r.maxX }
    func farEdge(_ r: CGRect) -> CGFloat { left ? r.maxX : r.minX }

    func record(_ run: Int, _ dir: String, _ t0: Double, _ ideal: CGFloat, _ real: CGRect?, _ gap: Double) {
        let r = real ?? .zero
        csv += String(format: "%@,%d,%@,%.1f,%.1f,%.1f,%.1f,%.1f,%.1f\n", o.label, run, dir, (now() - t0) * 1000, ideal, nearEdge(r), farEdge(r), r.width, gap * 1000)
    }

    // MARK: glide and cdp

    func glide(show: Bool, run: Int) async -> Motion {
        var m = Motion()
        let from = show ? closed : open, to = show ? open : closed
        await place(from)
        let panel = Panel(rect: panelRect, left: left)
        panel.reveal(to: nearEdge(from))
        panel.show(above: Int(ax.wid))
        _ = await frames.next()
        _ = await frames.next()
        let ackStart = cdp?.acks.count ?? 0

        let press = now()
        let far0 = farEdge(from), near0 = nearEdge(from)
        var asked: CGRect? = nil, sentAt = 0.0
        var lags: [Double] = []
        var lastIdeal = idealEdge(show ? 0 : 1), lastNear = near0
        var lastTick: Double?
        var firstMove: Double?
        let sign: CGFloat = (show == left) ? 1 : -1 // the near edge's direction
        // The first frame goes with the press, as main's does.
        let f0 = frameAt(show ? ease(0.0001) : 1 - ease(0.0001))
        if !same(f0, from) { send(f0); asked = f0; sentAt = press }
        while true {
            let tick = await frames.next()
            if let lt = lastTick, tick - lt > frames.period * 1.5 { m.missedTicks += Int(((tick - lt) / frames.period).rounded()) - 1 }
            let gap = lastTick.map { tick - $0 } ?? 0
            lastTick = tick
            let t = now()
            let f = min((t - press) / o.duration, 1)
            let q = show ? ease(f) : 1 - ease(f)
            let ideal = idealEdge(q)
            let real = shownBounds(ax.wid)
            let near = real.map(nearEdge) ?? lastNear
            if firstMove == nil, abs(near - near0) >= 1 { firstMove = t }
            if f < 1 {
                lags.append(Double(abs(ideal - near)))
                if abs(ideal - lastIdeal) > 1, abs(near - lastNear) < 0.5 { m.stalls += 1 }
                if (near - lastNear) * sign < -0.5 { m.backsteps += 1 }
            }
            if let real { m.farEdgeMaxPt = max(m.farEdgeMaxPt, Double(abs(farEdge(real) - far0))) }
            // The sidebar never runs ahead of the browser's real edge (main's seam).
            panel.reveal(to: near)
            let target = frameAt(q)
            if !same(target, asked), same(real, asked) || t - sentAt > 0.05 || asked == nil {
                send(target)
                asked = target
                sentAt = t
            }
            record(run, show ? "show" : "hide", press, ideal, real, gap)
            lastIdeal = ideal
            lastNear = near
            if f >= 1, same(real, to) { break }
            if t - press > o.duration + 1.5 { break }
        }
        m.totalMs = (now() - press) * 1000
        m.startDelayMs = ((firstMove ?? now()) - press) * 1000
        m.edgeLagMaxPt = lags.max() ?? 0
        m.edgeLagP95Pt = percentile(lags, 0.95)
        m.landedAsAsked = same(shownBounds(ax.wid), to)
        if let c = cdp, o.mode == "cdp" { m.ackMs = percentile(Array(c.acks[ackStart...]), 0.5) }
        panel.hide()
        return m
    }

    // MARK: standin

    func standin(show: Bool, run: Int) async -> Motion {
        var m = Motion()
        let from = show ? closed : open, to = show ? open : closed
        await place(from)
        let panel = Panel(rect: panelRect, left: left)
        let overlay = Overlay(rect: closed, nearIsLeft: left, cut: o.cut)
        panel.reveal(to: nearEdge(from))
        panel.show(above: Int(ax.wid))
        _ = await frames.next()
        _ = await frames.next()
        // The browser's local x range within the wide frame at shown fraction q.
        func range(_ q: Double) -> (CGFloat, CGFloat) {
            left ? (idealEdge(q) - closed.minX, closed.width) : (0, idealEdge(q) - closed.minX)
        }
        let dir = show ? "show" : "hide"

        let press = now()
        // 1. The picture of the browser as it is.
        let c0 = now()
        let before = await capturer.capture()
        m.captureMs = (now() - c0) * 1000
        guard let before else { print("capture failed"); panel.hide(); return m }
        if run == 1 { savePNG(before, "\(o.out)/\(o.label)-\(dir)-before.png") }

        // 2. The stand-in over the browser, the sidebar over both.
        if show {
            overlay.setImage(before)
            let (l, r) = range(0)
            overlay.layout(l: l, r: r)
        } else {
            overlay.layout(l: 0, r: 0)
            overlay.setStart(before, x: open.minX - closed.minX, width: open.width, opacity: 1)
        }
        overlay.window.order(.above, relativeTo: Int(ax.wid))
        panel.window.order(.above, relativeTo: overlay.window.windowNumber)

        // 3. The one real resize, underneath.
        let resizeAt = now()
        send(to)
        var landed: Double?
        func checkLanded() {
            if landed == nil, same(shownBounds(ax.wid), to) { landed = now() }
        }

        // A hide needs the wide picture before it can move: wait for the resize and the repaint.
        if !show {
            while landed == nil, now() - resizeAt < 1.5 {
                _ = await frames.next()
                checkLanded()
            }
            guard let landedAt = landed else { print("hide: the browser didn't widen"); overlay.window.orderOut(nil); panel.hide(); return m }
            let (img, settledAt) = await settledCapture()
            m.repaintMs = ((settledAt ?? now()) - landedAt) * 1000
            guard let img else { overlay.window.orderOut(nil); panel.hide(); return m }
            if run == 1 { savePNG(img, "\(o.out)/\(o.label)-hide-wide.png") }
            overlay.setImage(img)
            let (l, r) = range(1)
            overlay.layout(l: l, r: r)
        }

        // 4. The slide, every tick drawn by us.
        let animStart = now()
        var firstFrame: Double?
        var lastTick: Double?
        while true {
            let tick = await frames.next()
            if let lt = lastTick, tick - lt > frames.period * 1.5 { m.missedTicks += Int(((tick - lt) / frames.period).rounded()) - 1 }
            let gap = lastTick.map { tick - $0 } ?? 0
            lastTick = tick
            let t = now()
            let f = min((t - animStart) / o.duration, 1)
            let q = show ? ease(f) : 1 - ease(f)
            let (l, r) = range(q)
            overlay.layout(l: l, r: r)
            panel.reveal(to: idealEdge(q))
            if !show {
                let a = Float(max(0, 1 - (t - animStart) * 1000 / o.fadeMs))
                overlay.setStart(a > 0 ? before : nil, x: open.minX - closed.minX, width: open.width, opacity: a)
            }
            if firstFrame == nil { firstFrame = t }
            checkLanded()
            record(run, dir, press, idealEdge(q), shownBounds(ax.wid), gap)
            if f >= 1 { break }
        }
        m.startDelayMs = ((firstFrame ?? now()) - press) * 1000

        // 5. The swap: once the browser is there and painted, the picture fades away.
        while landed == nil, now() - resizeAt < 1.5 {
            _ = await frames.next()
            checkLanded()
        }
        if let landed { m.landMs = (landed - resizeAt) * 1000 }
        let (l, r) = range(show ? 1 : 0)
        let shown = overlay.compose(l: l, r: r)
        if show {
            let (after, settledAt) = await settledCapture()
            if let landed, m.repaintMs == nil { m.repaintMs = max(0, ((settledAt ?? now()) - landed) * 1000) }
            if let after, let shown {
                let d = difference(shown, after)
                m.popMean = d.mean; m.popChanged = d.changed; m.blankAfter = blank(after)
                if run == 1 { savePNG(shown, "\(o.out)/\(o.label)-show-standin-end.png"); savePNG(after, "\(o.out)/\(o.label)-show-real-end.png") }
            }
        } else if let shown, let after = await capturer.capture() {
            let d = difference(shown, after)
            m.popMean = d.mean; m.popChanged = d.changed; m.blankAfter = blank(after)
        }
        let fadeStart = now()
        while true {
            _ = await frames.next()
            let a = 1 - (now() - fadeStart) * 1000 / o.fadeMs
            if a <= 0 { break }
            overlay.setAlpha(CGFloat(a))
        }
        overlay.window.orderOut(nil)
        overlay.window.close()
        panel.hide()
        m.totalMs = (now() - press) * 1000
        m.landedAsAsked = same(shownBounds(ax.wid), to)
        return m
    }

    /// Pictures of the browser until two in a row match (it has repainted): the last, and when it was taken.
    func settledCapture(limit: Double = 0.6) async -> (CGImage?, Double?) {
        let end = now() + limit
        var last = await capturer.capture()
        while now() < end {
            guard let a = last else { last = await capturer.capture(); continue }
            let b = await capturer.capture()
            guard let b else { continue }
            if b.width == a.width, difference(a, b).changed < 0.002, !blank(b) { return (b, now()) }
            last = b
        }
        return (last, nil)
    }

    // MARK: output

    func line(_ m: Motion) -> String {
        var s = String(format: "%@ %@ #%d: start %.0f ms, total %.0f ms, missed ticks %d", o.label, m.dir, m.run, m.startDelayMs, m.totalMs, m.missedTicks)
        if o.mode != "standin" {
            s += String(format: ", edge lag max %.0f p95 %.0f pt, stalls %d, backsteps %d, far edge %.0f pt", m.edgeLagMaxPt, m.edgeLagP95Pt, m.stalls, m.backsteps, m.farEdgeMaxPt)
            if let a = m.ackMs { s += String(format: ", cdp ack %.1f ms", a) }
        } else {
            s += String(format: ", capture %.0f ms, land %.0f ms, repaint %.0f ms, pop %.1f%% px (mean %.3f)%@",
                        m.captureMs ?? -1, m.landMs ?? -1, m.repaintMs ?? -1, (m.popChanged ?? 0) * 100, m.popMean ?? 0, m.blankAfter == true ? ", BLANK after" : "")
        }
        return s + (m.landedAsAsked ? "" : ", NOT where asked")
    }

    func write() {
        try? csv.write(toFile: "\(o.out)/\(o.label).csv", atomically: true, encoding: .utf8)
        let enc = JSONEncoder()
        let lines = results.compactMap { try? enc.encode($0) }.compactMap { String(data: $0, encoding: .utf8) }
        try? (lines.joined(separator: "\n") + "\n").write(toFile: "\(o.out)/\(o.label).json", atomically: true, encoding: .utf8)
    }

    func summary() {
        print("\nsummary \(o.label) (\(o.runs) runs; median / worst)")
        for dir in ["show", "hide"] {
            let r = results.filter { $0.dir == dir }
            func mw(_ k: (Motion) -> Double) -> String { String(format: "%.0f/%.0f", percentile(r.map(k), 0.5), r.map(k).max() ?? 0) }
            var s = "  \(dir): start ms \(mw { $0.startDelayMs }), total ms \(mw { $0.totalMs }), missed ticks \(mw { Double($0.missedTicks) })"
            if o.mode == "standin" {
                s += ", capture ms \(mw { $0.captureMs ?? 0 }), repaint ms \(mw { $0.repaintMs ?? 0 })"
                s += String(format: ", pop px %% %.1f/%.1f, blank %d", percentile(r.map { ($0.popChanged ?? 0) * 100 }, 0.5), r.map { ($0.popChanged ?? 0) * 100 }.max() ?? 0, r.filter { $0.blankAfter == true }.count)
            } else {
                s += ", edge lag max pt \(mw { $0.edgeLagMaxPt }), stalls \(mw { Double($0.stalls) }), backsteps \(mw { Double($0.backsteps) }), far edge pt \(mw { $0.farEdgeMaxPt })"
            }
            s += ", not as asked \(r.filter { !$0.landedAsAsked }.count)"
            print(s)
        }
        print("files: \(o.out)/\(o.label).csv, .json")
    }
}

let options = Options.parse()
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let lab = MainActor.assumeIsolated { Lab(options) }
Task { @MainActor in
    await lab.run()
    exit(0)
}
signal(SIGINT) { _ in exit(130) }
app.run()
