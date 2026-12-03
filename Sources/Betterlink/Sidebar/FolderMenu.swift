import AppKit
import BetterlinkCore

/// An icons-only sidebar's folder, clicked (#51): what is in it, as a menu at
/// the pointer. Its links by name; the folders in it as submenus.
@MainActor
enum FolderMenu {
    static func popUp(_ folder: SidebarFolder, open: @escaping (SavedLink) -> Void) {
        let menu = NSMenu()
        let title = NSMenuItem(title: folder.name, action: nil, keyEquivalent: "")
        title.isEnabled = false
        menu.addItem(title)
        add(folder.items, to: menu, open: open)
        menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
    }

    private static func add(_ items: [SidebarItem], to menu: NSMenu, open: @escaping (SavedLink) -> Void) {
        if items.isEmpty {
            let none = NSMenuItem(title: "Empty", action: nil, keyEquivalent: "")
            none.isEnabled = false
            menu.addItem(none)
        }
        for item in items {
            switch item {
            case .link(let l):
                menu.addItem(ClosureItem(title: l.title.isEmpty ? l.url : l.title) { open(l) })
            case .folder(let f):
                let sub = NSMenu(title: f.name)
                add(f.items, to: sub, open: open)
                let entry = NSMenuItem(title: f.name, action: nil, keyEquivalent: "")
                entry.submenu = sub
                menu.addItem(entry)
            }
        }
    }
}
