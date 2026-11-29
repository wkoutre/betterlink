// Measures what macOS's .sidebar material (behind-window, active) draws over
// a pure white and a pure black window, in the dark and the light appearance.
// Run: swift scripts/measure-sidebar-material.swift (screencapture needs Screen Recording).
// SidebarPalette.Backdrop.material holds what it printed.
import AppKit

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let screen = NSScreen.main!
let f = screen.frame
let side: CGFloat = 520
func window(_ rect: NSRect, level: NSWindow.Level) -> NSWindow {
    let w = NSWindow(contentRect: rect, styleMask: [.borderless], backing: .buffered, defer: false)
    w.level = level; w.isOpaque = false; w.backgroundColor = .clear; w.hasShadow = false
    return w
}
let origin = NSPoint(x: f.midX - side, y: f.midY - side / 2)
var keep: [NSWindow] = []
for (i, color) in [NSColor.white, NSColor.black].enumerated() {
    let w = window(NSRect(x: origin.x + CGFloat(i) * side, y: origin.y, width: side, height: side), level: .floating)
    w.backgroundColor = color; w.isOpaque = true
    w.orderFrontRegardless(); keep.append(w)
}
// Over each background: dark material on top, light below.
var probes: [(String, NSPoint)] = []
for (i, bg) in ["white", "black"].enumerated() {
    for (j, (name, look)) in [("dark", NSAppearance.Name.darkAqua), ("light", NSAppearance.Name.aqua)].enumerated() {
        let r = NSRect(x: origin.x + CGFloat(i) * side + 140, y: origin.y + 100 + CGFloat(1 - j) * 170, width: 240, height: 130)
        let w = window(r, level: NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1))
        let e = NSVisualEffectView(frame: NSRect(origin: .zero, size: r.size))
        e.material = .sidebar; e.blendingMode = .behindWindow; e.state = .active
        e.appearance = NSAppearance(named: look)
        w.contentView = e
        w.orderFrontRegardless(); keep.append(w)
        probes.append(("\(name) over \(bg)", NSPoint(x: r.midX, y: r.midY)))
    }
}
DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
    let path = "/tmp/bl-material.png"
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
    p.arguments = ["-x", "-D", "1", path]
    try! p.run(); p.waitUntilExit()
    let rep = NSBitmapImageRep(data: try! Data(contentsOf: URL(fileURLWithPath: path)))!
    let scale = CGFloat(rep.pixelsWide) / f.width
    print("macOS \(ProcessInfo.processInfo.operatingSystemVersionString), scale \(scale)")
    for (name, pt) in probes {
        let x = Int((pt.x - f.minX) * scale), y = Int((f.maxY - pt.y) * scale)
        var sum = [0.0, 0.0, 0.0]; var n = 0.0
        for dx in -10...10 { for dy in -10...10 {
            guard let c = rep.colorAt(x: x + dx, y: y + dy)?.usingColorSpace(.sRGB) else { continue }
            sum[0] += c.redComponent; sum[1] += c.greenComponent; sum[2] += c.blueComponent; n += 1
        } }
        let v = sum.map { Int(($0 / n * 255).rounded()) }
        print("\(name): \(v[0]) \(v[1]) \(v[2])")
    }
    exit(0)
}
app.run()
