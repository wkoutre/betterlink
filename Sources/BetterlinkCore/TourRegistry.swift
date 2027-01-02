// Generated from Tour/tour.json by scripts/gen-tour.py. Do not edit.
// Change the steps there and run `make tour`.

// The names the steps use. The app draws each control, reads each status and
// colours each tile with a switch over these, so a name the app doesn't know
// yet stops the build instead of showing an empty step.

/// What a step gives the person to act on: a button, a switch, a small form.
public enum TourControl: String, CaseIterable, Sendable {
    case makeDefaultBrowser
    case browserData
    case fallbackPicker
    case firstRule
    case usageStats
    case editKeys
    case askWhere
    case linkToast
    case showLog
    case menuBarIcon
    case openAtLogin
    case textSize
    case sidebarBrowsers
    case showExtension
    case allowAccessibility
    case showSidebar
    case safariExtension
    case switchToOpenTab
    case tabPreviews
    case newTabsFirst
    case sidebarTheme
    case chooseSyncFolder
    case installCommand
    case installSkill
    case addDefaultApp
    case askDiaAutomation
    case createConfig
    case proLicense
    case automaticUpdates
}

/// What a step shows as done or not yet: a permission, a setting, a connection.
public enum TourProbe: String, CaseIterable, Sendable {
    case defaultBrowser
    case browserData
    case openAtLogin
    case tabsHelper
    case tabsExtension
    case accessibility
    case sidebar
    case safariExtension
    case syncFolder
    case command
    case skill
    case automationDia
    case config
    case proAccess
}

/// What this Mac needs for a step to apply.
public enum TourCondition: String, CaseIterable, Sendable {
    case sidebarBrowser
    case dia
}

/// The colour behind a topic's symbol, by its name in Design/tokens.json.
public enum TourTile: String, CaseIterable, Sendable {
    case tileBlue
    case tileGreen
    case tileCoral
    case tileNeutral
    case tileInk
    case tileTeal
    case tileViolet
}

