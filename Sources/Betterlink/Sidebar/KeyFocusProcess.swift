import AppKit
import BetterlinkCore
import Carbon.HIToolbox

/// Which process has the keyboard, as the window server says (its key
/// focus), and handing a press on to it (`KeyFocus`).
///
/// The front app isn't the answer: a non-activating panel (Maccy's list, a
/// launcher) takes the keyboard while the browser stays the front app, and
/// neither the browser nor Accessibility says so (measured on macOS 27.2.1,
/// MAC-MINI-16, 2026-12-11: Chrome's windows and the system-wide element read
/// the same with the panel up as without it). SkyLight's
/// `SLPSGetKeyFocusProcess` names the panel's process the moment it is key.
@MainActor
enum KeyFocusProcess {
    /// Writes the process to the first pointer and a byte to the second (1
    /// while the front app has the keyboard), the second without a nil check:
    /// read from its disassembly on macOS 27.2.1. Both are always passed; a
    /// macOS whose call takes only the first ignores the second.
    private typealias GetKeyFocus = @convention(c) (UnsafeMutablePointer<ProcessSerialNumber>, UnsafeMutablePointer<UInt8>) -> OSStatus
    private typealias ProcessPID = @convention(c) (UnsafePointer<ProcessSerialNumber>, UnsafeMutablePointer<pid_t>) -> OSStatus

    private static func find<T>(_ name: String, _: T.Type) -> T? {
        dlsym(UnsafeMutableRawPointer(bitPattern: -2), name).map { unsafeBitCast($0, to: T.self) }
    }

    private static let keyFocus = find("SLPSGetKeyFocusProcess", GetKeyFocus.self)
    private static let processPID = find("GetProcessPID", ProcessPID.self)

    /// The process with the keyboard, or nil when the window server can't say.
    static var pid: pid_t? {
        guard let keyFocus, let processPID else { return nil }
        var psn = ProcessSerialNumber()
        var front: UInt8 = 0
        guard keyFocus(&psn, &front) == noErr else { return nil }
        var pid: pid_t = 0
        guard processPID(&psn, &pid) == noErr, pid > 0 else { return nil }
        return pid
    }

    /// Who a press is for, now.
    static var owner: KeyFocus.Owner {
        KeyFocus.owner(keyFocus: pid, front: NSWorkspace.shared.frontmostApplication?.processIdentifier,
                       own: ProcessInfo.processInfo.processIdentifier)
    }

    /// Hands the press of `shortcut` to process `pid`: its key down and up,
    /// with the shortcut's modifiers, straight to that process, so no hot key
    /// (betterlink's own included) takes it on the way.
    static func handOn(_ shortcut: Shortcut, to pid: pid_t) {
        let source = CGEventSource(stateID: .hidSystemState)
        var flags: CGEventFlags = []
        if shortcut.modifiers & Shortcut.command != 0 { flags.insert(.maskCommand) }
        if shortcut.modifiers & Shortcut.shift != 0 { flags.insert(.maskShift) }
        if shortcut.modifiers & Shortcut.option != 0 { flags.insert(.maskAlternate) }
        if shortcut.modifiers & Shortcut.control != 0 { flags.insert(.maskControl) }
        for down in [true, false] {
            guard let e = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(shortcut.keyCode), keyDown: down) else { continue }
            e.flags = flags
            e.postToPid(pid)
        }
    }
}
