import Foundation
import Testing
@testable import TabSyncCore

struct FirefoxProfileTests {
    let root = URL(fileURLWithPath: "/Users/me/Library/Application Support/Firefox")
    let ini = """
    [Install4F96D1932A9F858E]
    Default=Profiles/abcd.default-release
    Locked=1

    [Profile1]
    Name=Work
    IsRelative=1
    Path=Profiles/wxyz.Work

    [Profile0]
    Name=default-release
    IsRelative=1
    Path=Profiles/abcd.default-release
    Default=1

    [Profile2]
    Name=Elsewhere
    IsRelative=0
    Path=/Volumes/Data/ff-elsewhere

    [General]
    StartWithLastProfile=1
    Version=2
    """

    @Test func theLockedFolderNamesTheProfile() {
        let open = ["/System/Library/Fonts/Helvetica.ttc",
                    root.path + "/Profiles/wxyz.Work/places.sqlite",
                    root.path + "/Profiles/wxyz.Work/.parentlock"]
        #expect(FirefoxProfile.name(openPaths: open, profilesINI: ini, root: root) == "Work")
    }

    @Test func anAbsolutePathCountsToo() {
        #expect(FirefoxProfile.name(openPaths: ["/Volumes/Data/ff-elsewhere/.parentlock"], profilesINI: ini, root: root) == "Elsewhere")
    }

    // A file of another profile open (a backup being read) is no lock.
    @Test func noLockNoName() {
        #expect(FirefoxProfile.name(openPaths: [root.path + "/Profiles/abcd.default-release/places.sqlite"], profilesINI: ini, root: root) == nil)
    }

    // macOS 27 can refuse the read of profiles.ini: the locked folder's own
    // name still names the profile.
    @Test func withoutProfilesINITheFolderNamesTheProfile() {
        let open = [root.path + "/Profiles/z4lg4g16.bltest/.parentlock"]
        #expect(FirefoxProfile.name(openPaths: open, profilesINI: nil, root: root) == "bltest")
        #expect(FirefoxProfile.name(openPaths: [root.path + "/Profiles/ab12cd34.My Work/.parentlock"], profilesINI: ini, root: root) == "My Work")
        // A folder Firefox didn't name: the whole name.
        #expect(FirefoxProfile.name(openPaths: ["/Volumes/Data/ff.test/.parentlock"], profilesINI: nil, root: root) == "ff.test")
        #expect(FirefoxProfile.name(openPaths: [], profilesINI: nil, root: root) == nil)
    }

    @Test func readsOnlyProfileSections() {
        #expect(FirefoxProfile.profiles(ini).map(\.name) == ["Work", "default-release", "Elsewhere"])
        #expect(FirefoxProfile.profiles(ini).map(\.isRelative) == [true, true, false])
    }
}
