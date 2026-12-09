import AppKit
import Testing
@testable import Betterlink

/// A Link Rules Pattern field (a text field in a List row) didn't scroll while
/// typing: its cell can't scroll, so the field editor's text container was
/// only as wide as the field and the caret stuck at the right edge
/// (Nick, 2026-12-09). The widener behind the field fixes the editor.
@MainActor @Suite(.serialized) struct FieldEditorWidenerTests {
    private func setUp() -> (NSWindow, NSTextField, FieldEditorWidener) {
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 400, height: 100), styleMask: .titled,
                              backing: .buffered, defer: false)
        // Closed by the test; ARC owns it, so AppKit must not release it too.
        window.isReleasedWhenClosed = false
        let frame = CGRect(x: 20, y: 30, width: 150, height: 24)
        let widener = FieldEditorWidener(frame: frame)
        let field = NSTextField(frame: frame)
        // What SwiftUI gives a field in a List row.
        field.cell?.isScrollable = false
        field.cell?.lineBreakMode = .byTruncatingTail
        window.contentView?.addSubview(widener)
        window.contentView?.addSubview(field)
        return (window, field, widener)
    }

    @Test func editingAFieldThatCannotScrollGetsAWideEditor() throws {
        let (window, field, _) = setUp()
        defer { window.close() }
        #expect(window.makeFirstResponder(field))
        let editor = try #require(field.currentEditor() as? NSTextView)
        editor.insertText(String(repeating: "https://example.com/long/path/", count: 4), replacementRange: editor.selectedRange())
        let container = try #require(editor.textContainer)
        #expect(!container.widthTracksTextView)
        #expect(container.size.width > 10_000)
    }

    @Test func leavesAnotherFieldsEditorAlone() throws {
        let (window, _, _) = setUp()
        defer { window.close() }
        let other = NSTextField(frame: CGRect(x: 200, y: 30, width: 150, height: 24))
        other.cell?.isScrollable = false
        window.contentView?.addSubview(other)
        #expect(window.makeFirstResponder(other))
        let editor = try #require(other.currentEditor() as? NSTextView)
        editor.insertText("x", replacementRange: editor.selectedRange())
        let container = try #require(editor.textContainer)
        #expect(container.size.width < 10_000)
    }
}
