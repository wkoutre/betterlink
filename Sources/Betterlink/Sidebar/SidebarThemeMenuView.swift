import AppKit
import BetterlinkCore

/// The ⚙ menu's Theme submenu: a Sidebar Profile's color, opacity and blur,
/// changed right where the menu was opened. The menu stays open while they
/// change, and every sidebar showing the profile follows each change, so the
/// sidebar beside the menu is the preview. Swatches, the toggle and Reset save
/// at once; the two sliders show their value while held (`SidebarThemeDraft`)
/// and save it when let go. The Sidebar page's editor and
/// `betterlink sidebar profiles theme` change the same theme.
///
/// AppKit controls, not SwiftUI: a menu tracks the mouse in its own run loop
/// mode, where AppKit's controls are made to work.
@MainActor
final class SidebarThemeMenuView: NSView {
    private let profile: UUID
    private let browserColor: UInt32?

    private let proNote = NSTextField(wrappingLabelWithString:
        "Themes are part of betterlink Pro. Without Pro every sidebar takes its browser profile's own color.")
    private let proButton = NSButton(title: "betterlink Pro…", target: nil, action: nil)
    private let colorName = NSTextField(labelWithString: "")
    private var swatches: [Swatch] = []
    private let hue = NSSlider(value: 0, minValue: 0, maxValue: 1, target: nil, action: nil)
    private let opacity = NSSlider(value: 1, minValue: 0, maxValue: 1, target: nil, action: nil)
    private let percent = NSTextField(labelWithString: "100%")
    private let blur = NSButton(checkboxWithTitle: "Blur what shows through", target: nil, action: nil)
    private let reset = NSButton(title: "Reset", target: nil, action: nil)

    static let width: CGFloat = 256
    private static let inset: CGFloat = 14

