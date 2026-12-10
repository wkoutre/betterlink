import AppKit
import BetterlinkCore
import Foundation
import QuartzCore
import TabSyncCore
import notify

/// Diagnostics, on only with BETTERLINK_TRACE=1 (as DragTrace): a frame by
/// frame record of each sidebar show and hide, taken at every refresh of the
/// panel's display (a display link, not the slide's own ticker), so what the
/// panel and the browser did is seen at the rate the screen shows it.
/// `scripts/motion-report.py` reads it. Four CSV files in betterlink's
/// settings folder, under `motion/`:
///
/// - `slides.csv`: one row per slide: its side, direction, frames, variant.
/// - `frames.csv`: one row per display refresh: the slide's progress at the
///   refresh's target time, the panel's revealed edge, the browser's edges as
///   the window server has them.
/// - `ticks.csv`: one row per slide tick: when it began and ended, and the
///   time spent in Accessibility calls.
/// - `sends.csv`: one row per call sent to the browser: which, its frame's
///   seam edge, when it went and returned.
@MainActor
enum MotionTrace {
    static var enabled: Bool { DragTrace.enabled }

    /// The run's label, read from `motion/label` at each slide (the runner
    /// writes it), so slides of different configurations stay apart.
    static func label() -> String {
        let url = folder.appendingPathComponent("label")
        return (try? String(contentsOf: url, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    static let folder: URL = {
        let f = SettingsFolder.resolve().directory.appendingPathComponent("motion")
        try? FileManager.default.createDirectory(at: f, withIntermediateDirectories: true)
        return f
    }()

    private static let queue = DispatchQueue(label: "betterlink.motiontrace")
    static var nextSlide = 0

    static func append(_ name: String, header: String, rows: [String]) {
        guard !rows.isEmpty else { return }
        let url = folder.appendingPathComponent(name)
        queue.async {
            let fm = FileManager.default
            var text = rows.joined(separator: "\n") + "\n"
            if !fm.fileExists(atPath: url.path) { text = header + "\n" + text }
            if let h = try? FileHandle(forWritingTo: url) { h.seekToEndOfFile(); h.write(Data(text.utf8)); try? h.close() }
            else { try? Data(text.utf8).write(to: url) }
        }
    }

    /// The trace's way in for a runner: `notifyutil -s io.betterlink.trace.toggle <window number>`
    /// then `notifyutil -p io.betterlink.trace.toggle` shows or hides that
    /// window's sidebar, as the shortcut does with it in front.
    private static var token: Int32 = 0
    static func listen(_ toggle: @escaping @MainActor (CGWindowID) -> Void) {
        guard enabled, token == 0 else { return }
        notify_register_dispatch("io.betterlink.trace.toggle", &token, .main) { t in
            var state: UInt64 = 0
            notify_get_state(t, &state)
            MainActor.assumeIsolated { toggle(CGWindowID(truncatingIfNeeded: state)) }
        }
    }
}

/// The prototypes measured against today's motion (BETTERLINK_MOTION, a
/// comma separated list; unset: today's). Not for shipping as they are.
enum MotionVariant {
    private static let set: Set<String> = Set((ProcessInfo.processInfo.environment["BETTERLINK_MOTION"] ?? "")
        .split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).lowercased() })
    /// The slide ticks on the panel's display link, its progress taken at the refresh's target time.
    static let displayLink = set.contains("b1")
    /// The browser's calls go out on a queue of their own: the main thread never waits for the browser.
    static let offMain = set.contains("b2")
    /// The panel follows the curve alone, never the browser's edge. Only to measure.
    static let pureCurve = set.contains("b3")
    /// How far ahead of the refresh the browser's frames are aimed, seconds (BETTERLINK_MOTION_LEAD_MS).
    static let lead = (Double(ProcessInfo.processInfo.environment["BETTERLINK_MOTION_LEAD_MS"] ?? "") ?? 0) / 1000
    static var name: String {
        let s = set.filter { !$0.isEmpty }.sorted().joined(separator: "+")
        let base = s.isEmpty ? "base" : s
        return lead > 0 ? base + String(format: "+lead%.0f", lead * 1000) : base
    }
}

/// One slide's record (`MotionTrace`), from its start until a few refreshes
/// after it ends, so the browser's last moves are in it.
@MainActor
final class MotionRecorder: NSObject {
    struct Sample {
        var progressTarget: Double, progressNow: Double, inner: CGFloat, reveal: CGFloat?
        var sliding: Bool
    }

