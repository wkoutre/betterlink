// The app extension Safari starts for each native message from betterlink's
// Tabs extension (browser.runtime.sendNativeMessage). It lives in
// betterlink.app/Contents/PlugIns/betterlink Tabs.appex, sandboxed, and only
// carries the message to the running app (`SafariRelay`) through a socket in
// the app group's container, which the sandbox lets both use.
import Foundation
import SafariServices
import Security
import TabSyncCore

@objc(SafariWebExtensionHandler)
final class SafariWebExtensionHandler: NSObject, NSExtensionRequestHandling {
    func beginRequest(with context: NSExtensionContext) {
        let message = (context.inputItems.first as? NSExtensionItem)?.userInfo?[SFExtensionMessageKey]
        let answer: [String: Any]
        if let path = Self.socketPath {
            answer = SafariRelay.ask(message, at: path)
        } else {
            answer = ["ok": false, "error": "betterlink's Safari extension has no app group (an unsigned build)"]
        }
        let item = NSExtensionItem()
        item.userInfo = [SFExtensionMessageKey: answer]
        context.completeRequest(returningItems: [item], completionHandler: nil)
    }

    /// The relay's socket in the app group's container. The group is the one
    /// this app extension is signed with (scripts/sign.sh writes it).
    static let socketPath: String? = {
        guard let task = SecTaskCreateFromSelf(nil),
              let groups = SecTaskCopyValueForEntitlement(task, "com.apple.security.application-groups" as CFString, nil) as? [String],
              let group = groups.first,
              let dir = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group) else { return nil }
        return dir.appendingPathComponent("tabs.sock").path
    }()
}