    init(profile: UUID) {
        self.profile = profile
        browserColor = SidebarThemeDraft.browserColor(of: profile)
        super.init(frame: .zero)
        build()
        refresh()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    // MARK: - The theme

    private var saved: SidebarTheme {
        SidebarLibraryModel.shared.library.profiles.first { $0.id == profile }?.look ?? .standard
    }

    /// What the sidebar shows now: the theme being tried, else the saved one.
    private var theme: SidebarTheme { SidebarThemeDraft.shared.themes[profile] ?? saved }

    private var isPro: Bool { ProModel.shared.isPro }

    private func save(_ t: SidebarTheme) {
        if t != saved { _ = SidebarLibraryModel.shared.change(profile: profile) { $0.look = t } }
        SidebarThemeDraft.shared.set(nil, for: profile)
        refresh()
    }

    private func change(_ edit: (inout SidebarTheme) -> Void) {
        var t = theme
        edit(&t)
        save(t)
    }

    /// While a slider is held its value only shows; let go (or moved from
    /// the keyboard or VoiceOver), it is saved.
    private func tryOrSave(_ t: SidebarTheme) {
        guard let type = NSApp.currentEvent?.type, type == .leftMouseDown || type == .leftMouseDragged else { save(t); return }
        SidebarThemeDraft.shared.set(t, for: profile)
        refresh()
    }

    // MARK: - Colors

    /// What each swatch chooses, in the order drawn.
    private enum Choice: Equatable {
        case browser, none, swatch(String, UInt32)
        var color: SidebarTheme.ColorChoice {
            switch self {
            case .browser: .browser
            case .none: .none
            case .swatch(_, let hex): .custom(hex)
            }
        }
    }

    private var choices: [Choice] { [.browser, .none] + SidebarTheme.swatches.map { .swatch($0.name, $0.hex) } }

    private func name(of c: Choice) -> String {
        switch c {
        case .browser: browserColor == nil ? "Browser profile's (it has none)" : "Browser profile's color"
        case .none: "None, the standard look"
        case .swatch(let n, _): n.prefix(1).uppercased() + n.dropFirst()
        }
    }

    /// The name of what is chosen now.
    private var chosenName: String {
        if let c = choices.first(where: { $0.color == theme.color }) { return name(of: c) }
        if case .custom(let hex) = theme.color { return "Custom \(SidebarTheme.hex(hex))" }
        return ""
    }

    /// A custom color from the hue slider: one shade per hue, which the
    /// palette darkens or lightens as far as its text needs.
    private static func color(hue h: Double) -> UInt32 {
        let c = NSColor(colorSpace: .sRGB, hue: h, saturation: 0.55, brightness: 0.65, alpha: 1)
        return SidebarPalette.RGB(Double(c.redComponent), Double(c.greenComponent), Double(c.blueComponent)).hex
    }

    private static func hue(of hex: UInt32) -> Double {
        let rgb = SidebarPalette.RGB(hex: hex)
        return Double(NSColor(srgbRed: rgb.r, green: rgb.g, blue: rgb.b, alpha: 1).hueComponent)
    }

    // MARK: - Building

    private func caption(_ text: String) -> NSTextField {
        let f = NSTextField(labelWithString: text)
        f.font = .systemFont(ofSize: NSFont.smallSystemFontSize, weight: .semibold)
        f.textColor = .secondaryLabelColor
        return f
    }

    private func build() {
        let inner = Self.width - Self.inset * 2

        proNote.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        proNote.textColor = .secondaryLabelColor
        proNote.preferredMaxLayoutWidth = inner
        proButton.target = self
        proButton.action = #selector(showPro)
        proButton.controlSize = .small
        proButton.bezelStyle = .push

        colorName.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        colorName.textColor = .secondaryLabelColor
        colorName.lineBreakMode = .byTruncatingTail
        colorName.alignment = .right
        colorName.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let colorHead = NSStackView(views: [caption("Color"), colorName])
        colorHead.distribution = .fill

        var rows: [NSView] = []
        var row: [NSView] = []
        for c in choices {
            let s = Swatch(fill: fill(of: c), slashed: c == .none, globe: c == .browser)
            s.setAccessibilityLabel(name(of: c))
            s.onChoose = { [weak self] in self?.change { $0.color = c.color } }
            s.onHover = { [weak self] inside in
                guard let self else { return }
                colorName.stringValue = inside ? name(of: c) : chosenName
            }
            swatches.append(s)
            row.append(s)
            if row.count == 6 { rows.append(swatchRow(row)); row = [] }
        }
        if !row.isEmpty { rows.append(swatchRow(row)) }
        let grid = NSStackView(views: rows)
        grid.orientation = .vertical
        grid.alignment = .leading
        grid.spacing = 8

        hue.cell = HueSliderCell()
        hue.minValue = 0; hue.maxValue = 1
        hue.isContinuous = true
        hue.controlSize = .small
        hue.target = self
        hue.action = #selector(hueMoved)
        hue.setAccessibilityLabel("Custom color")
        let hueRow = labeled("Custom", hue)

        opacity.cell = MenuSliderCell()
        opacity.minValue = 0; opacity.maxValue = 1; opacity.doubleValue = 1
        opacity.isContinuous = true
        opacity.controlSize = .small
        opacity.target = self
        opacity.action = #selector(opacityMoved)
        opacity.setAccessibilityLabel("Opacity")
        percent.font = .monospacedDigitSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
        percent.textColor = .secondaryLabelColor
        percent.alignment = .right
        percent.widthAnchor.constraint(equalToConstant: 36).isActive = true
        let opacityRow = labeled("Opacity", opacity, percent)

        blur.target = self
        blur.action = #selector(blurChanged)
        blur.controlSize = .small
        blur.font = .systemFont(ofSize: NSFont.systemFontSize(for: .small))

        reset.target = self
        reset.action = #selector(resetTheme)
        reset.controlSize = .small
        reset.bezelStyle = .push
        let bottom = NSStackView(views: [blur, NSView(), reset])
        bottom.distribution = .fill

        let stack = NSStackView(views: [proNote, proButton, colorHead, grid, hueRow, opacityRow, bottom])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.setCustomSpacing(6, after: colorHead)
        stack.edgeInsets = NSEdgeInsets(top: 4, left: Self.inset, bottom: 6, right: Self.inset)
        stack.translatesAutoresizingMaskIntoConstraints = false
        for v in [proNote, colorHead, hueRow, opacityRow, bottom] { v.widthAnchor.constraint(equalToConstant: inner).isActive = true }
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            widthAnchor.constraint(equalToConstant: Self.width),
        ])
        proNote.isHidden = isPro
        proButton.isHidden = isPro
        frame = NSRect(origin: .zero, size: fittingSize)
    }

    private func swatchRow(_ views: [NSView]) -> NSStackView {
        let r = NSStackView(views: views)
        r.spacing = 10
        return r
    }

    private func labeled(_ title: String, _ views: NSView...) -> NSStackView {
        let label = NSTextField(labelWithString: title)
        label.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        label.widthAnchor.constraint(equalToConstant: 52).isActive = true
        let r = NSStackView(views: [label as NSView] + views)
        r.spacing = 6
        r.distribution = .fill
        return r
    }

    private func fill(of c: Choice) -> NSColor? {
        let hex: UInt32?
        switch c {
        case .browser: hex = browserColor
        case .none: hex = nil
        case .swatch(_, let h): hex = h
        }
        guard let hex else { return nil }
        let rgb = SidebarPalette.RGB(hex: hex)
        return NSColor(srgbRed: rgb.r, green: rgb.g, blue: rgb.b, alpha: 1)
    }

    // MARK: - Showing the theme

    private func refresh() {
        let t = theme
        let style = t.style(browserColor: browserColor)
        let enabled = isPro
        for (s, c) in zip(swatches, choices) {
            s.selected = c.color == t.color
            s.isEnabled = enabled
        }
        colorName.stringValue = chosenName
        if case .custom(let hex) = t.color, SidebarTheme.swatchName(hex) == nil {
            if NSApp.currentEvent?.type != .leftMouseDragged { hue.doubleValue = Self.hue(of: hex) }
            (hue.cell as? HueSliderCell)?.chosen = true
        } else {
            (hue.cell as? HueSliderCell)?.chosen = false
        }
        hue.isEnabled = enabled
        hue.needsDisplay = true

        let lowest = t.lowestOpacity(browserColor: browserColor)
        opacity.minValue = min(lowest, 0.99)
        opacity.doubleValue = max(t.opacity, lowest)
        opacity.isEnabled = enabled && style.palette != nil
        percent.stringValue = "\(Int((max(t.opacity, lowest) * 100).rounded()))%"
        percent.textColor = opacity.isEnabled ? .secondaryLabelColor : .tertiaryLabelColor

        blur.state = t.blur ? .on : .off
        blur.isEnabled = enabled && style.palette != nil && max(t.opacity, lowest) < 1
        reset.isEnabled = enabled && !saved.isStandard
    }

    // MARK: - Actions

    @objc private func hueMoved() {
        var t = theme
        t.color = .custom(Self.color(hue: hue.doubleValue))
        tryOrSave(t)
    }

    @objc private func opacityMoved() {
        var t = theme
        t.opacity = (opacity.doubleValue * 100).rounded() / 100
        tryOrSave(t)
    }

    @objc private func blurChanged() { change { $0.blur = blur.state == .on } }

    @objc private func resetTheme() { save(.standard) }

    @objc private func showPro() {
        closeMenu()
        DispatchQueue.main.async { BetterlinkWindow.open(.general) }
    }

    private func closeMenu() {
        var menu = enclosingMenuItem?.menu
        while let up = menu?.supermenu { menu = up }
        menu?.cancelTracking()
    }

    /// The menu closed with a slider still held (Escape): the sidebar goes
    /// back to the saved theme.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { SidebarThemeDraft.shared.set(nil, for: profile) }
    }
}

