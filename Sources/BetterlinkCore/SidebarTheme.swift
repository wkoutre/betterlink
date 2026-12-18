import Foundation
import TabSyncCore

/// How a Sidebar Profile's sidebar is drawn. By default it takes its browser
/// profile's color, solid, as it always has; a theme changes only what it says.
/// Saved with the Sidebar Profile in sidebar.json, and synced with its name.
public struct SidebarTheme: Equatable, Sendable {
    public enum ColorChoice: Equatable, Sendable {
        /// The browser profile's own color, or the standard look when it has none.
        case browser
        /// This color, whatever the browser profile's.
        case custom(UInt32)
        /// The standard look (the system's sidebar material), never a color.
        case none
    }

    public var color: ColorChoice
    /// How opaque the color is, 0 to 1. Below 1 what is behind the sidebar
    /// shows through; the palette raises it to what keeps the text readable.
    public var opacity: Double
    /// What shows through is blurred (the system's sidebar material), or seen as it is.
    public var blur: Bool

    public init(color: ColorChoice = .browser, opacity: Double = 1, blur: Bool = true) {
        self.color = color; self.opacity = opacity; self.blur = blur
    }

    public static let standard = SidebarTheme()

    /// The color this theme paints with beside a browser profile of
    /// `browserColor`, or nil for the standard material.
    public func hex(browserColor: UInt32?) -> UInt32? {
        switch color {
        case .browser: return browserColor
        case .custom(let c): return c
        case .none: return nil
        }
    }

    /// The lowest opacity its color can have and keep its text readable over
    /// anything behind it (1 without a color: nothing to lower).
    public func lowestOpacity(browserColor: UInt32?) -> Double {
        hex(browserColor: browserColor).map { SidebarPalette.lowestOpacity(profileColor: $0, blurred: blur) } ?? 1
    }
    public var isStandard: Bool { self == .standard }

    /// What a sidebar showing this theme looks like, beside a browser profile
    /// of `browserColor` (nil: it has none).
    public func style(browserColor: UInt32?) -> SidebarStyle {
        let hex = hex(browserColor: browserColor)
        // Without a color the system's material is the whole background:
        // it stays, blurred, or nothing would be behind the text.
        guard let hex else { return SidebarStyle(palette: nil, blur: true) }
        return SidebarStyle(palette: SidebarPalette(profileColor: hex, opacity: opacity, blurred: blur), blur: blur)
    }

    // MARK: - Words

    /// "browser", "none" or "#RRGGBB".
    public var colorWord: String {
        switch color {
        case .browser: return "browser"
        case .none: return "none"
        case .custom(let c): return Self.hex(c)
        }
    }

    public static func hex(_ c: UInt32) -> String { String(format: "#%06X", c & 0xFFFFFF) }

    /// The colors offered as swatches (the sidebar's Theme menu): Chrome's tab
    /// group colors, by name, so a sidebar can match a folder or a tab group.
    public static var swatches: [(name: String, hex: UInt32)] { TabGroup.colors.map { ($0, TabGroup.rgb($0)) } }

    /// The swatch's name for `hex`, or nil when it is none of them.
    public static func swatchName(_ hex: UInt32) -> String? { swatches.first { $0.hex == hex }?.name }

    /// "browser", "none", a swatch's name ("blue"), or a color as #RRGGBB,
    /// RRGGBB or #RGB. Nil for anything else. A swatch is kept as its color.
    public static func color(_ word: String) -> ColorChoice? {
        let w = word.trimmingCharacters(in: .whitespaces).lowercased()
        if w == "browser" { return .browser }
        if w == "none" { return ColorChoice.none }
        if let s = swatches.first(where: { $0.name == w }) { return .custom(s.hex) }
        var digits = w.hasPrefix("#") ? String(w.dropFirst()) : w
        if digits.count == 3 { digits = digits.map { "\($0)\($0)" }.joined() }
        guard digits.count == 6, digits.allSatisfy(\.isHexDigit), let v = UInt32(digits, radix: 16) else { return nil }
        return .custom(v)
    }

    /// The theme as one line, for sync: "browser 1 blur", "#336699 0.85 clear".
    public var syncString: String {
        let o = (min(max(opacity, 0), 1) * 100).rounded() / 100
        return "\(colorWord) \(o) \(blur ? "blur" : "clear")"
    }

    /// A theme from `syncString`; parts it can't read stay as they are by default.
    public init(syncString s: String) {
        let parts = s.split(separator: " ").map(String.init)
        self.init()
        if let c = parts.first.flatMap(Self.color) { color = c }
        if parts.count > 1, let o = Double(parts[1]), o.isFinite { opacity = min(max(o, 0), 1) }
        if parts.count > 2 { blur = parts[2] != "clear" }
    }
}

extension SidebarTheme: Codable {
    private enum CodingKeys: String, CodingKey { case color, opacity, blur }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init()
        if let word = try c.decodeIfPresent(String.self, forKey: .color), let parsed = Self.color(word) { color = parsed }
        if let o = try c.decodeIfPresent(Double.self, forKey: .opacity), o.isFinite { opacity = min(max(o, 0), 1) }
        if let b = try c.decodeIfPresent(Bool.self, forKey: .blur) { blur = b }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(colorWord, forKey: .color)
        try c.encode(opacity, forKey: .opacity)
        try c.encode(blur, forKey: .blur)
    }
}

/// What a sidebar is drawn with: its readable palette (nil: the standard
/// look), and whether what shows through it is blurred.
public struct SidebarStyle: Equatable, Sendable {
    public var palette: SidebarPalette?
    public var blur: Bool
    public init(palette: SidebarPalette?, blur: Bool) { self.palette = palette; self.blur = blur }
    public static let standard = SidebarStyle(palette: nil, blur: true)
    /// How opaque its color is drawn (1 without one: the material alone).
    public var opacity: Double { palette?.opacity ?? 1 }
}
