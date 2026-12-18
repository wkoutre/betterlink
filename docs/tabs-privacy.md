# betterlink Tabs: privacy

betterlink Tabs is the browser extension that connects a Chromium browser to the betterlink app on the same Mac. This page says what it reads and where that goes.

## What it reads

- For each open tab and window in the browser profile it is installed in: the tab's title, address, position, whether it is pinned, muted, playing sound or active, the window's position on screen, and what kind of window it is (normal, popup or app).
- Each page's icon, from the browser's own icon cache.
- A small picture of the page in front of a window (about 480 pixels wide), taken when the tab comes to the front, when its page finishes loading there, and when you open betterlink's tab switcher, which shows these pictures while you switch tabs. This is why the browser lists the extension as able to read all websites: picturing a tab needs that permission. Nothing on the page is read as text, and no tab in a private window is pictured.
- A random id it makes once and keeps in its own extension storage, so betterlink can tell which browser profile it is talking to.

It does not read the text of a page, what you type, your passwords, your bookmarks or your browsing history. Tabs in private windows are seen only if you turn on Allow in Incognito for the extension, and betterlink never remembers them.

## Where it goes

Only to the betterlink app on the same Mac, over the browser's native messaging channel, which starts a helper inside the betterlink app and talks to it through a local pipe. The extension makes no network requests. The app sends none of this over the network. Its only network requests are its own update check and, unless you turn it off, one anonymous usage note a day that holds no tab, link, title or address ([analytics.md](analytics.md) lists every field). There are no accounts or ads.

Without the betterlink app the extension sends nothing to anyone: it has nowhere to send it.

## What betterlink keeps

betterlink shows your tabs in its sidebar and keeps the links you choose to save, in its settings folder on your Mac. It keeps where your saved links' tabs were, so they return after the browser restarts. It keeps no history of the pages you visit. The page pictures stay in the memory of the extension and the app, the newest few dozen per browser profile, and are gone when the tab closes, the browser quits or betterlink quits; they are never written to disk or synced.

Sync is off until you turn it on in betterlink's settings and pick a folder. Then the settings you choose to sync are written to that folder, and your own Dropbox, Google Drive or iCloud Drive copies them to your other Macs. That can be your Link Rules, each with its browser profile's name and signed-in account so another Mac can find the matching profile, the fallback, config.ts, and the name, favorites, folders and saved links of the Sidebar Profiles you pick. Open tabs are never synced.

## What it does to your tabs

Only what you ask for in betterlink: open, close, switch to, move, mute, duplicate or reload a tab, or move one to a new window.

## Sharing and selling

None. betterlink has no servers, so nothing reaches us or anyone else. Your open tabs never leave your Mac. Saved links and settings leave it only through a sync folder you set up yourself.

## Questions

Open an issue at https://github.com/wkoutre/betterlink/issues, or see [SECURITY.md](../SECURITY.md) to report a security problem privately.
