import AppKit
import BetterlinkCore
import SwiftUI

/// Which Sidebar Profile the theme editor shows: the one whose cog asked
/// (Theme…), else the first.
@MainActor
final class SidebarThemeFocus: ObservableObject {
    static let shared = SidebarThemeFocus()
    @Published var profile: UUID?
    /// The Sidebar page should scroll to the theme (More Theme Settings…).
    @Published var reveal = false
}

/// Themes being tried and not yet saved, by Sidebar Profile: the opacity
/// while its slider is held, so every sidebar showing the profile follows the
/// slider and the file is written once, when it is let go.
@MainActor
final class SidebarThemeDraft {
    static let shared = SidebarThemeDraft()
    private(set) var themes: [UUID: SidebarTheme] = [:]

    /// Shows `theme` on the profile's sidebars without saving it; nil stops.
    func set(_ theme: SidebarTheme?, for profile: UUID) {
        guard themes[profile] != theme else { return }
        themes[profile] = theme
        SidebarController.shared.restyleAll()
    }

    /// The browser profile color a Sidebar Profile is shown with: that of the
    /// first browser profile linked to it that has one.
    static func browserColor(of profile: UUID) -> UInt32? {
        let lib = SidebarLibraryModel.shared.library
        return TabsModel.shared.profiles.values.filter { lib.profile(for: $0.ref)?.id == profile }
            .sorted { ($0.ref.browser, $0.ref.directory) < ($1.ref.browser, $1.ref.directory) }
            .compactMap(\.color).first
    }
}

/// A Sidebar Profile's theme: its color, opacity and blur, on the Sidebar page
/// and in the tour. Each row is its own, so a section draws them as rows.
/// Every change is saved at once, and every sidebar showing the profile
/// changes with it (`betterlink sidebar profiles theme` does the same).
struct SidebarThemeEditor: View {
    @ObservedObject private var lib = SidebarLibraryModel.shared
    @ObservedObject private var focus = SidebarThemeFocus.shared
    @ObservedObject private var tabs = TabsModel.shared
    /// The opacity while the slider is dragged: saved when it is let go.
    @State private var dragging: Double?

    enum ColorKind: Hashable, CaseIterable {
        case browser, custom, none
        var title: String {
            switch self {
            case .browser: "Browser profile's"
            case .custom: "Custom"
            case .none: "None"
            }
        }
    }

    private var profile: SidebarProfile? {
        lib.library.profiles.first { $0.id == focus.profile } ?? lib.library.profiles.first
    }

    private var theme: SidebarTheme { profile?.look ?? .standard }

    @ObservedObject private var pro = ProModel.shared

