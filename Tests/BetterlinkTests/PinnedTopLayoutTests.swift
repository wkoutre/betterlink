import AppKit
import BetterlinkCore
import SwiftUI
import Testing
@testable import Betterlink

/// The sidebar's Favorites held over its scrolling list (`PinnedTopLayout`),
/// drawn offscreen: a red "grid" in a scroll view, as the Favorites are, over
/// a blue list. The Favorites' height comes from their scroll view's ideal
/// height, so these also pin that a vertical scroll view reports its
/// content's height when asked for its ideal one.
@MainActor @Suite struct PinnedTopLayoutTests {
    private let size = CGSize(width: 280, height: 560)

    private func drawn(grid: CGFloat?) throws -> NSBitmapImageRep {
        let host = NSHostingView(rootView: PinnedTopLayout {
            if let grid {
                ScrollView { Color.red.frame(height: grid) }
                    .scrollBounceBehavior(.basedOnSize)
            }
            ScrollView { Color.blue.frame(height: 2000) }
        }
        .scrollIndicators(.never))
        host.sizingOptions = []
        host.frame = CGRect(origin: .zero, size: size)
        for _ in 0..<3 {
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        let image = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: image)
        return image
    }

    /// Where red gives way to blue, in points from the top, down the middle.
    private func edge(_ image: NSBitmapImageRep) -> CGFloat {
        let scale = CGFloat(image.pixelsHigh) / size.height
        let x = image.pixelsWide / 2
        for y in 0..<image.pixelsHigh {
            if let c = image.colorAt(x: x, y: y)?.usingColorSpace(.sRGB), c.blueComponent > c.redComponent {
                return CGFloat(y) / scale
            }
        }
        return size.height
    }

    @Test func favoritesThatFitTakeTheirOwnHeight() throws {
        #expect(abs(edge(try drawn(grid: 120)) - 120) <= 1)
    }

    /// However many Favorites, the list keeps the other half of the sidebar.
    @Test func tallFavoritesStopAtTheirShareOfTheSidebar() throws {
        let share = CGFloat(PinnedFavorites.share)
        #expect(abs(edge(try drawn(grid: 3000)) - size.height * share) <= 1)
    }

    @Test func noFavoritesLeaveTheWholeSidebarToTheList() throws {
        #expect(edge(try drawn(grid: nil)) == 0)
    }
}
