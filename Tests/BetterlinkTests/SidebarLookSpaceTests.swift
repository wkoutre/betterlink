import BetterlinkCore
import Testing
@testable import Betterlink

/// Which Dia Space a window's sidebar is for: Dia's AppleScript answer beats
/// the window's title, which often still names the Space it left (7 of 9
/// switches on MAC-MINI-16, Dia 1.60.1).
@MainActor
struct SidebarLookSpaceTests {
    let primary = SidebarLook.Profile(ref: ProfileRef(browser: "company.thebrowser.dia", directory: "Default"), name: "Primary", color: 0x3366CC)
    let names: [String: Set<String>] = ["company.thebrowser.dia": ["Primary", "UTILITY"]]

    @Test func whatDiaSaysBeatsAStaleTitle() {
        // Switched to Montclair Pod; the title still says Primary.
        let pod = SidebarLook.shown(primary, title: "Primary: Sign up", app: "Dia", entry: nil, browserProfiles: names, diaSpace: "Montclair Pod")
        #expect(pod.ref == primary.ref.space("Montclair Pod"))
        #expect(pod.name == "Montclair Pod" && pod.color == primary.color)
        // Switched back; the title still says Montclair Pod.
        let back = SidebarLook.shown(primary, title: "Montclair Pod: Gmail", app: "Dia", entry: nil, browserProfiles: names, diaSpace: "Primary")
        #expect(back == primary)
        // A Space name with ": " in it is whole.
        let colon = SidebarLook.shown(primary, title: "Primary: x", app: "Dia", entry: nil, browserProfiles: names, diaSpace: "Work: Home")
        #expect(colon.ref.spaceName == "Work: Home")
    }

    @Test func withoutDiasWordTheTitleDecides() {
        let pod = SidebarLook.shown(primary, title: "Montclair Pod: Gmail", app: "Dia", entry: nil, browserProfiles: names)
        #expect(pod.ref.spaceName == "Montclair Pod")
        // Without the profile names, a Space can't be told from a profile.
        #expect(SidebarLook.shown(primary, title: "Primary: x", app: "Dia", entry: nil, browserProfiles: [:], diaSpace: "Montclair Pod") == primary)
    }
}
