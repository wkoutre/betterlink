import Foundation
import TabSyncCore

/// A folder's color in the sidebar (#41): one of Chrome's tab group colors,
/// by name ("blue"), so a folder and a tab group of the same color match.
/// Kept in sidebar.json and in sync as the name. A name this betterlink
/// doesn't know (a newer one wrote it) is kept as it is and drawn plain.
///
/// The color tints the folder's glyph, never its name, and is drawn only as
/// dark or as light as reads on the sidebar: at least 3:1 against every
/// background it can be on (WCAG 1.4.11, non-text contrast), the same check
/// the profile tint makes for text.
public enum FolderColor {
    /// The choices, in Chrome's order.
    public static var names: [String] { TabGroup.colors }

    /// The minimum contrast of a folder's glyph with what is behind it.
    public static let minimumContrast = 3.0

    public static func isKnown(_ name: String) -> Bool { names.contains(name) }

    /// The color as Chrome draws it, or nil for a name this betterlink doesn't know.
    public static func rgb(_ name: String) -> SidebarPalette.RGB? {
        isKnown(name) ? SidebarPalette.RGB(hex: TabGroup.rgb(name)) : nil
    }

    /// What the sidebar can be drawn over: a profile color's background, else
    /// the system's sidebar material in the light or dark appearance, from its
    /// darkest to its lightest.
    public static func backgrounds(palette: SidebarPalette?, dark: Bool) -> [SidebarPalette.RGB] {
        if let palette { return [palette.background] }
        let m = SidebarPalette.Backdrop.material(dark: dark)
        return [m.darkest, m.lightest]
    }

    /// `c`, or the nearest shade of it (toward black on a light sidebar,
    /// toward white on a dark one) that reads on every one of `backgrounds`.
    public static func readable(_ c: SidebarPalette.RGB, on backgrounds: [SidebarPalette.RGB]) -> SidebarPalette.RGB {
        func reads(_ x: SidebarPalette.RGB) -> Bool { backgrounds.allSatisfy { SidebarPalette.contrast(x, $0) >= minimumContrast } }
        if reads(c) || backgrounds.isEmpty { return c }
        let light = backgrounds.map(SidebarPalette.luminance).reduce(0, +) / Double(backgrounds.count) > 0.18
        let toward = light ? SidebarPalette.RGB(0, 0, 0) : SidebarPalette.RGB(1, 1, 1)
        for step in 1...20 {
            let x = SidebarPalette.blend(toward, Double(step) / 20, over: c)
            if reads(x) { return x }
        }
        return toward
    }

    /// The glyph's color for a folder colored `name`, or nil to draw it plain.
    public static func shown(_ name: String?, palette: SidebarPalette?, dark: Bool) -> SidebarPalette.RGB? {
        guard let name, let c = rgb(name) else { return nil }
        return readable(c, on: backgrounds(palette: palette, dark: dark))
    }
}
