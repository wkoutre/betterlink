import Foundation

/// Which browser sessions to ask where their windows are, when a window of
/// process `pid` (of the browser named `app`) has come to rest after a move
/// or a resize. Only those that have never said where a window moved
/// (`TabStore.tellsMoves`): Chrome says so the moment it happens, Dia never
/// does, so without asking, the frames the pairing goes by stay where the
/// window was when the browser last sent its list. A window paired by its
/// frame and title then lost its pairing on every tab change, the moment
/// the window's title still showed the tab before (the sidebar blanked), or
/// was never paired at all ("can't see this window's tabs"). Pure, so it is
/// unit tested.
public enum PlaceRefresh {
    public static func sessions(pid: Int, app: String, in sessions: [BrowserSession]) -> [String] {
        WindowPairing.candidates(pid: pid, app: app, in: sessions).filter { $0.store.hasSnapshot && !$0.store.tellsMoves }.map(\.id)
    }
}
