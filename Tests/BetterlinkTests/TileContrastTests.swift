import AppKit
import BetterlinkCore
import SwiftUI
import Testing
@testable import Betterlink

/// The white symbol on every page and tour tile keeps 3:1 to the tile, WCAG's
/// floor for a graphic, measured on the tile as SwiftUI draws it (its gradient
/// is lighter at the top than the token) in light and in dark.
@MainActor
struct TileContrastTests {
    @Test func whiteKeepsThreeToOneOnEveryTile() throws {
        let tiles = RootView.Page.allCases.map { ("page \($0.rawValue)", $0.tile) }
            + TourTile.allCases.map { ("tour \($0.rawValue)", $0.color) }
        for scheme in [ColorScheme.light, .dark] {
            for (name, color) in tiles {
                let worst = try Self.lowestContrastToWhite(color, scheme)
                #expect(worst >= 3, "\(name) in \(scheme): \(worst):1")
                print("tile contrast: \(name) \(scheme) \(String(format: "%.2f", worst))")
            }
        }
    }

    /// The accent, coral and success tokens the tiles had: the measure sees
    /// what was wrong with them in dark mode.
    @Test func theMeasureCatchesALightTile() throws {
        for color in [DS.Palette.accentText, DS.Palette.coral, DS.Palette.success] {
            #expect(try Self.lowestContrastToWhite(color, .dark) < 3)
        }
    }

    private static func lowestContrastToWhite(_ color: Color, _ scheme: ColorScheme) throws -> Double {
        let side = 40
        let renderer = ImageRenderer(content: Rectangle().fill(color.gradient)
            .frame(width: CGFloat(side), height: CGFloat(side)).environment(\.colorScheme, scheme))
        renderer.scale = 1
        let image = try #require(renderer.cgImage)
        var px = [UInt8](repeating: 0, count: side * side * 4)
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let drawn = px.withUnsafeMutableBytes { raw -> Bool in
            guard let c = CGContext(data: raw.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                    space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            c.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        try #require(drawn)
        func linear(_ v: UInt8) -> Double {
            let c = Double(v) / 255
            return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        var worst = Double.infinity
        for i in stride(from: 0, to: px.count, by: 4) {
            try #require(px[i + 3] == 255)
            let l = 0.2126 * linear(px[i]) + 0.7152 * linear(px[i + 1]) + 0.0722 * linear(px[i + 2])
            worst = min(worst, 1.05 / (l + 0.05))
        }
        return worst
    }
}
