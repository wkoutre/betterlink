import Foundation

/// Which browser profile a copy of the Tabs extension runs in.
///
/// Every profile runs its own copy of the extension, and each copy keeps a
/// random id in its extension storage (`chrome.storage.local`), which Chromium
/// writes to `<profile folder>/Local Extension Settings/<extension id>/`. The id
/// is found by reading those files: no browser API names the profile.
public enum ProfileLocator {
    /// Seconds after a look before a session's profile is looked for again
    /// (each look reads the profile folders' extension storage and Local
    /// State): one found is read again every 30 s, so a renamed or recolored
    /// profile shows; one not found yet every 5 s for its first minute (the
    /// browser writes the storage a moment after the extension starts), and
    /// after that, when this browser's folder doesn't seem to have it, every
    /// 30 s as well. `lookingFor`: seconds since its first look.
    public static func lookAgain(found: Bool, lookingFor: Double) -> Double {
        found || lookingFor >= 60 ? 30 : 5
    }

    /// The profile folder name (`Default`, `Profile 1`) under `dataFolder` whose
    /// extension storage holds `instance`, or nil.
    public static func directory(instance: String, dataFolder: URL,
                                 extensionId: String = HostRegistration.extensionId) -> String? {
        // The random part: never repeats anything else in the store.
        let random = instance.components(separatedBy: "betterlink-instance-").last ?? instance
        guard !random.isEmpty, let needle = random.data(using: .utf8),
              let profiles = try? FileManager.default.contentsOfDirectory(atPath: dataFolder.path) else { return nil }
        for profile in profiles.sorted() {
            let store = dataFolder.appendingPathComponent(profile)
                .appendingPathComponent("Local Extension Settings").appendingPathComponent(extensionId)
            guard let files = try? FileManager.default.contentsOfDirectory(atPath: store.path) else { continue }
            for f in files where f.hasSuffix(".log") || f.hasSuffix(".ldb") {
                // LevelDB keeps fresh writes uncompressed in .log files. After
                // compaction (.ldb) blocks may be Snappy-compressed, which can
                // fold the "betterlink" prefix into a back-reference to the key,
                // so only the random part of the id is searched for.
                guard let data = FileManager.default.contents(atPath: store.appendingPathComponent(f).path),
                      data.count < 8 << 20 else { continue }
                if data.range(of: needle) != nil { return profile }
            }
        }
        return nil
    }

    /// Whether the copy running `version` in the profile folder `directory`
    /// came from the Chrome Web Store. The browser unpacks a store copy into
    /// `<profile folder>/Extensions/<extension id>/<version>_<n>`; a copy
    /// loaded from a folder runs in that folder and has none.
    public static func isStoreCopy(version: String, directory: String, dataFolder: URL,
                                   extensionId: String = HostRegistration.extensionId) -> Bool {
        let installed = dataFolder.appendingPathComponent(directory)
            .appendingPathComponent("Extensions").appendingPathComponent(extensionId)
        let versions = (try? FileManager.default.contentsOfDirectory(atPath: installed.path)) ?? []
        return versions.contains { $0.hasPrefix(version + "_") }
    }
}