public enum TourRegistry {
    /// Every topic and step, in the order the tour shows them.
    public static let topics: [TourTopic] = [
        TourTopic(id: "welcome", title: "Welcome",
                  summary: "What betterlink does.",
                  symbol: "arrow.triangle.branch", tile: .tileBlue, tier: .essential, page: nil, steps: [
            TourStep(id: "welcome", revision: 1,
                     title: "Every link, in the right browser and profile",
                     body: "betterlink sits between a click and your browsers. It reads each link you open in any app and sends it to the browser and profile you chose for it. This tour takes about two minutes, and every step can be skipped.",
                     changed: nil, symbol: "arrow.triangle.branch",
                     status: nil, control: nil, requires: nil,
                     cli: nil, cliWhy: nil),
        ]),
        TourTopic(id: "default-browser", title: "Default browser",
                  summary: "Links you click come to betterlink first.",
                  symbol: "globe", tile: .tileGreen, tier: .essential, page: "permissions", steps: [
            TourStep(id: "default-browser", revision: 1,
                     title: "Make betterlink your default browser",
                     body: "macOS sends every link you click to the default browser. Once that is betterlink, it passes each one on to the right profile. macOS asks you to confirm the change.",
                     changed: nil, symbol: "globe",
                     status: .defaultBrowser, control: .makeDefaultBrowser, requires: nil,
                     cli: "betterlink default-browser set", cliWhy: nil),
        ]),
        TourTopic(id: "profiles", title: "Profiles",
                  summary: "The browser profiles links can open in.",
                  symbol: "person.2.fill", tile: .tileCoral, tier: .essential, page: "profiles", steps: [
            TourStep(id: "profiles", revision: 1,
                     title: "Find your browser profiles",
                     body: "betterlink opens links in the profiles your browsers already have, and reads each browser's list by itself. If a browser shows as not allowed, turn on Full Disk Access for betterlink in Privacy Settings, or add its profiles by hand under Profiles.",
                     changed: nil, symbol: "person.2.fill",
                     status: .browserData, control: .browserData, requires: nil,
                     cli: "betterlink profiles import", cliWhy: nil),
        ]),
        TourTopic(id: "fallback", title: "Fallback profile",
                  summary: "Where links that match no rule open.",
                  symbol: "arrow.turn.down.right", tile: .tileBlue, tier: .essential, page: "rules", steps: [
            TourStep(id: "fallback", revision: 1,
                     title: "Choose where everything else opens",
                     body: "Links that match no rule open in one profile, your fallback. Pick the profile you use most. You can change it any time at the bottom of Link Rules.",
                     changed: nil, symbol: "arrow.turn.down.right",
                     status: nil, control: .fallbackPicker, requires: nil,
                     cli: "betterlink fallback set --profile Personal", cliWhy: nil),
        ]),
        TourTopic(id: "link-rules", title: "Link Rules",
                  summary: "Send a site to a profile.",
                  symbol: "arrow.triangle.branch", tile: .tileBlue, tier: .essential, page: "rules", steps: [
            TourStep(id: "link-rules", revision: 2,
                     title: "Send a site to a profile",
                     body: "A Link Rule reads \"Open domains matching example.com in Work\". Rules are checked top to bottom and the first match wins. Add one now, or later under Link Rules, which lists your rules by profile and can test any link.",
                     changed: "Link Rules now lists the profiles that have rules. Click one to see and edit only its rules, with a note wherever a rule for another profile is checked first.", symbol: "arrow.triangle.branch",
                     status: nil, control: .firstRule, requires: nil,
                     cli: "betterlink rules add --kind domain --pattern example.com --profile Work", cliWhy: nil),
        ]),
        TourTopic(id: "usage-stats", title: "Usage stats",
                  summary: "One anonymous note a day, and how to turn it off.",
                  symbol: "chart.bar.xaxis", tile: .tileNeutral, tier: .essential, page: "general", steps: [
            TourStep(id: "usage-stats", revision: 1,
                     title: "Anonymous usage stats, your choice",
                     body: "Once a day betterlink sends one anonymous note: its version, the macOS version, which features are on, and counts rounded into ranges. Never a link, a page title, a profile name or anything about you. It shows what to fix next. Turn it off here, or later on the General page.",
                     changed: nil, symbol: "chart.bar.xaxis",
                     status: nil, control: .usageStats, requires: nil,
                     cli: "betterlink analytics set --enabled off", cliWhy: nil),
        ]),
        TourTopic(id: "modifier-keys", title: "Modifier keys",
                  summary: "Hold keys while you click to pick a profile for one link.",
                  symbol: "command", tile: .tileInk, tier: .more, page: "rules", steps: [
            TourStep(id: "modifier-keys", revision: 1,
                     title: "Hold keys to pick a profile for one click",
                     body: "Hold a combination such as ⌥⌘ while you click a link, and it opens in the profile you gave those keys, whatever the rules say. Keep holding until the browser comes forward.",
                     changed: nil, symbol: "command",
                     status: nil, control: .editKeys, requires: nil,
                     cli: "betterlink keys add --keys option,command --profile Work", cliWhy: nil),
            TourStep(id: "ask-where", revision: 4,
                     title: "Hold keys to choose where a link goes",
                     body: "Pick keys here, then hold them while you click a link in another app, such as Slack or Mail. A small panel lists where the link was going, your other Sidebar Profiles and their folders; a folder saves the link there and opens it. Esc cancels without opening it. Links clicked inside a browser stay in that browser.",
                     changed: "Ask where moved from General to Link Rules, beside the Modifier keys it can't share.", symbol: "command",
                     status: nil, control: .askWhere, requires: nil,
                     cli: "betterlink ask set --keys option,shift", cliWhy: nil),
        ]),
        TourTopic(id: "feedback", title: "See where links go",
                  summary: "A toast for each routed link, and a log of every one.",
                  symbol: "text.bubble.fill", tile: .tileNeutral, tier: .more, page: "general", steps: [
            TourStep(id: "link-toast", revision: 1,
                     title: "A toast says what chose the profile",
                     body: "When held keys, config.ts or a Link Rule picks the profile, a small badge names the profile and what chose it, then fades. Links that open in the fallback show none.",
                     changed: nil, symbol: "text.bubble.fill",
                     status: nil, control: .linkToast, requires: nil,
                     cli: "betterlink toast set --shown on --position top", cliWhy: nil),
            TourStep(id: "log", revision: 1,
                     title: "The Log shows every link, and why",
                     body: "Turn on the Log page to see each link, where it went and what sent it there. The log is kept in memory only and cleared when betterlink quits.",
                     changed: nil, symbol: "text.bubble.fill",
                     status: nil, control: .showLog, requires: nil,
                     cli: "betterlink settings set --showLog on", cliWhy: nil),
        ]),
        TourTopic(id: "background", title: "Always running",
                  summary: "The menu bar icon, and opening at login.",
                  symbol: "menubar.rectangle", tile: .tileNeutral, tier: .more, page: "general", steps: [
            TourStep(id: "menu-bar", revision: 1,
                     title: "betterlink lives in the menu bar",
                     body: "It has no Dock icon, and closing this window keeps it running and routing links. The menu bar icon opens the window and lists recent links. Hide the icon if you like, and open betterlink from Spotlight instead.",
                     changed: nil, symbol: "menubar.rectangle",
                     status: nil, control: .menuBarIcon, requires: nil,
                     cli: "betterlink menu-bar set --shown on", cliWhy: nil),
            TourStep(id: "open-at-login", revision: 2,
                     title: "Open betterlink at login",
                     body: "Start betterlink when you log in, so the first link after a restart opens without a pause and held keys are seen in time. macOS lists it under Login Items.",
                     changed: "Open at login moved from Permissions to General, next to the menu bar icon.", symbol: "menubar.rectangle",
                     status: .openAtLogin, control: .openAtLogin, requires: nil,
                     cli: "betterlink login set --enabled on", cliWhy: nil),
        ]),
        TourTopic(id: "appearance", title: "Text size",
                  summary: "Larger or smaller words in the window and in the sidebar.",
                  symbol: "textformat.size", tile: .tileNeutral, tier: .more, page: "general", steps: [
            TourStep(id: "text-size", revision: 1,
                     title: "Choose how large the words are",
                     body: "Pick a text size, and this window and the sidebar beside your browser change at once. Rows, buttons and icons are drawn to match the words. The choice is kept on this Mac only.",
                     changed: nil, symbol: "textformat.size",
                     status: nil, control: .textSize, requires: nil,
                     cli: "betterlink text-size set --size large", cliWhy: nil),
        ]),
        TourTopic(id: "sidebar", title: "Sidebar",
                  summary: "Favorites, folders and live tabs beside your browser window.",
                  symbol: "sidebar.left", tile: .tileTeal, tier: .more, page: "tabs", steps: [
            TourStep(id: "sidebar", revision: 2,
                     title: "A sidebar for your browser",
                     body: "betterlink can sit beside a Chromium browser or Safari window, Arc style, with Favorites, folders and that window's tabs, in step with the browser both ways. It takes a few short steps to set up. Nothing is installed until you do them.",
                     changed: "The sidebar now works in Safari too, with a Tabs extension that comes with betterlink.", symbol: "sidebar.left",
                     status: nil, control: nil, requires: .sidebarBrowser,
                     cli: nil, cliWhy: nil),
            TourStep(id: "sidebar-helper", revision: 3,
                     title: "Set up the tab helper",
                     body: "For a Chromium browser, Firefox or Zen, Set Up writes one small file where the browser looks for it, so the browser can start betterlink's tab helper, and Uninstall removes it. Do it for each one the sidebar should attach to. Once the Tabs extension is added, the browser's row names each profile it is connected in.",
                     changed: "Firefox and Zen now work with the sidebar: Set Up writes the file they read, and the setup guide installs the Tabs add-on in them.", symbol: "sidebar.left",
                     status: .tabsHelper, control: .sidebarBrowsers, requires: .sidebarBrowser,
                     cli: "betterlink tabs setup --browser \"Google Chrome\"", cliWhy: nil),
            TourStep(id: "sidebar-extension", revision: 6,
                     title: "Add the Tabs extension",
                     body: "The extension tells betterlink about tabs the moment they change, runs Command Bar actions and pictures pages for the tab switcher. Open Extensions Page opens chrome://extensions and the extension's folder in Finder. Turn on Developer mode and drag the folder onto the page, once per browser profile, and leave Developer mode on.",
                     changed: "The extension now pictures each page as it comes to the front, for the tab switcher, in memory only. Firefox asks to allow all websites when it updates.", symbol: "sidebar.left",
                     status: .tabsExtension, control: .showExtension, requires: .sidebarBrowser,
                     cli: "betterlink tabs extension --open \"Google Chrome\"", cliWhy: nil),
            TourStep(id: "sidebar-accessibility", revision: 1,
                     title: "Let betterlink follow your browser windows",
                     body: "The sidebar stays against the browser window as you move and resize it. For that, macOS needs you to allow betterlink under Accessibility. betterlink uses it to follow and resize browser windows and to collapse the browser's own tab strip.",
                     changed: nil, symbol: "sidebar.left",
                     status: .accessibility, control: .allowAccessibility, requires: .sidebarBrowser,
                     cli: nil, cliWhy: "macOS grants Accessibility only in System Settings."),
            TourStep(id: "sidebar-show", revision: 4,
                     title: "Show the sidebar",
                     body: "Turn the sidebar on and every browser window of an attached browser gets its own. The shortcut (⌃⌥S unless you change it) hides or shows the sidebar of the window in front. Drag its edge to resize it, or its top to move the window with it. Two windows that look alike show their tabs once clicked.",
                     changed: "Dragging the top of the sidebar now moves its browser window with it.", symbol: "sidebar.left",
                     status: .sidebar, control: .showSidebar, requires: .sidebarBrowser,
                     cli: "betterlink sidebar settings set --enabled on", cliWhy: nil),
            TourStep(id: "sidebar-library", revision: 7,
                     title: "Favorites, folders and Sidebar Profiles",
                     body: "Drag a tab onto the Favorites or a folder to save it; it keeps its tab, like an Arc pinned tab. Up to 16 Favorites stay put; the rest scrolls. A closed folder shows your tab; Option-click toggles all. Right-click a folder for an icon. The cog picks a Sidebar Profile, or none. Import from Arc or bookmarks on the Sidebar page.",
                     changed: "No window shows a Sidebar Profile until you choose one from the cog, even when you have only one, and each Dia Space can show its own.", symbol: "sidebar.left",
                     status: nil, control: nil, requires: .sidebarBrowser,
                     cli: "betterlink sidebar icon set <folder id> --emoji 📚", cliWhy: nil),
        ]),
        TourTopic(id: "sidebar-safari", title: "Sidebar in Safari",
                  summary: "The sidebar's tabs in Safari, through an extension that comes with betterlink.",
                  symbol: "safari", tile: .tileTeal, tier: .more, page: "tabs", steps: [
            TourStep(id: "sidebar-safari", revision: 1,
                     title: "Turn on the Tabs extension in Safari",
                     body: "Safari's Tabs extension comes with betterlink, and only you can turn it on. Open Safari Settings opens Safari at Extensions: turn on betterlink Tabs, then set it to Always Allow on Every Website, which lets it read each tab's address and title for the sidebar.",
                     changed: nil, symbol: "safari",
                     status: .safariExtension, control: .safariExtension, requires: .sidebarBrowser,
                     cli: "betterlink tabs setup --browser Safari", cliWhy: nil),
        ]),
        TourTopic(id: "sidebar-tabs", title: "Tabs across browsers",
                  summary: "Find any open tab, and move tabs between browser profiles.",
                  symbol: "arrow.left.arrow.right", tile: .tileTeal, tier: .more, page: "tabs", steps: [
            TourStep(id: "sidebar-find", revision: 3,
                     title: "One bar for tabs, pages and actions",
                     body: "Press ⌃⌥F with an attached browser in front, or click the sidebar's magnifying glass, then type. It finds open tabs, saved links, bookmarks, history, browser pages, settings and actions. Return runs the one picked, Tab picks a scope, and Esc goes back. Rows show their shortcuts, if set; change the bar's on the Sidebar page.",
                     changed: "The Command Bar now also finds bookmarks, history, closed tabs and every browser page, runs Traveler's actions, and Tab picks a scope.", symbol: "arrow.left.arrow.right",
                     status: nil, control: nil, requires: .sidebarBrowser,
                     cli: "betterlink bar search mail", cliWhy: nil),
            TourStep(id: "sidebar-open-tab", revision: 1,
                     title: "Links from other apps find their tab",
                     body: "Turn this on and a link from another app whose page is already open in the profile it goes to brings that tab forward instead of opening a second copy. A saved link's tab counts too, even after its page moved on. It needs the Tabs extension in that profile; without it, links open as before.",
                     changed: nil, symbol: "arrow.left.arrow.right",
                     status: nil, control: .switchToOpenTab, requires: .sidebarBrowser,
                     cli: "betterlink sidebar settings set --switchToOpenTab on", cliWhy: nil),
            TourStep(id: "sidebar-send", revision: 1,
                     title: "Send a tab to another profile",
                     body: "Right-click a tab in the sidebar and choose Send to Another Profile to move its page into another browser profile or browser that is open with the Tabs extension. The page opens there, and the tab here closes only once it has.",
                     changed: nil, symbol: "arrow.left.arrow.right",
                     status: nil, control: nil, requires: .sidebarBrowser,
                     cli: "betterlink tabs send --tab 12 --to \"Work (Google Chrome)\"", cliWhy: nil),
            TourStep(id: "sidebar-marks", revision: 1,
                     title: "What your tabs are doing",
                     body: "A tab in the background that changes its title, such as a new message, gets a dot until you go to it. While a tab in the window plays sound, a row at the bottom of the sidebar names it: click it to go there, or the speaker to mute it.",
                     changed: nil, symbol: "arrow.left.arrow.right",
                     status: nil, control: nil, requires: .sidebarBrowser,
                     cli: "betterlink tabs mute --tab 12", cliWhy: nil),
            TourStep(id: "sidebar-select", revision: 2,
                     title: "Act on several rows at once",
                     body: "Hold Command and click rows in the sidebar to pick several, or hold Shift and click to pick every row from the last one clicked to this one. Right-click one of them, or use Actions at the bottom of the sidebar, and what you choose happens to all of them, such as moving them into a new folder. Delete closes their tabs.",
                     changed: "Picking rows now gives the sidebar the keyboard, so Delete closes their tabs.", symbol: "arrow.left.arrow.right",
                     status: nil, control: nil, requires: .sidebarBrowser,
                     cli: "betterlink tabs save 12,34 --folder \"Read later\"", cliWhy: nil),
            TourStep(id: "sidebar-clear", revision: 1,
                     title: "Clear the tabs below",
                     body: "Clear, at the end of the New Tab row, closes the tabs below the divider in one go after asking first. The tab you are on, pinned tabs and your saved links' tabs stay open.",
                     changed: nil, symbol: "arrow.left.arrow.right",
                     status: nil, control: nil, requires: .sidebarBrowser,
                     cli: "betterlink tabs clear --tab 12", cliWhy: nil),
        ]),
        TourTopic(id: "sidebar-drop", title: "Links dropped in",
                  summary: "Save a link from any page or app by dropping it on the sidebar.",
                  symbol: "tray.and.arrow.down", tile: .tileBlue, tier: .more, page: "tabs", steps: [
            TourStep(id: "sidebar-drop-links", revision: 1,
                     title: "Drop in links from pages and apps",
                     body: "Drag a link from a web page, the address bar, Notes or Mail onto the Favorites or a folder to save it there, named by its title or its site. Dropped on the tabs, it opens as a new tab. Only web addresses are taken, never files.",
                     changed: nil, symbol: "tray.and.arrow.down",
                     status: nil, control: nil, requires: .sidebarBrowser,
                     cli: "betterlink sidebar add-link --url https://example.com --to favorites", cliWhy: nil),
            TourStep(id: "sidebar-unsave", revision: 1,
                     title: "Drag a saved row back to the tabs",
                     body: "Drag a Favorite, saved link or folder below New Tab and it is no longer saved. Its tab stays open where you dropped it, and a link with no tab opens one there. Undo at the bottom of the sidebar puts it back.",
                     changed: nil, symbol: "tray.and.arrow.down",
                     status: nil, control: nil, requires: .sidebarBrowser,
                     cli: "betterlink sidebar remove <id>", cliWhy: nil),
        ]),
        TourTopic(id: "sidebar-keys", title: "Sidebar keyboard shortcuts",
                  summary: "Keys for Favorites, saving a tab, clean links and undo.",
                  symbol: "keyboard", tile: .tileTeal, tier: .more, page: "tabs", steps: [
            TourStep(id: "sidebar-favorite-keys", revision: 1,
                     title: "Go to a Favorite from the keyboard",
                     body: "While a browser window with a sidebar is in front, ⌘1 opens its first Favorite or switches to its tab, ⌘2 the second, and so on to ⌘9. These take the keys from the browser only for Favorites that exist, so ⌘5 with three Favorites still picks the fifth tab. Pick other keys, or turn them off, on the Sidebar page.",
                     changed: nil, symbol: "keyboard",
                     status: nil, control: nil, requires: .sidebarBrowser,
                     cli: "betterlink sidebar settings set --favoriteShortcuts ctrl+opt", cliWhy: nil),
            TourStep(id: "sidebar-picked-keys", revision: 2,
                     title: "Shortcuts you pick",
                     body: "Some shortcuts on the Sidebar page are none until you pick one. Add tab to Favorites saves the tab you are on, and Next tab and Previous tab go through the tabs you had in front lately. Any shortcut there may use Command, even ⌘K, and with the browser in front it does the sidebar's job.",
                     changed: "Every sidebar shortcut can now use Command, even keys the browser or every app uses, such as ⌘K or ⌘C. The Sidebar page notes what such a key replaces.", symbol: "keyboard",
                     status: nil, control: nil, requires: .sidebarBrowser,
                     cli: "betterlink sidebar settings set --saveTabShortcut cmd+d --recentBackShortcut ctrl+j", cliWhy: nil),
            TourStep(id: "sidebar-shortcut-notes", revision: 1,
                     title: "A note when a shortcut works",
                     body: "When a sidebar shortcut works, a small note in the sidebar says what it did and which keys you pressed, such as Clean link copied with ⌘C. Turn it off, move it to the bottom, or turn it off for single shortcuts under Shortcut notes on the Sidebar page.",
                     changed: nil, symbol: "keyboard",
                     status: nil, control: nil, requires: .sidebarBrowser,
                     cli: "betterlink sidebar settings set --shortcutToastsPosition bottom --shortcutToastsOff favoriteShortcuts", cliWhy: nil),
            TourStep(id: "sidebar-clean-link", revision: 1,
                     title: "Copy a link without its trackers",
                     body: "Right-click a tab and choose Copy Clean Link, or record a Copy clean link shortcut on the Sidebar page, to copy the tab's address without tracking parts such as utm_source, fbclid or a YouTube si. The rest of the address stays as it was, and a small note says how many it took off.",
                     changed: nil, symbol: "keyboard",
                     status: nil, control: nil, requires: .sidebarBrowser,
                     cli: "betterlink tabs copy-link", cliWhy: nil),
            TourStep(id: "sidebar-undo", revision: 1,
                     title: "Undo what you did in the sidebar",
                     body: "After you pick rows in the sidebar, ⌘Z takes back the last thing done there, such as a move, a removal or tabs closed, and ⇧⌘Z does it again. With the browser in front, ⌃⌥Z and ⌃⌥⇧Z do the same from anywhere, or keys you pick on the Sidebar page.",
                     changed: nil, symbol: "keyboard",
                     status: nil, control: nil, requires: .sidebarBrowser,
                     cli: "betterlink sidebar undo", cliWhy: nil),
        ]),
        TourTopic(id: "sidebar-switch", title: "Switch tabs by keyboard",
                  summary: "See your recent tabs as you switch, or move down the sidebar's list.",
                  symbol: "rectangle.on.rectangle", tile: .tileTeal, tier: .more, page: "tabs", steps: [
            TourStep(id: "sidebar-tab-switcher", revision: 1,
                     title: "See your tabs while you switch",
                     body: "Give Next tab a shortcut such as Control Tab, and Previous tab Control Shift Tab. Hold Control and press Tab to see the window's tabs as cards with a picture of each page, most recent first; each press, or an arrow key, moves one card, and letting go switches to it. With previews off the two step back and forward instead.",
                     changed: nil, symbol: "rectangle.on.rectangle",
                     status: nil, control: .tabPreviews, requires: .sidebarBrowser,
                     cli: "betterlink sidebar settings set --recentForwardShortcut ctrl+tab --recentBackShortcut ctrl+shift+tab --tabPreviews on", cliWhy: nil),
            TourStep(id: "sidebar-order-keys", revision: 2,
                     title: "Move up and down the sidebar's tabs",
                     body: "Tab Above and Tab Below go to the open tab above or below the one you are on, in the sidebar's order rather than the browser's, while a browser window with its sidebar showing is in front. Hidden tabs are skipped and the ends wrap around. They have no keys until you record some on the Sidebar page, such as ⌘↑ and ⌘↓.",
                     changed: "Tab Above and Tab Below no longer start as ⌘↑ and ⌘↓, so those keys stay the browser's until you record keys for them on the Sidebar page.", symbol: "rectangle.on.rectangle",
                     status: nil, control: nil, requires: .sidebarBrowser,
                     cli: "betterlink sidebar settings set --tabAboveShortcut cmd+up --tabBelowShortcut cmd+down", cliWhy: nil),
        ]),
        TourTopic(id: "sidebar-groups", title: "Tab groups, names and order",
                  summary: "Chrome's tab groups, names of your own for tabs, and where new tabs go.",
                  symbol: "rectangle.stack", tile: .tileBlue, tier: .more, page: "tabs", steps: [
            TourStep(id: "sidebar-groups", revision: 1,
                     title: "Chrome's tab groups, in the sidebar",
                     body: "Tabs you group in Chrome or Brave show under their group's name and color in the sidebar. Click a group to collapse or expand it in the browser too, and right-click it to rename, recolor, ungroup, close or save it as a folder. Right-click a tab to add it to a group.",
                     changed: nil, symbol: "rectangle.stack",
                     status: nil, control: nil, requires: .sidebarBrowser,
                     cli: "betterlink tabs group --tabs 12,34 --title Trip --color green", cliWhy: nil),
            TourStep(id: "sidebar-tab-rename", revision: 1,
                     title: "Name a tab yourself",
                     body: "Right-click a tab and choose Rename Tab to give it a name of yours, handy when five tabs are all called Dashboard. The sidebar shows your name in place of the page's title until the tab closes, and saving the tab keeps the name. Show Page Title in the same menu takes it away.",
                     changed: nil, symbol: "rectangle.stack",
                     status: nil, control: nil, requires: .sidebarBrowser,
                     cli: "betterlink tabs rename --tab 12 --name \"Prod dashboard\"", cliWhy: nil),
            TourStep(id: "sidebar-new-first", revision: 1,
                     title: "New tabs at the top",
                     body: "Turn this on and a tab you open as a new tab, with Command T, the browser's plus button or the sidebar's New Tab row, goes to the top of the list under the pinned tabs, in the browser's own tab order too. A tab a link opens stays beside its page. Zen places its own new tabs.",
                     changed: nil, symbol: "rectangle.stack",
                     status: nil, control: .newTabsFirst, requires: .sidebarBrowser,
                     cli: "betterlink sidebar settings set --newTabsFirst on", cliWhy: nil),
        ]),
        TourTopic(id: "sidebar-reach", title: "The sidebar out of the way",
                  summary: "Keep it hidden and still reach it.",
                  symbol: "sidebar.right", tile: .tileTeal, tier: .more, page: "tabs", steps: [
            TourStep(id: "sidebar-edge", revision: 1,
                     title: "Bring a hidden sidebar back for a moment",
                     body: "When the sidebar is hidden, or the window is in full screen, rest the pointer against the screen's edge on the sidebar's side and it slides in over the page. Move away and it slides out again; the window keeps its size. This works where the window reaches that edge of the screen.",
                     changed: nil, symbol: "sidebar.right",
                     status: nil, control: nil, requires: .sidebarBrowser,
                     cli: "betterlink sidebar settings set --peekOnEdge off", cliWhy: nil),
            TourStep(id: "sidebar-icons", revision: 1,
                     title: "Keep the sidebar narrow",
                     body: "Drag the sidebar's inner edge past its narrowest and it snaps to a thin column of icons: Favorites, then folders, then the window's tabs. Click a folder for a menu of what is in it. Drag the edge out again for the names.",
                     changed: nil, symbol: "sidebar.right",
                     status: nil, control: nil, requires: .sidebarBrowser,
                     cli: "betterlink sidebar settings set --width 56", cliWhy: nil),
        ]),
        TourTopic(id: "sidebar-theme", title: "Sidebar looks",
                  summary: "A look for each Sidebar Profile, and icons of your own.",
                  symbol: "paintpalette", tile: .tileViolet, tier: .more, page: "tabs", steps: [
            TourStep(id: "sidebar-theme", revision: 2,
                     title: "Give each Sidebar Profile its own look",
                     body: "The sidebar takes its browser profile's color unless you choose another. In the sidebar, the gear's Theme menu changes it right there: pick a color, lower the opacity to see the windows behind it, and blur them or not, watching the sidebar as you go. Text stays readable whatever you pick, so opacity stops where it would not be.",
                     changed: "Theme in the sidebar's gear menu now changes the look right in the menu, with the sidebar showing each change, instead of opening this window.", symbol: "paintpalette",
                     status: nil, control: .sidebarTheme, requires: .sidebarBrowser,
                     cli: "betterlink sidebar profiles theme --opacity 85", cliWhy: nil),
            TourStep(id: "sidebar-own-icons", revision: 2,
                     title: "Icons and colors of your own",
                     body: "Right-click a folder or a saved link and choose Icon to give it an emoji or a built-in symbol, in place of the folder glyph or the site's icon. A folder's Color menu tints its glyph in one of Chrome's tab group colors, kept readable on any sidebar. Remove Icon and No Color bring the usual look back.",
                     changed: "Folders can now have a color too, from the Color menu.", symbol: "paintpalette",
                     status: nil, control: nil, requires: .sidebarBrowser,
                     cli: "betterlink sidebar color set <id> --color green", cliWhy: nil),
        ]),
        TourTopic(id: "sync", title: "Sync between Macs",
                  summary: "Share rules and Sidebar Profiles through a folder your cloud drive syncs.",
                  symbol: "arrow.triangle.2.circlepath", tile: .tileBlue, tier: .more, page: "sync", steps: [
            TourStep(id: "sync-folder", revision: 5,
                     title: "Sync your setup between Macs",
                     body: "Pick a folder that Dropbox, Google Drive or iCloud Drive keeps in sync, the same one on every Mac. Each Mac keeps its own copy of your settings, writes its own file there and reads the others', so edits made on any number of Macs all land. Permissions, and which browser profile shows which Sidebar Profile, stay on each Mac.",
                     changed: "The sync folder is now the only folder to pick. The settings folder setting is gone, and a Mac that had moved its settings brought them back by itself.", symbol: "arrow.triangle.2.circlepath",
                     status: .syncFolder, control: .chooseSyncFolder, requires: nil,
                     cli: "betterlink sync set --folder ~/Dropbox/betterlink", cliWhy: nil),
            TourStep(id: "sync-merge", revision: 1,
                     title: "Make your Primary profiles one",
                     body: "Each Mac starts with its own Primary Sidebar Profile, so sync keeps them apart. When another Mac shares a profile with the same name as one here, the Sync page offers Merge, which makes them one profile on every Mac with the favorites and folders of both.",
                     changed: nil, symbol: "arrow.triangle.2.circlepath",
                     status: nil, control: nil, requires: nil,
                     cli: "betterlink sync merge --profile Primary", cliWhy: nil),
            TourStep(id: "rule-backups", revision: 2,
                     title: "One rule for all your Macs",
                     body: "A Link Rule can name more than one profile, in order, such as Dia Primary and then Brave Primary for a Mac without Dia. Each Mac opens the link in the first of them it has, and passes over a rule that names none of them, which Link Rules keeps under Rules for Other Macs. The + beside a rule's profile adds another.",
                     changed: "A rule naming no profile this Mac has no longer sends links to the fallback: the next matching rule gets them. Link Rules lists it under Rules for Other Macs.", symbol: "arrow.triangle.2.circlepath",
                     status: nil, control: .firstRule, requires: nil,
                     cli: "betterlink rules add --kind domain --pattern example.com --profile Primary --browser Dia --then Brave:Primary", cliWhy: nil),
        ]),
        TourTopic(id: "agents", title: "Agents and the command",
                  summary: "Let Claude Code or Codex set up betterlink with its command-line tool.",
                  symbol: "terminal.fill", tile: .tileViolet, tier: .more, page: "agents", steps: [
            TourStep(id: "command", revision: 1,
                     title: "Install the betterlink command",
                     body: "Everything this window can change, the betterlink command can change too, so a coding agent can set up your rules for you. Install links it into ~/.local/bin. Then copy the prompt on the Agents page into your agent's chat.",
                     changed: nil, symbol: "terminal.fill",
                     status: .command, control: .installCommand, requires: nil,
                     cli: nil, cliWhy: "This step installs the command itself."),
            TourStep(id: "skill", revision: 2,
                     title: "Give your agent the betterlink skill",
                     body: "The betterlink skill teaches a coding agent the betterlink command, and has it install betterlink first on a Mac without it. Install Skill adds it for every coding agent found on this Mac, such as Claude Code, Codex or Cursor.",
                     changed: "Install Skill now adds the skill to your coding agents in one click, with no Terminal.", symbol: "terminal.fill",
                     status: .skill, control: .installSkill, requires: nil,
                     cli: "betterlink agent-skill install", cliWhy: nil),
        ]),
        TourTopic(id: "default-apps", title: "Default apps",
                  summary: "Pick the app that opens each kind of file or link.",
                  symbol: "doc.badge.gearshape", tile: .tileViolet, tier: .more, page: "default-apps", steps: [
            TourStep(id: "default-apps", revision: 1,
                     title: "Pick the app for each kind of file",
                     body: "Choose the app that opens a kind of file, such as .md in Zed, or links such as mailto: in Mail. The choice syncs to your other Macs, and each Mac applies it when you say so. macOS asks you to confirm every change.",
                     changed: nil, symbol: "doc.badge.gearshape",
                     status: nil, control: .addDefaultApp, requires: nil,
                     cli: "betterlink default-apps set --extension md --app Zed", cliWhy: nil),
        ]),
        TourTopic(id: "dia", title: "Dia spaces",
                  summary: "Open links in the right Dia space.",
                  symbol: "square.on.square", tile: .tileCoral, tier: .more, page: "profiles", steps: [
            TourStep(id: "dia-automation", revision: 2,
                     title: "Let betterlink switch Dia's spaces",
                     body: "Dia runs as one app and calls its profiles spaces, so betterlink switches Dia to the right space before handing it a link, and asks which space each window shows so the sidebar follows. The first time, macOS asks whether betterlink may control Dia. Without that, Dia links open in your fallback and the sidebar can miss a switch.",
                     changed: "The sidebar now asks Dia which space a window shows, so it follows a switch at once.", symbol: "square.on.square",
                     status: .automationDia, control: .askDiaAutomation, requires: .dia,
                     cli: nil, cliWhy: "macOS asks in its own dialog, and only the app can be the one asking."),
        ]),
        TourTopic(id: "config", title: "config.ts",
                  summary: "Route with TypeScript when rules aren't enough.",
                  symbol: "chevron.left.forwardslash.chevron.right", tile: .tileInk, tier: .more, page: "config", steps: [
            TourStep(id: "config-ts", revision: 1,
                     title: "Route with TypeScript",
                     body: "For anything Link Rules can't express, config.ts is a small function that sees each link, the app it came from and the keys held, and returns a profile. betterlink type-checks it when you save, and keeps the last version that worked.",
                     changed: nil, symbol: "chevron.left.forwardslash.chevron.right",
                     status: .config, control: .createConfig, requires: nil,
                     cli: "betterlink config init", cliWhy: nil),
        ]),
        TourTopic(id: "pro", title: "betterlink Pro",
                  summary: "What Pro adds, and whether this copy needs a license.",
                  symbol: "star.circle.fill", tile: .tileViolet, tier: .more, page: "general", steps: [
            TourStep(id: "pro", revision: 2,
                     title: "See what betterlink Pro adds",
                     body: "Pro adds more than three Sidebar Profiles, Sidebar Profile themes, Favorites shortcuts and switching to a tab that has the link. Everything else is always free. From Homebrew or GitHub, betterlink includes Pro with no license. The download from betterlink.dev has it for fourteen days, then needs a license key.",
                     changed: "Pro is now included, with no license, when betterlink is installed with Homebrew or from GitHub. Only the download from betterlink.dev needs one.", symbol: "star.circle.fill",
                     status: .proAccess, control: .proLicense, requires: nil,
                     cli: "betterlink license status", cliWhy: nil),
        ]),
        TourTopic(id: "updates", title: "Updates",
                  summary: "betterlink checks every hour and installs updates by itself.",
                  symbol: "arrow.down.circle.fill", tile: .tileNeutral, tier: .more, page: "general", steps: [
            TourStep(id: "updates", revision: 2,
                     title: "betterlink keeps itself up to date",
                     body: "Every hour it asks GitHub whether a newer version is out, and sends nothing about you or your links. A new version downloads in the background and installs the next time you leave the Mac alone for two minutes, which restarts betterlink. Turn off installing to be asked first.",
                     changed: "Updates now arrive by themselves: betterlink checks every hour instead of once a day, and installs while you are away from the Mac instead of asking.", symbol: "arrow.down.circle.fill",
                     status: nil, control: .automaticUpdates, requires: nil,
                     cli: "betterlink updates set --automatic on --install on", cliWhy: nil),
            TourStep(id: "changelog", revision: 1,
                     title: "See what changed in each release",
                     body: "The Changelog page lists every release, newest first: the day it shipped and what it changed, each line linked to the pull request behind it. It is built from betterlink's release history, so it never falls behind.",
                     changed: nil, symbol: "arrow.down.circle.fill",
                     status: nil, control: nil, requires: nil,
                     cli: "betterlink changelog list --limit 3", cliWhy: nil),
        ]),
    ]
}
