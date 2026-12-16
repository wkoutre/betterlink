import Foundation
import Testing
@testable import TabSyncCore

/// The Command Bar's browser actions on the wire (extension 0.6).
struct CommandActTests {
    @Test func anActGoesOutWithWholeNumbersAsIntegers() throws {
        let c = Command.act("zoom", ["tabId": 12, "by": 0.1, "reset": false, "types": ["cache"]])
        let json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(c)) as! [String: Any]
        #expect(json["op"] as? String == "act" && json["action"] as? String == "zoom")
        let args = json["args"] as! [String: Any]
        #expect(args["tabId"] as? Int == 12)
        #expect(String(data: try JSONEncoder().encode(JSONValue.number(12)), encoding: .utf8) == "12")
        #expect(args["by"] as? Double == 0.1)
    }

    @Test func theHelloSaysWhichActsRunAndTheAckCarriesTheResult() throws {
        let hello = try JSONDecoder().decode(Inbound.self, from: Data(#"{"type":"hello","ops":["open","act"],"acts":["pin","zoom"]}"#.utf8))
        var s = BrowserSession(socketPath: "/x")
        s.greet(hello)
        #expect(s.can(act: "pin") && !s.can(act: "site"))
        // An older copy (no act op) offers none, whatever it says.
        s.greet(try JSONDecoder().decode(Inbound.self, from: Data(#"{"type":"hello","ops":["open"],"acts":["pin"]}"#.utf8)))
        #expect(s.acts.isEmpty)
        let ack = try JSONDecoder().decode(Inbound.self, from: Data(#"{"type":"ack","id":"1","ok":true,"result":{"percent":110,"list":[{"a":null}]}}"#.utf8))
        #expect(ack.result?["percent"]?.int == 110)
        #expect(ack.result?["list"]?.array.first?["a"] == .null)
    }

    /// Every action the app's Command Bar asks for is one the extension runs
    /// (acts.js NEEDS), and the other way round.
    @Test func theAppAndTheExtensionNameTheSameActs() throws {
        let here = URL(fileURLWithPath: #filePath)
        let acts = here.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("browser-extension/acts.js")
        let source = try String(contentsOf: acts, encoding: .utf8)
        let block = try #require(source.components(separatedBy: "const NEEDS = {").dropFirst().first?.components(separatedBy: "};").first)
        let names = block.split(separator: "\n").compactMap { line -> String? in
            let t = line.trimmingCharacters(in: .whitespaces)
            guard let colon = t.firstIndex(of: ":"), !t.hasPrefix("//") else { return nil }
            return String(t[..<colon])
        }
        let used = ["back", "bookmark", "closeWindow", "deleteData", "discardBackground", "downloads", "extensions", "find",
                    "flipPrivacy", "forward", "hardReload", "newWindow", "pin", "privacy", "readLater", "recent", "resetSite",
                    "restoreClosed", "search", "setExtension", "setSite", "site", "windowState", "zoom"]
        #expect(Set(names) == Set(used))
    }
}