    /// Unique across launches: the app's pid and the slide's number.
    let id: String
    private let sample: (Double) -> Sample?
    private let browser: () -> CGRect?
    private let side: SidebarSide
    private var link: CADisplayLink?
    private var after = 0
    private var frames: [String] = []
    private var ticks: [String] = []
    private var sends: [String] = []
    private let meta: String
    private var tickStart = 0.0, tickAX = 0.0, tickCalls = 0
    private var lastSample: Sample?

    static let framesHeader = "slide,t,ts,target,p_target,p_now,inner,reveal,b_min,b_max,sliding,sample_ms"
    static let ticksHeader = "slide,start,end,ax_ms,ax_calls,source"
    static let sendsHeader = "slide,call,edge,width,sent,back"
    static let slidesHeader = "slide,label,variant,dir,side,outer,width,hidden_min,hidden_max,shown_min,shown_max,started,ends,fps,screen_w,macos"

    init(window: NSWindow, dir: String, side: SidebarSide, outer: CGFloat, width: CGFloat, hidden: CGRect, shown: CGRect,
         started: Double, ends: Double, sample: @escaping (Double) -> Sample?, browser: @escaping () -> CGRect?) {
        MotionTrace.nextSlide += 1
        id = "\(ProcessInfo.processInfo.processIdentifier)-\(MotionTrace.nextSlide)"
        self.sample = sample
        self.browser = browser
        self.side = side
        let screen = window.screen ?? NSScreen.main
        let v = ProcessInfo.processInfo.operatingSystemVersion
        meta = [id, MotionTrace.label(), MotionVariant.name, dir, side == .left ? "left" : "right",
                f(outer), f(width), f(hidden.minX), f(hidden.maxX), f(shown.minX), f(shown.maxX),
                f(started), f(ends), String(screen?.maximumFramesPerSecond ?? 0), f(screen?.frame.width ?? 0),
                "\(v.majorVersion).\(v.minorVersion).\(v.patchVersion)"].joined(separator: ",")
        super.init()
        let l = window.displayLink(target: self, selector: #selector(refresh(_:)))
        l.add(to: .main, forMode: .common)
        link = l
    }

    @objc private func refresh(_ l: CADisplayLink) {
        let t0 = CACurrentMediaTime()
        let s = sample(l.targetTimestamp) ?? lastSample.map { var x = $0; x.sliding = false; return x }
        if let s { lastSample = s }
        let b = browser()
        let ms = (CACurrentMediaTime() - t0) * 1000
        frames.append([id, f(t0), f(l.timestamp), f(l.targetTimestamp), f(s?.progressTarget ?? -1), f(s?.progressNow ?? -1),
                       f(s?.inner ?? 0), s?.reveal.map(f) ?? "", f(b?.minX ?? 0), f(b?.maxX ?? 0),
                       s?.sliding == true ? "1" : "0", String(format: "%.3f", ms)].joined(separator: ","))
        if s?.sliding != true {
            after += 1
            // About 150 ms at 120 Hz: the browser's last frames.
            if after >= 18 { finish() }
        }
    }

    func tickBegan(source: String) { tickStart = CACurrentMediaTime(); tickAX = 0; tickCalls = 0; tickSource = source }
    private var tickSource = "timer"
    func tickEnded() {
        ticks.append([id, f(tickStart), f(CACurrentMediaTime()), String(format: "%.3f", tickAX * 1000), String(tickCalls), tickSource]
            .joined(separator: ","))
    }

    /// A call to the browser, `sent` to `back`.
    func call(_ c: WindowSteps.Call, sent: Double, back: Double) {
        tickAX += back - sent
        tickCalls += 1
        let (name, r): (String, CGRect) = switch c { case .size(let r): ("size", r); case .position(let r): ("position", r) }
        let edge = side == .left ? r.minX : r.maxX
        sends.append([id, name, f(edge), f(r.width), f(sent), f(back)].joined(separator: ","))
    }

    /// A read of the browser's size after a call, `sent` to `back`.
    func read(sent: Double, back: Double) {
        tickAX += back - sent
        tickCalls += 1
        sends.append([id, "read", "", "", f(sent), f(back)].joined(separator: ","))
    }

    private(set) var finished = false
    func finish() {
        guard !finished else { return }
        finished = true
        link?.invalidate()
        link = nil
        MotionTrace.append("slides.csv", header: Self.slidesHeader, rows: [meta])
        MotionTrace.append("frames.csv", header: Self.framesHeader, rows: frames)
        MotionTrace.append("ticks.csv", header: Self.ticksHeader, rows: ticks)
        MotionTrace.append("sends.csv", header: Self.sendsHeader, rows: sends)
    }
}

private func f(_ x: Double) -> String { String(format: "%.6f", x) }
private func f(_ x: CGFloat) -> String { String(format: "%.2f", Double(x)) }