/// One color to choose: a circle, ringed when chosen. `nil` fill: the
/// standard material, drawn grey; `slashed` crosses it out (None); `globe`
/// marks the browser profile's own color.
private final class Swatch: NSView {
    private let fill: NSColor?
    private let slashed: Bool
    private let globe: Bool
    var onChoose: () -> Void = {}
    var onHover: (Bool) -> Void = { _ in }
    var selected = false { didSet { if selected != oldValue { needsDisplay = true; setAccessibilitySelected(selected) } } }
    var isEnabled = true { didSet { if isEnabled != oldValue { needsDisplay = true; setAccessibilityEnabled(isEnabled) } } }
    private static let size: CGFloat = 22

    init(fill: NSColor?, slashed: Bool, globe: Bool) {
        self.fill = fill; self.slashed = slashed; self.globe = globe
        super.init(frame: NSRect(x: 0, y: 0, width: Self.size, height: Self.size))
        setAccessibilityElement(true)
        setAccessibilityRole(.radioButton)
        widthAnchor.constraint(equalToConstant: Self.size).isActive = true
        heightAnchor.constraint(equalToConstant: Self.size).isActive = true
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override func draw(_ dirtyRect: NSRect) {
        let ring = bounds.insetBy(dx: 1, dy: 1)
        let dot = bounds.insetBy(dx: 4, dy: 4)
        // Dimmed when off: each color's own alpha times this, so the system's
        // see-through greys keep theirs.
        let dim: CGFloat = isEnabled ? 1 : 0.4
        func shade(_ c: NSColor) -> NSColor { c.withAlphaComponent(c.alphaComponent * dim) }
        if selected {
            shade(.controlAccentColor).setStroke()
            let p = NSBezierPath(ovalIn: ring)
            p.lineWidth = 2
            p.stroke()
        }
        let circle = NSBezierPath(ovalIn: dot)
        shade(fill ?? .quaternaryLabelColor).setFill()
        circle.fill()
        NSColor.separatorColor.setStroke()
        circle.lineWidth = 0.5
        circle.stroke()
        if slashed {
            shade(.systemRed).setStroke()
            let s = NSBezierPath()
            s.move(to: NSPoint(x: dot.minX + 2, y: dot.minY + 2))
            s.line(to: NSPoint(x: dot.maxX - 2, y: dot.maxY - 2))
            s.lineWidth = 1.5
            s.stroke()
        }
        if globe {
            let tint = shade(fill == nil ? .secondaryLabelColor : .white)
            let config = NSImage.SymbolConfiguration(pointSize: 9, weight: .semibold)
                .applying(NSImage.SymbolConfiguration(paletteColors: [tint]))
            if let g = NSImage(systemSymbolName: "globe", accessibilityDescription: nil)?.withSymbolConfiguration(config) {
                g.draw(in: NSRect(x: dot.midX - g.size.width / 2, y: dot.midY - g.size.height / 2,
                                  width: g.size.width, height: g.size.height))
            }
        }
    }

    override func mouseEntered(with event: NSEvent) { onHover(true) }
    override func mouseExited(with event: NSEvent) { onHover(false) }
    override func mouseDown(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) {
        guard isEnabled, bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
        onChoose()
    }
    override func accessibilityPerformPress() -> Bool {
        guard isEnabled else { return false }
        onChoose()
        return true
    }
}

/// A slider cell that tracks the mouse right inside a menu. With the stock
/// cell, a slider in this menu jumped to its maximum on the first drag event
/// and saved it: the action reported 0.80 on mouse down, then 1.0 with the
/// pointer where it was (measured on macOS 27.2.1, MAC-MINI-16, PR 264). A
/// cell that draws its own bar is tracked by AppKit's own cell tracking, as
/// the Custom slider always was, and follows the pointer.
private class MenuSliderCell: NSSliderCell {
    override func drawBar(inside rect: NSRect, flipped: Bool) {
        super.drawBar(inside: rect, flipped: flipped)
    }
}

/// The Custom slider's bar: every hue, so the knob sits on the color it picks.
/// Ringed in the accent color while a custom color is the one chosen.
private final class HueSliderCell: MenuSliderCell {
    var chosen = false

    override func drawBar(inside rect: NSRect, flipped: Bool) {
        let bar = rect.insetBy(dx: 0, dy: max(0, (rect.height - 6) / 2))
        let path = NSBezierPath(roundedRect: bar, xRadius: 3, yRadius: 3)
        let colors = stride(from: 0.0, through: 1.0, by: 1.0 / 12).map {
            NSColor(hue: $0, saturation: 0.55, brightness: isEnabled ? 0.8 : 0.5, alpha: 1)
        }
        NSGradient(colors: colors)?.draw(in: path, angle: 0)
        if chosen {
            NSColor.controlAccentColor.setStroke()
            let ring = NSBezierPath(roundedRect: bar.insetBy(dx: -1.5, dy: -1.5), xRadius: 4.5, yRadius: 4.5)
            ring.lineWidth = 1.5
            ring.stroke()
        }
    }
}
