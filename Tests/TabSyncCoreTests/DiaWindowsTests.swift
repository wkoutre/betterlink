import Testing
@testable import TabSyncCore

struct DiaWindowsTests {
    /// What the script prints, read by window id.
    @Test func whatTheScriptPrintsIsReadByWindow() throws {
        let out = "7E7711A3-0D16\t1\tCloset AI\thttps://my.1password.com/\tCloset AI\u{1F}Primary\u{1F}UTILITY\t1Password\n"
            + "507C4634-AAAA\t2\tPrimary\t\tCloset AI\u{1F}Primary\t\n"
        let shown = try #require(DiaWindows.parse(out))
        #expect(shown["7E7711A3-0D16"] == .init(name: "Closet AI", index: 1, names: ["Closet AI", "Primary", "UTILITY"],
                                                tabTitle: "1Password", tabURL: "https://my.1password.com/"))
        #expect(shown["507C4634-AAAA"] == .init(name: "Primary", index: 2, names: ["Closet AI", "Primary"]), "no active tab to read")
        #expect(DiaWindows.parse("") == [:], "Dia not running, or no window")
    }

    /// Read mid-switch, a name with another Space's index (seen twice on
    /// MAC-MINI-16: "Primary" with index 1, Closet AI's) is no answer: read again.
    @Test func aLineThatDoesNotHoldTogetherIsReadAgain() {
        #expect(DiaWindows.parse("W\t1\tPrimary\t\tCloset AI\u{1F}Primary\t\n") == nil)
        #expect(DiaWindows.parse("W\t3\tPrimary\t\tCloset AI\u{1F}Primary\t\n") == nil, "an index past the list")
        #expect(DiaWindows.parse("W\tx\tPrimary\t\tPrimary\t\n") == nil)
        #expect(DiaWindows.parse("W\t1\tPrimary\t\tPrimary\n") == nil, "a cut line")
    }

    /// A Space whose name holds ": " or a tab-like character still reads whole.
    @Test func aSpaceNameWithAColonReadsWhole() throws {
        let shown = try #require(DiaWindows.parse("W\t2\tWork: Home\thttps://a.example/\tPrimary\u{1F}Work: Home\tQ3\tplan\n"))
        #expect(shown["W"]?.name == "Work: Home")
        #expect(shown["W"]?.tabTitle == "Q3\tplan", "a tab title holding a tab reads whole: it is the last field")
    }

    /// Inside Dia's tell block, `tab` is Dia's tab class: the script printed
    /// the word "tab" between fields, and every read failed (MAC-MINI-16).
    @Test func theScriptSeparatesFieldsWithCharactersMadeOutsideDia() throws {
        let tell = try #require(DiaWindows.script.range(of: "tell application id"))
        let inside = DiaWindows.script[tell.lowerBound...]
        for word in ["& tab", "tab &", "& linefeed", "& return"] {
            #expect(!inside.contains(word), "\(word) inside Dia's tell block")
        }
        #expect(DiaWindows.script[..<tell.lowerBound].contains("character id 9"))
    }

    @Test func theWindowIdIsInItsAccessibilityIdentifier() {
        #expect(DiaWindows.windowID(axIdentifier: "bigBrowserWindow_7E7711A3-0D16-4400-907C-B233CB048514") == "7E7711A3-0D16-4400-907C-B233CB048514")
        #expect(DiaWindows.windowID(axIdentifier: "bigBrowserWindow_") == nil)
        #expect(DiaWindows.windowID(axIdentifier: "AXWindow") == nil)
        #expect(DiaWindows.windowID(axIdentifier: nil) == nil)
    }

    /// The title a window is paired by names the Space Dia says it shows,
    /// whatever its stale title says (stuck on "Primary" after a switch).
    @Test func thePairingTitleNamesTheSpaceDiaSays() {
        let spaces = ["Closet AI", "Primary", "Work: Home"]
        #expect(DiaWindows.title("Primary: Sign up", showing: "Closet AI", spaces: spaces) == "Closet AI: Sign up")
        #expect(DiaWindows.title("Closet AI: Sign up", showing: "Closet AI", spaces: spaces) == "Closet AI: Sign up")
        #expect(DiaWindows.title("Work: Home: Inbox", showing: "Primary", spaces: spaces) == "Primary: Inbox", "the longest Space name it starts with")
        #expect(DiaWindows.title("Other: Inbox", showing: "Primary", spaces: spaces) == "Primary: Inbox")
        #expect(DiaWindows.title("Inbox", showing: "Primary", spaces: spaces) == "Primary: Inbox")
        // A stale title is stale in its tab too: Dia's active tab title takes its place.
        #expect(DiaWindows.title("Primary: Sign up", showing: "Closet AI", spaces: spaces, tab: "1Password") == "Closet AI: 1Password")
        // A current one stays as Accessibility has it, the freshest word on a retitled tab.
        #expect(DiaWindows.title("Primary: Sign up for…", showing: "Primary", spaces: spaces, tab: "Sign up") == "Primary: Sign up for…")
        // Then the Space it names is Dia's, even one whose name holds ": ".
        #expect(WindowPairing.titleProfile(DiaWindows.title("Primary: Inbox", showing: "Work: Home", spaces: spaces), app: "Dia",
                                           names: spaces) == "Work: Home")
    }
}
