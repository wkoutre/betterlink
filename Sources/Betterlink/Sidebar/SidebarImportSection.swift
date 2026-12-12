import AppKit
import BetterlinkCore
import SwiftUI
import UniformTypeIdentifiers

/// Brings in what someone already built elsewhere: Arc's sidebar (each Space
/// becomes a Sidebar Profile), a browser's bookmarks, or a bookmarks.html
/// file. Everything is read from files on this Mac (SidebarImport).
struct SidebarImportSection: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject private var lib = SidebarLibraryModel.shared
    /// The Sidebar Profile bookmarks go into; nil is the first one.
    @State private var into: UUID?
    @State private var result: String?
    @State private var failed = false
    @State private var sources: [BookmarkSource] = []
    /// Spaces imported before: asks whether to refill what that import made.
    @State private var again: ArcAgain?
    /// Browser profiles named like the imported Spaces: asks once to show them there.
    @State private var links: [SuggestedLink] = []

    struct ArcAgain {
        var spaces: [ImportedSidebar]
        var names: [String]
    }

    struct SuggestedLink {
        var profile: UUID
        var ref: ProfileRef
        /// "Work in Google Chrome": the browser profile has the same name.
        var label: String
    }

    /// A browser profile's Bookmarks file.
    struct BookmarkSource: Identifiable, Equatable {
        var browser: String
        var profile: String
        var file: URL
        var id: String { file.path }
        var label: String { "\(browser) · \(profile)" }
    }

    private static var support: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
    }
    private static var arcFile: URL { support.appendingPathComponent("Arc/StorableSidebar.json") }

    private var target: SidebarProfile? {
        lib.library.profiles.first { $0.id == into } ?? lib.library.profiles.first
    }

    var body: some View {
        DSSection {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Arc")
                    Text("Each Space becomes a Sidebar Profile with its Favorites, pinned tabs, folders and color, and its Today tabs in a closed folder. macOS asks once whether betterlink may read Arc's data.")
                        .font(DS.TextStyle.caption).foregroundStyle(DS.Palette.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Button("Import from Arc") { importArc(Self.arcFile) }
                    .disabled(!FileManager.default.fileExists(atPath: Self.arcFile.path))
                    .help(FileManager.default.fileExists(atPath: Self.arcFile.path) ? "Reads Arc's sidebar file on this Mac" : "Arc's sidebar file isn't on this Mac. Import Bookmarks › From a File… takes the Arc Data Export.md Arc exports.")
            }
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Bookmarks")
                    Text("Added as one closed folder in \u{201C}\(target?.name ?? "the sidebar")\u{201D}.")
                        .font(DS.TextStyle.caption).foregroundStyle(DS.Palette.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                if lib.library.profiles.count > 1 {
                    Picker("Into", selection: Binding(get: { target?.id }, set: { into = $0 })) {
                        ForEach(lib.library.profiles) { Text($0.name).tag(Optional($0.id)) }
                    }
                    .labelsHidden()
                    .fixedSize()
                    .accessibilityLabel("Sidebar Profile to import bookmarks into")
                }
                Menu("Import Bookmarks") {
                    ForEach(sources) { src in
                        Button(src.label) { importBookmarks(src.file, named: "\(src.browser) Bookmarks") }
                    }
                    if !sources.isEmpty { Divider() }
                    Button("From a File…") { chooseFile() }
                }
                .fixedSize()
            }
            if let result {
                Text(result)
                    .font(DS.TextStyle.caption)
                    .foregroundStyle(failed ? DS.Palette.danger : DS.Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } header: {
            Text("Import")
        } footer: {
            Text("Reads files on this Mac; nothing is downloaded. From a File… takes the bookmarks.html any browser exports, or Arc's StorableSidebar.json or Arc Data Export.md, each Space as a Sidebar Profile.")
                .font(DS.TextStyle.caption).foregroundStyle(DS.Palette.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .confirmationDialog(again.map { $0.names.count == 1 ? "You imported \u{201C}\($0.names[0])\u{201D} from Arc before."
                                                            : "You imported \($0.names.count) of these Spaces from Arc before." } ?? "",
                            isPresented: Binding(get: { again != nil }, set: { if !$0 { again = nil } }), presenting: again) { a in
            Button("Replace") { finishArc(a.spaces, replacing: true) }
            Button("Add Copies") { finishArc(a.spaces, replacing: false) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("Replace fills those Sidebar Profiles with the Spaces as Arc has them now, keeping their names and browser profiles. Add Copies makes new ones beside them.")
        }
        .confirmationDialog("Show the imported Spaces for the browser profiles with their names?",
                            isPresented: Binding(get: { !links.isEmpty }, set: { if !$0 { links = [] } })) {
            Button("Show Them") { linkSpaces(links) }
            Button("Not Now", role: .cancel) {}
        } message: {
            Text(links.map(\.label).joined(separator: "\n") + "\n\nYou can change this from the \u{2699} at the top of the sidebar.")
        }
        .onAppear { sources = Self.findSources(model.browsers) }
        .onChange(of: model.browsers) { sources = Self.findSources(model.browsers) }
    }

    /// Every installed Chromium browser's profiles that have a Bookmarks file.
    static func findSources(_ browsers: [Browser]) -> [BookmarkSource] {
        browsers.filter { $0.family == .chromium }.flatMap { b -> [BookmarkSource] in
            guard let folder = b.dataFolder else { return [] }
            let root = support.appendingPathComponent(folder)
            guard let state = FileManager.default.contents(atPath: root.appendingPathComponent("Local State").path) else { return [] }
            return ProfileCatalog.parse(localStateJSON: state, browser: b.bundleId).profiles.compactMap { p in
                let file = root.appendingPathComponent(p.directory).appendingPathComponent("Bookmarks")
                guard FileManager.default.fileExists(atPath: file.path) else { return nil }
                return BookmarkSource(browser: b.name, profile: p.name, file: file)
            }
        }
    }

    private func importArc(_ file: URL) {
        do { importArc(try SidebarImport.arc(Self.read(file))) } catch { show(Self.message(error), failed: true) }
    }

    /// Arc's sidebar file, or "Arc Data Export.md" (which has no Space ids,
    /// so it never counts as imported before).
    private func importArc(_ all: [ImportedSidebar]) {
        let spaces = all.filter { !$0.isEmpty }
        guard !spaces.isEmpty else { return show("Arc has no Favorites or pinned tabs to import.", failed: true) }
        let before = lib.library.importedBefore(spaces)
        if before.isEmpty { finishArc(spaces, replacing: false) } else { again = ArcAgain(spaces: spaces, names: before.map(\.name)) }
    }

    private func finishArc(_ spaces: [ImportedSidebar], replacing: Bool) {
        var made: [UUID] = []
        let refilled = replacing ? Set(lib.library.importedBefore(spaces).map(\.id)) : []
        let named = model.catalog.profiles
            .filter { p in model.browsers.contains { $0.bundleId == p.browser } }
            .map { p in (ref: p.ref, name: p.name) }
        // Asked once per Space: a refilled one was offered when it was new.
        // Worked out with the import, before a Sidebar Profile that showed
        // everywhere is linked to every browser profile (keepingShown), as
        // that would leave none to suggest.
        var suggested: [(profile: UUID, ref: ProfileRef)] = []
        lib.change(allowingNewProfiles: true) {
            made = $0.addProfiles(spaces, replacing: replacing)
            suggested = $0.suggestedLinks(for: made.filter { !refilled.contains($0) }, browserProfiles: named)
        }
        if let problem = lib.problem { return show(problem, failed: true) }
        let total = spaces.reduce(0) { $0 + $1.linkCount }
        let notes = spaces.reduce(ImportNotes()) { $0 + $1.notes }
        let fresh = made.filter { !refilled.contains($0) }
        var text = "Imported \(count(total, "link")) from \(count(spaces.count, "Arc Space"))."
        if !refilled.isEmpty { text += " \(count(refilled.count, "Sidebar Profile")) from the earlier import \(refilled.count == 1 ? "was" : "were") refilled." }
        if !fresh.isEmpty { text += " \(fresh.count == 1 ? "1 new Sidebar Profile" : "\(fresh.count) new Sidebar Profiles")." }
        if notes.today > 0 { text += " \(count(notes.today, "Today tab")) went into \u{201C}\(SidebarImport.todayFolder)\u{201D} folders." }
        if notes.splitViews > 0 { text += " \(count(notes.splitViews, "split view")) came over as \(notes.splitViews == 1 ? "its" : "their") tabs." }
        if notes.skipped > 0 { text += " \(count(notes.skipped, "item")) without a web address (easels, notes, files, Arc pages) stayed behind." }
        show(text + " Pick one from the \u{2699} at the top of the sidebar.", failed: false)

        links = suggested.compactMap { s in
            guard let sp = lib.library.profiles.first(where: { $0.id == s.profile }) else { return nil }
            let browser = Browser.known(bundleId: s.ref.browser)?.name ?? s.ref.browser
            return SuggestedLink(profile: s.profile, ref: s.ref, label: "\(sp.name) in \(browser)")
        }
    }

    private func linkSpaces(_ links: [SuggestedLink]) {
        lib.change { l in
            for s in links { l.link(s.ref, to: s.profile) }
        }
        if let problem = lib.problem { show(problem, failed: true) }
    }

    private func importBookmarks(_ file: URL, named name: String) {
        guard let target else { return }
        do {
            let data = try Self.read(file)
            // A Chromium Bookmarks file is JSON; an export is HTML.
            let imported: ImportedSidebar
            if let chromium = try? SidebarImport.chromiumBookmarks(data) {
                imported = chromium
            } else if let text = String(data: data, encoding: .utf8), text.range(of: "<DT>", options: .caseInsensitive) != nil {
                imported = SidebarImport.bookmarksHTML(text)
            } else {
                throw SidebarImportError.notBookmarks
            }
            guard !imported.isEmpty else { return show("No bookmarks with a web address in that file.", failed: true) }
            lib.change(profile: target.id) { $0.add(imported, inFolder: name) }
            if let problem = lib.problem { return show(problem, failed: true) }
            show("Imported \(count(imported.linkCount, "bookmark")) into the folder \u{201C}\(name)\u{201D} in \(target.name).", failed: false)
        } catch {
            show(Self.message(error), failed: true)
        }
    }

    private func chooseFile() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.html, .json, .plainText, .data]
        panel.prompt = "Import"
        panel.message = "Choose a bookmarks.html export, a Browser Profile's Bookmarks file, or Arc's StorableSidebar.json or Arc Data Export.md."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        // Arc's own file is recognized by its contents, so "From a File…" works
        // for a copy of it under any name.
        let data = try? Self.read(url)
        if let data, SidebarImport.isArc(data) { importArc(url) }
        else if let data, let text = String(data: data, encoding: .utf8), SidebarImport.isArcExport(text) { importArc(SidebarImport.arcExport(text)) }
        else { importBookmarks(url, named: "Bookmarks") }
    }

    /// Reads a file up to 64 MB: far more than any sidebar or bookmarks file.
    private static func read(_ file: URL) throws -> Data {
        let size = (try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? Int) ?? 0
        guard size <= 64 << 20 else { throw SidebarImportError.notBookmarks }
        return try Data(contentsOf: file)
    }

    private static func message(_ error: Error) -> String {
        (error as? SidebarImportError)?.description ?? error.localizedDescription
    }

    private func count(_ n: Int, _ noun: String) -> String { "\(n) \(noun)\(n == 1 ? "" : "s")" }

    private func show(_ text: String, failed: Bool) {
        result = text
        self.failed = failed
    }
}
