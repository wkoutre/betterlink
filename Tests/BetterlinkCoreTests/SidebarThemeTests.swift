import Foundation
import Testing
@testable import BetterlinkCore

/// A Sidebar Profile's theme: what it draws, how sidebar.json keeps it, how
/// sync carries it, and the command that sets it.
struct SidebarThemeTests {
    static let profileID = UUID(uuidString: "00000000-0000-0000-0000-0000000000BB")!
    let colors: [UInt32] = [0xB71C1C, 0x2F1B0C, 0x6D1212, 0xFF8000, 0xFFE082, 0x1565C0, 0x00C853, 0xFFFFFF, 0x000000, 0x808080, 0xE91E63]

    // MARK: Readable at any opacity

    @Test func solidIsExactlyThePaletteFromBefore() {
        for c in colors {
            let p = SidebarPalette(profileColor: c, opacity: 1)
            #expect(p.opacity == 1)
            #expect(p == SidebarPalette(profileColor: c))
        }
        #expect(SidebarPalette(profileColor: 0x2F1B0C).background.hex == 0x2F1B0C)
    }

    /// Whatever opacity is asked for, every text level reads over a white
    /// and a black window behind, and over any grey between them.
    @Test func everyTextLevelReadsOverAnythingBehind() {
        for c in colors {
            for asked in stride(from: 0.0, through: 1.0, by: 0.05) {
                let p = SidebarPalette(profileColor: c, opacity: asked)
                #expect(p.opacity >= asked - 0.0001)
                for grey in stride(from: 0.0, through: 1.0, by: 0.05) {
                    let behind = SidebarPalette.blend(p.background, p.opacity, over: .init(grey, grey, grey))
                    for level in [1.0, SidebarPalette.secondaryOpacity, SidebarPalette.tertiaryOpacity] {
                        let ratio = SidebarPalette.contrast(p.level(level), behind)
                        #expect(ratio >= SidebarPalette.minimumContrast, "\(String(c, radix: 16)) at \(asked) over \(grey): \(ratio)")
                    }
                }
            }
        }
    }

    @Test func tooLowAnOpacityIsRaisedToTheLowestThatReads() {
        for c in colors {
            let lowest = SidebarPalette.lowestOpacity(profileColor: c)
            #expect(lowest > 0 && lowest < 1)
            #expect(SidebarPalette(profileColor: c, opacity: 0).opacity == lowest)
            #expect(SidebarPalette(profileColor: c, opacity: lowest).opacity == lowest)
            // Anything above it is kept as asked.
            let above = min(1, lowest + 0.1)
            #expect(abs(SidebarPalette(profileColor: c, opacity: above).opacity - above) < 0.0001)
        }
    }

    /// Blurred, what is behind is the system's material, which never gets as
    /// light or as dark as a bare window: the text must read over its whole
    /// range, and the color can stay brighter than when nothing is blurred.
    @Test func blurredTextReadsOverTheMaterialAndKeepsMoreColor() {
        for c in colors {
            for asked in stride(from: 0.0, through: 1.0, by: 0.05) {
                let p = SidebarPalette(profileColor: c, opacity: asked, blurred: true)
                let range = SidebarPalette.Backdrop.material(dark: p.wantsDarkScheme)
                for t in stride(from: 0.0, through: 1.0, by: 0.1) {
                    let behind = SidebarPalette.blend(range.lightest, t, over: range.darkest)
                    let shown = SidebarPalette.blend(p.background, p.opacity, over: behind)
                    for level in [1.0, SidebarPalette.secondaryOpacity, SidebarPalette.tertiaryOpacity] {
                        let ratio = SidebarPalette.contrast(p.level(level), shown)
                        #expect(ratio >= SidebarPalette.minimumContrast, "\(String(c, radix: 16)) at \(asked): \(ratio)")
                    }
                }
            }
            #expect(SidebarPalette.lowestOpacity(profileColor: c, blurred: true) <= SidebarPalette.lowestOpacity(profileColor: c))
        }
        // The blue Nick's test used: at 85% it stays blue, not navy, when blurred.
        let blurred = SidebarPalette(profileColor: 0x3366CC, opacity: 0.85, blurred: true)
        let clear = SidebarPalette(profileColor: 0x3366CC, opacity: 0.85)
        #expect(SidebarPalette.luminance(blurred.background) > 2 * SidebarPalette.luminance(clear.background))
        #expect(blurred.opacity == 0.85)
    }

