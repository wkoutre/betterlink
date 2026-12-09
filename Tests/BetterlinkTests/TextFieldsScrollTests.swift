import Foundation
import Testing

/// Every text field keeps what is typed in view (Nick, 2026-12-09: "it should
/// be taken care of at the design system level"). DSTextField and
/// DSSearchField do it; any other TextField must wear `.scrollsWhileEditing()`
/// within its first few modifiers, so a new field can't bring the bug back.
struct TextFieldsScrollTests {
    @Test func everyTextFieldScrollsWhileEditing() throws {
        let sources = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/Betterlink")
        let files = try #require(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil))
        var missing: [String] = []
        var checked = 0
        for case let url as URL in files where url.pathExtension == "swift" {
            let lines = try String(contentsOf: url, encoding: .utf8).components(separatedBy: "\n")
            for (i, line) in lines.enumerated()
            where line.range(of: #"(^|[^A-Za-z])(TextField|SecureField)\("#, options: .regularExpression) != nil
                && !line.contains("func ") && !line.trimmingCharacters(in: .whitespaces).hasPrefix("//") {
                checked += 1
                let after = lines[i..<min(lines.count, i + 12)].joined(separator: "\n")
                if !after.contains(".scrollsWhileEditing()") { missing.append("\(url.lastPathComponent):\(i + 1)") }
            }
        }
        #expect(checked > 5)
        #expect(missing.isEmpty, "Add .scrollsWhileEditing() to: \(missing.joined(separator: ", "))")
    }
}
