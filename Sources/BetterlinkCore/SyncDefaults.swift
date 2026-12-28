import Foundation

/// Where this Mac keeps its Sync settings (the folder, and what syncs), so the
/// app and `betterlink sync` read and write the same keys. Per Mac, in
/// UserDefaults: each Mac picks its own folder path and its own selection.
public enum SyncDefaults {
    /// BETTERLINK_SYNC_DEVICE (tests) gives a copy its own settings, so two
    /// copies on one Mac sync like two Macs.
    public static func key(_ name: String, environment: [String: String] = ProcessInfo.processInfo.environment) -> String {
        environment["BETTERLINK_SYNC_DEVICE"].map { "\($0).\(name)" } ?? name
    }

    /// The sync folder; nil when Sync is off.
    public static func folder(in defaults: UserDefaults) -> URL? {
        defaults.string(forKey: key("sync.folder")).map { URL(fileURLWithPath: $0, isDirectory: true) }
    }

    public static func setFolder(_ folder: URL?, in defaults: UserDefaults) {
        if let folder { defaults.set(folder.path, forKey: key("sync.folder")) }
        else { defaults.removeObject(forKey: key("sync.folder")) }
    }

    /// What syncs. Until chosen: the global settings, and no Sidebar Profile.
    public static func selection(in defaults: UserDefaults) -> SyncSelection {
        defaults.data(forKey: key("sync.selection")).flatMap { try? JSONDecoder().decode(SyncSelection.self, from: $0) }
            ?? SyncSelection(global: true, profiles: [:])
    }

    public static func setSelection(_ selection: SyncSelection, in defaults: UserDefaults) {
        if let data = try? JSONEncoder().encode(selection) { defaults.set(data, forKey: key("sync.selection")) }
    }
}

/// This Mac's id in the sync folder (its device file's name), and which Mac
/// it was made on.
///
/// The id is a preference, and Migration Assistant copies preferences: a Mac
/// set up from another had the same id. The two then wrote one file in turn,
/// each took the other's for its own and never read it, and both said Synced.
/// So the id belongs to the Mac it was made on, and a copy of it on another
/// Mac is replaced: that Mac then joins the sync folder like any new one.
public struct SyncDevice: Equatable, Sendable {
    public var id: String
    /// A fingerprint of the Mac (never its serial number or hardware id).
    /// nil: from a betterlink that didn't note it.
    public var host: String?

    public init(id: String, host: String?) { self.id = id; self.host = host }

    /// The device to sync as on the Mac `host`. A new one when `saved` was
    /// made on another Mac, or when another Mac writes its file in `folder`
    /// (two Macs that shared an id before betterlink noted hosts: the first
    /// to see the other's file changes). `host` nil, when macOS doesn't say:
    /// `saved` as it is.
    public static func current(saved: SyncDevice?, host: String?, folder: SyncFolder?) -> SyncDevice {
        guard let saved else { return SyncDevice(id: UUID().uuidString, host: host) }
        guard let host else { return saved }
        let writer = folder?.read(saved.id)?.host
        if (saved.host ?? host) != host || (writer ?? host) != host { return SyncDevice(id: UUID().uuidString, host: host) }
        return SyncDevice(id: saved.id, host: host)
    }
}

extension SyncDefaults {
    /// Not under `key`: a test copy's device is BETTERLINK_SYNC_DEVICE itself.
    public static func device(in defaults: UserDefaults) -> SyncDevice? {
        defaults.string(forKey: "sync.device").map { SyncDevice(id: $0, host: defaults.string(forKey: "sync.deviceHost")) }
    }

    public static func setDevice(_ device: SyncDevice, in defaults: UserDefaults) {
        defaults.set(device.id, forKey: "sync.device")
        defaults.set(device.host, forKey: "sync.deviceHost")
    }
}