    /// The material's range is widened toward black and white for other macOS versions.
    @Test func theMaterialRangeHasAMargin() {
        for dark in [true, false] {
            let measured = dark ? SidebarPalette.Backdrop.darkMaterial : SidebarPalette.Backdrop.lightMaterial
            let used = SidebarPalette.Backdrop.material(dark: dark)
            #expect(SidebarPalette.luminance(used.lightest) > SidebarPalette.luminance(measured.lightest))
            #expect(SidebarPalette.luminance(used.darkest) < SidebarPalette.luminance(measured.darkest))
        }
    }

    @Test func seeingThroughKeepsTheHueAndDarkensOnlyAsFarAsNeeded() {
        let solid = SidebarPalette(profileColor: 0x1565C0), clear = SidebarPalette(profileColor: 0x1565C0, opacity: 0.9)
        let (h0, _, l0) = SidebarPalette.hsl(solid.background), (h1, _, l1) = SidebarPalette.hsl(clear.background)
        #expect(abs(h0 - h1) < 0.01)
        #expect(l1 < l0)
    }

    // MARK: What it draws

    @Test func theDefaultIsTheBrowserProfilesColorSolid() {
        let t = SidebarTheme.standard
        #expect(t.style(browserColor: 0x2F1B0C) == SidebarStyle(palette: SidebarPalette(profileColor: 0x2F1B0C), blur: true))
        // A browser profile with no color: the system's material, as before.
        #expect(t.style(browserColor: nil) == .standard)
    }

