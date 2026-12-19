import ApplicationServices
import BetterlinkCore
import Foundation

/// `Betterlink --permissions`: prints which macOS permissions this copy of the
/// app has, for scripts/check-permissions.sh. It reads no settings, opens no
/// window and never asks for a permission.
///
/// The one mode that has to be started as an app (`open -n … --args
/// --permissions`): macOS answers for the responsible process, so from a
/// shell the answer would be the shell's. That is the opposite of
/// CommandLineGuard, and safe, because it takes no path and prints two facts.
enum PermissionsCommand {
    static func run() -> Int32 {
        guard CommandLineGuard.responsiblePid() == getpid() else {
            FileHandle.standardError.write(Data("Start --permissions with open (scripts/check-permissions.sh): from a shell, macOS answers for the shell.\n".utf8))
            return 2
        }
        let fda = FullDiskAccess.isGranted().map { $0 ? "granted" : "refused" } ?? "unknown"
        print("Full Disk Access: \(fda)")
        print("Accessibility: \(AXIsProcessTrusted() ? "granted" : "refused")")
        return 0
    }
}