    var body: some View {
        if let profile {
            if !pro.isPro {
                Text("Themes are part of betterlink Pro. Without Pro every sidebar takes its browser profile's own color. See General › betterlink Pro.")
                    .font(DS.TextStyle.caption).foregroundStyle(DS.Palette.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if lib.library.profiles.count > 1 {
                LabeledContent("Sidebar Profile") {
                    DSPicker(accessibility: "Sidebar Profile", selection: editing, options: lib.library.profiles.map(\.id)) { id in
                        lib.library.profiles.first { $0.id == id }?.name ?? ""
                    }
                    .fixedSize()
                }
            }
            LabeledContent("Color") {
                HStack(spacing: DS.Space.space2) {
                    if case .custom = theme.color {
                        ColorPicker("Sidebar color", selection: customColor, supportsOpacity: false)
                            .labelsHidden()
                    }
                    DSPicker(accessibility: "Sidebar color", selection: colorKind, options: ColorKind.allCases) { $0.title }
                        .fixedSize()
                }
            }
            LabeledContent("Opacity") {
                HStack(spacing: DS.Space.space2) {
                    Slider(value: opacity, in: min(lowest, 0.99)...1, onEditingChanged: { editing in
                        if !editing, let d = dragging {
                            save { $0.opacity = d }
                            dragging = nil
                            SidebarThemeDraft.shared.set(nil, for: profile.id)
                        }
                    })
                    .frame(width: DS.scaled(160))
                    .accessibilityLabel("Opacity")
                    Text("\(Int(((dragging ?? shown.opacity) * 100).rounded()))%")
                        .monospacedDigit()
                        .foregroundStyle(DS.Palette.textSecondary)
                        .frame(width: DS.scaled(40), alignment: .trailing)
                }
                .disabled(shown.palette == nil)
            }
            Toggle(isOn: blur) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Blur what shows through")
                    Text(blurNote)
                        .font(DS.TextStyle.caption).foregroundStyle(DS.Palette.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .disabled(shown.palette == nil || (dragging ?? shown.opacity) >= 1)
            HStack(spacing: DS.Space.space3) {
                ThemeSwatch(style: preview)
                Text("Text stays readable (WCAG AA) whatever is behind the sidebar: opacity stops where it no longer would, and the color is darkened or lightened as far as that needs. Blur lets colors stay brighter.")
                    .font(DS.TextStyle.caption).foregroundStyle(DS.Palette.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if !theme.isStandard {
                    Button("Reset") { lib.change(profile: profile.id) { $0.look = .standard } }
                }
            }
        }
    }

    // MARK: - What it shows

    /// The browser profile color this Sidebar Profile is shown with: that of
    /// the first browser profile linked to it that has one.
    private var browserColor: UInt32? {
        _ = tabs.profiles // redrawn when the browser profiles change
        return profile.flatMap { SidebarThemeDraft.browserColor(of: $0.id) }
    }

    /// The style as saved, beside its browser profile.
    private var shown: SidebarStyle { theme.style(browserColor: browserColor) }

    /// The style with the slider where it is now.
    private var preview: SidebarStyle {
        var t = theme
        if let dragging { t.opacity = dragging }
        return t.style(browserColor: browserColor)
    }

    /// The lowest opacity the color shown can have and keep its text readable.
    private var lowest: Double { theme.lowestOpacity(browserColor: browserColor) }

    private var blurNote: String {
        if shown.palette == nil { return "Without a color the sidebar is the system's blurred material." }
        if (dragging ?? shown.opacity) >= 1 { return "Lower the opacity to see behind the sidebar." }
        return "Off, the windows behind the sidebar show as they are."
    }

    // MARK: - Bindings

    private func save(_ change: @escaping (inout SidebarTheme) -> Void) {
        guard let id = profile?.id else { return }
        lib.change(profile: id) { p in
            var t = p.look
            change(&t)
            p.look = t
        }
    }

    private var editing: Binding<UUID> {
        Binding(get: { profile?.id ?? UUID() }, set: { focus.profile = $0; dragging = nil })
    }

    private var colorKind: Binding<ColorKind> {
        Binding(get: {
            switch theme.color {
            case .browser: .browser
            case .custom: .custom
            case .none: .none
            }
        }, set: { kind in
            switch kind {
            case .browser: save { $0.color = .browser }
            case .none: save { $0.color = .none }
            case .custom:
                // Start from the color the sidebar has now, so nothing jumps.
                let start = shown.palette?.background.hex ?? browserColor ?? 0x3B5BDB
                save { $0.color = .custom(start) }
            }
        })
    }

    private var customColor: Binding<CGColor> {
        Binding(get: {
            guard case .custom(let c) = theme.color else { return CGColor(gray: 0.5, alpha: 1) }
            let rgb = SidebarPalette.RGB(hex: c)
            return CGColor(srgbRed: rgb.r, green: rgb.g, blue: rgb.b, alpha: 1)
        }, set: { cg in
            guard let srgb = cg.converted(to: CGColorSpace(name: CGColorSpace.sRGB)!, intent: .defaultIntent, options: nil),
                  let c = srgb.components, c.count >= 3 else { return }
            let hex = SidebarPalette.RGB(Double(c[0]), Double(c[1]), Double(c[2])).hex
            if case .custom(let now) = theme.color, now == hex { return }
            save { $0.color = .custom(hex) }
        })
    }

    private var opacity: Binding<Double> {
        Binding(get: { dragging ?? max(theme.opacity, lowest) }, set: { v in
            let d = (v * 100).rounded() / 100
            dragging = d
            // The sidebars follow the slider; the file waits for it to be let go.
            if let id = profile?.id { var t = theme; t.opacity = d; SidebarThemeDraft.shared.set(t, for: id) }
        })
    }

    private var blur: Binding<Bool> {
        Binding(get: { theme.blur }, set: { b in save { $0.blur = b } })
    }
}

/// A small sidebar-shaped sample: the color at its opacity over a white and a
/// black half (the worst a window behind could be), with text in its palette.
private struct ThemeSwatch: View {
    let style: SidebarStyle

    var body: some View {
        ZStack {
            HStack(spacing: 0) { Color.white; Color.black }
            if let p = style.palette {
                Color(.sRGB, red: p.background.r, green: p.background.g, blue: p.background.b, opacity: p.opacity)
                Text("Aa")
                    .font(DS.TextStyle.headline)
                    .foregroundStyle(Color(.sRGB, red: p.foreground.r, green: p.foreground.g, blue: p.foreground.b, opacity: 1))
            } else {
                Rectangle().fill(.regularMaterial)
                Text("Aa").font(DS.TextStyle.headline).foregroundStyle(DS.Palette.text)
            }
        }
        .frame(width: DS.scaled(48), height: DS.scaled(32))
        .clipShape(RoundedRectangle(cornerRadius: DS.Radius.radiusSm, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: DS.Radius.radiusSm, style: .continuous).strokeBorder(DS.Palette.borderSubtle, lineWidth: 1))
        .accessibilityHidden(true)
    }
}
