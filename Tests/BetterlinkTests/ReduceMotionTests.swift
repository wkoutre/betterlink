import Foundation
import SwiftUI
import Testing
@testable import Betterlink

/// With Reduce Motion on nothing in betterlink moves for show.
struct ReduceMotionTests {
    @Test func motionIsNoneUnderReduceMotion() {
        #expect(Motion.quick(true) == nil)
        #expect(Motion.hover(true) == nil)
        #expect(Motion.press(true) == nil)
        #expect(Motion.toggle(true) == nil)
        #expect(Motion.pressScale(true, true) == 1)
    }

    @Test func motionPlaysOtherwise() {
        #expect(Motion.hover(false) == .easeOut(duration: 0.12))
        #expect(Motion.press(false) == .easeOut(duration: 0.08))
        #expect(Motion.toggle(false) == .spring(response: 0.25, dampingFraction: 0.85))
        #expect(Motion.pressScale(true, false) == 0.98)
        #expect(Motion.pressScale(false, false) == 1)
    }

    /// An animation written straight into a view skips the setting, as the
    /// buttons' and switches' did. Use `Motion`, or check the setting on the line.
    @Test func everyAnimationChecksReduceMotion() throws {
        let sources = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/Betterlink")
        let files = try #require(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil))
        let curve = #"\.(easeOut|easeIn|easeInOut|linear|spring|interactiveSpring|interpolatingSpring|snappy|smooth|bouncy|timingCurve)\("#
        let bare = #"withAnimation(\(\))? *\{|\.animation\(\.|withAnimation\(\."#
        var missing: [String] = []
        var checked = 0
        for case let url as URL in files where url.pathExtension == "swift" && url.lastPathComponent != "Motion.swift" {
            for (i, line) in try String(contentsOf: url, encoding: .utf8).components(separatedBy: "\n").enumerated()
            where !line.trimmingCharacters(in: .whitespaces).hasPrefix("//") {
                if line.contains("Motion.") { checked += 1 }
                guard line.range(of: curve, options: .regularExpression) != nil || line.range(of: bare, options: .regularExpression) != nil,
                      !line.contains("reduceMotion") else { continue }
                missing.append("\(url.lastPathComponent):\(i + 1)")
            }
        }
        #expect(checked > 20)
        #expect(missing.isEmpty, "Take the animation from Motion, with reduceMotion: \(missing.joined(separator: ", "))")
    }
}