    @Test func aCustomColorWinsAndNoneKeepsTheMaterial() {
        let custom = SidebarTheme(color: .custom(0x1565C0), opacity: 0.9, blur: false)
        let s = custom.style(browserColor: 0x2F1B0C)
        #expect(s.palette == SidebarPalette(profileColor: 0x1565C0, opacity: 0.9))
        // Blurred, the palette counts the material in.
        #expect(SidebarTheme(color: .custom(0x1565C0), opacity: 0.9, blur: true).style(browserColor: nil).palette
            == SidebarPalette(profileColor: 0x1565C0, opacity: 0.9, blurred: true))
        #expect(!s.blur)
        // No color: nothing would be behind the text without the material.
        #expect(SidebarTheme(color: .none, opacity: 0.5, blur: false).style(browserColor: 0x2F1B0C) == .standard)
    }

    // MARK: Words

    @Test func colorsAreReadAsWordsAndHex() {
        #expect(SidebarTheme.color("browser") == .browser)
        #expect(SidebarTheme.color("None") == SidebarTheme.ColorChoice.none)
        #expect(SidebarTheme.color("#3366cc") == .custom(0x3366CC))
        #expect(SidebarTheme.color("3366CC") == .custom(0x3366CC))
        #expect(SidebarTheme.color("#36c") == .custom(0x3366CC))
        // A swatch by name is kept as its color, so an older betterlink reads it.
        #expect(SidebarTheme.color("Blue") == .custom(0x1A73E8))
        for (name, hex) in SidebarTheme.swatches {
            #expect(SidebarTheme.color(name) == .custom(hex))
            #expect(SidebarTheme.swatchName(hex) == name)
            #expect(SidebarTheme(color: .custom(hex)).colorWord == SidebarTheme.hex(hex))
        }
        #expect(SidebarTheme.swatches.count == 9)
        #expect(SidebarTheme.swatchName(0x123456) == nil)
        for bad in ["", "bleu", "#12345", "#GGGGGG", "#1234567"] { #expect(SidebarTheme.color(bad) == nil, "\(bad)") }
    }

    @Test func theLowestOpacityFollowsTheColorShown() {
        // No color: the material alone, nothing to lower.
        #expect(SidebarTheme(color: .none).lowestOpacity(browserColor: 0x1565C0) == 1)
        #expect(SidebarTheme(color: .browser).lowestOpacity(browserColor: nil) == 1)
        #expect(SidebarTheme(color: .browser, blur: false).lowestOpacity(browserColor: 0x1565C0)
            == SidebarPalette.lowestOpacity(profileColor: 0x1565C0, blurred: false))
        #expect(SidebarTheme(color: .custom(0xD93025), blur: true).lowestOpacity(browserColor: 0x1565C0)
            == SidebarPalette.lowestOpacity(profileColor: 0xD93025, blurred: true))
    }

    @Test func theSyncLineRoundTrips() {
        for t in [SidebarTheme.standard, SidebarTheme(color: .custom(0xABCDEF), opacity: 0.85, blur: false),
                  SidebarTheme(color: .none, opacity: 0.5, blur: true)] {
            #expect(SidebarTheme(syncString: t.syncString) == t, "\(t.syncString)")
        }
        // A line from a newer betterlink keeps what it can read.
        #expect(SidebarTheme(syncString: "gradient 0.7 clear extra") == SidebarTheme(opacity: 0.7, blur: false))
    }

    // MARK: sidebar.json

    @Test func aFileFromBeforeThemesReadsAndWritesTheSame() throws {
        let old = #"{"version":1,"profiles":[{"id":"\#(Self.profileID.uuidString)","name":"Primary","browserProfiles":[],"favorites":[],"items":[]}]}"#
        let lib = try JSONDecoder().decode(SidebarLibrary.self, from: Data(old.utf8))
        #expect(lib.profiles[0].theme == nil)
        #expect(lib.profiles[0].look == .standard)
        #expect(!String(decoding: try JSONEncoder().encode(lib), as: UTF8.self).contains("theme"))
    }

    @Test func themesRoundTripThroughSidebarJSON() throws {
        var p = SidebarProfile(id: Self.profileID, name: "Primary")
        p.look = SidebarTheme(color: .custom(0x123456), opacity: 0.8, blur: false)
        let lib = SidebarLibrary(profiles: [p])
        let back = try JSONDecoder().decode(SidebarLibrary.self, from: JSONEncoder().encode(lib))
        #expect(back == lib)
        // An unknown color word from a newer betterlink falls back to the browser's.
        let json = #"{"version":1,"profiles":[{"id":"\#(Self.profileID.uuidString)","name":"P","browserProfiles":[],"favorites":[],"items":[],"theme":{"color":"gradient","opacity":0.9,"blur":false}}]}"#
        let read = try JSONDecoder().decode(SidebarLibrary.self, from: Data(json.utf8))
        #expect(read.profiles[0].theme == SidebarTheme(color: .browser, opacity: 0.9, blur: false))
    }

    // MARK: Sync

    struct Mac {
        var clock: HLCClock
        var state = SyncState()
        var library: SidebarLibrary
        var selection = SyncSelection(global: false, profiles: [SidebarThemeTests.profileID: .init()])

        init(_ device: String) {
            clock = HLCClock(device: device)
            library = SidebarLibrary(profiles: [SidebarProfile(id: SidebarThemeTests.profileID, name: "Primary")])
        }

        mutating func record(now: Int64) {
            let local = SyncModel.project(rules: RuleStore.Contents(), library: library, selection: selection,
                                          identity: { ProfileIdentity(name: $0.directory, account: nil) }, state: state)
            state.record(local, scope: SyncModel.scope(selection, state: state), clock: &clock, now: now)
        }

        mutating func read(_ other: SyncState, now: Int64) {
            state = state.merged(with: other)
            if let m = state.maxStamp { clock.observe(m) }
            library = SyncModel.materialize(state, rules: RuleStore.Contents(), library: library, selection: selection,
                                            resolve: { _, d, _ in d }).library
            record(now: now)
        }

        mutating func set(_ t: SidebarTheme) { library.update(SidebarThemeTests.profileID) { $0.look = t } }
        var theme: SidebarTheme? { library.profiles.first?.theme }
    }

    @Test func aThemeSetOnOneMacArrivesOnTheOtherAndSoDoesAReset() {
        var a = Mac("A"), b = Mac("B")
        a.record(now: 1_000); b.read(a.state, now: 1_001); a.read(b.state, now: 1_002)
        #expect(b.theme == nil)
        let blue = SidebarTheme(color: .custom(0x1565C0), opacity: 0.9, blur: false)
        a.set(blue); a.record(now: 2_000)
        b.read(a.state, now: 2_001)
        #expect(b.theme == blue)
        b.set(.standard); b.record(now: 3_000)
        a.read(b.state, now: 3_001)
        #expect(a.library.profiles[0].look == .standard)
        #expect(a.state == b.state)
    }

    @Test func aProfileWithNoThemeSendsNoField() {
        var a = Mac("A")
        a.record(now: 1_000)
        #expect(a.state.entities[SyncModel.profileID(Self.profileID)]?[SyncModel.themeField] == nil)
    }

    /// The usual upgrade order: a Mac on an old build adopts another Mac's
    /// state whole, theme included, but writes sidebar.json without it. Once
    /// updated it has no theme locally; that must not undo the other's.
    @Test func aMacUpdatedAfterAThemeWasSetDoesNotUndoIt() {
        var a = Mac("A"), b = Mac("B")
        a.record(now: 1_000); b.read(a.state, now: 1_001); a.read(b.state, now: 1_002)
        let blue = SidebarTheme(color: .custom(0x1565C0))
        a.set(blue); a.record(now: 2_000)
        b.state = b.state.merged(with: a.state)
        if let m = b.state.maxStamp { b.clock.observe(m) }
        b.record(now: 3_000)
        a.read(b.state, now: 3_001)
        #expect(a.theme == blue)
        b.read(a.state, now: 3_002)
        #expect(b.theme == blue)
    }

    @Test func withoutAppearanceTheThemeStaysOnThisMac() {
        var a = Mac("A"), b = Mac("B")
        a.selection.profiles[Self.profileID] = .init(appearance: false)
        a.set(SidebarTheme(color: .none)); a.record(now: 1_000)
        b.read(a.state, now: 1_001)
        #expect(b.theme == nil)
    }

    // MARK: The command

    func folder() throws -> SettingsFolder {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("bl-theme-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        return SettingsFolder(directory: d)
    }

    func call(_ input: [String: Any], in f: SettingsFolder) -> AgentResponse {
        Agent.run("sidebar.profiles.theme", input: input, env: AgentEnvironment(folder: f, installed: []))
    }

    @Test func theCommandChangesOnlyWhatIsGiven() throws {
        let f = try folder()
        _ = Agent.run("sidebar.list", input: [:], env: AgentEnvironment(folder: f, installed: []))
        #expect(call(["profile": "Primary", "color": "#1565C0"], in: f).ok)
        #expect(call(["profile": "Primary", "blur": false], in: f).ok)
        var t = try SidebarStore(folder: f).load().profiles[0].look
        #expect(t == SidebarTheme(color: .custom(0x1565C0), opacity: 1, blur: false))
        let r = call(["profile": "Primary", "opacity": 90], in: f)
        #expect(r.ok)
        let theme = try #require((r.data as? [String: Any])?["theme"] as? [String: Any])
        #expect(theme["opacity"] as? Int == 90)
        #expect(theme["color"] as? String == "#1565C0")
        t = try SidebarStore(folder: f).load().profiles[0].look
        #expect(abs(t.opacity - 0.9) < 0.0001)
        #expect(call(["profile": "Primary", "reset": true], in: f).ok)
        #expect(try SidebarStore(folder: f).load().profiles[0].look == .standard)
    }

    @Test func tooLowAnOpacityIsRaisedAndSaid() throws {
        let f = try folder()
        let r = call(["color": "#1565C0", "opacity": 10], in: f)
        #expect(r.ok)
        let data = try #require(r.data as? [String: Any])
        #expect((data["note"] as? String)?.contains("too low") == true)
        let saved = try SidebarStore(folder: f).load().profiles[0].look.opacity
        // Blur is on by default, so the floor is the blurred one.
        #expect(abs(saved - SidebarPalette.lowestOpacity(profileColor: 0x1565C0, blurred: true)) < 0.0001)
    }

    @Test func aSwatchIsSavedAsItsColor() throws {
        let f = try folder()
        #expect(call(["color": "purple"], in: f).ok)
        #expect(try SidebarStore(folder: f).load().profiles[0].look.color == .custom(0x9334E6))
    }

    @Test func badInputIsRefused() throws {
        let f = try folder()
        #expect(call([:], in: f).error?.contains("Give color") == true)
        #expect(call(["color": "bleu"], in: f).error?.contains("color must be") == true)
        #expect(call(["opacity": 150], in: f).error?.contains("0 to 100") == true)
        #expect(call(["opacity": true], in: f).error?.contains("0 to 100") == true)
        #expect(call(["reset": true, "blur": false], in: f).error?.contains("reset alone") == true)
    }

    /// A new color, or the blur going, can need more opacity than the old one did.
    @Test func aChangeThatNeedsMoreOpacityRaisesIt() throws {
        let f = try folder()
        #expect(call(["profile": "Primary", "color": "#1565C0", "opacity": 0], in: f).ok)
        func look() throws -> SidebarTheme { try SidebarStore(folder: f).load().profiles[0].look }
        for input: [String: Any] in [["color": "#808080"], ["color": "#FFFF00"], ["blur": false], ["color": "#1565C0"], ["blur": true]] {
            let was = try look().opacity
            let r = call(input.merging(["profile": "Primary"]) { a, _ in a }, in: f)
            #expect(r.ok)
            let t = try look()
            guard case .custom(let c) = t.color else { Issue.record("no color"); return }
            #expect(t.opacity >= SidebarPalette.lowestOpacity(profileColor: c, blurred: t.blur), "\(input)")
            #expect(((r.data as? [String: Any])?["note"] != nil) == (t.opacity > was), "\(input)")
        }
    }
}
