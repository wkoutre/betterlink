---
name: betterlink
description: Use the betterlink Mac app through its betterlink command, installing it first if it is missing. Use when someone wants to organize a browser sidebar of Favorites, folders and tabs, choose which browser or profile links open in, sync that between Macs, or mentions betterlink.
---

# betterlink

betterlink is a free, open-source Mac app (macOS 15 or later, Apple silicon). It puts a sidebar of Favorites, folders and open tabs beside Chrome, Brave, Dia, Firefox, Zen and Safari windows, keeps it the same on every Mac, and opens each link in the browser and profile the person's rules choose. Its `betterlink` command can change everything the app's window can.

## 1. Find the command

```sh
command -v betterlink || ls /Applications/betterlink.app/Contents/Helpers/betterlink
```

- A path from `command -v`: run `betterlink`.
- Only the second path: the app is installed but the command isn't on the PATH. Run it by that full path, or link it as the app's **Agents › Install Command** does (never replace a file that is already there):
  `mkdir -p ~/.local/bin && ln -s /Applications/betterlink.app/Contents/Helpers/betterlink ~/.local/bin/betterlink`
- Neither: betterlink isn't installed. Install it as below.

## 2. Install it if it is missing

Ask the person first: this installs an app on their Mac. With Homebrew, which also puts `betterlink` on the PATH:

```sh
brew trust wkoutre/tap
brew install --cask wkoutre/tap/betterlink
```

If `brew install` says betterlink is already installed while step 1 found nothing, the app was deleted without Homebrew: use `brew reinstall --cask wkoutre/tap/betterlink`.

Without Homebrew, download https://github.com/wkoutre/betterlink/releases/latest/download/betterlink-macos.zip (a zip of betterlink.app), move betterlink.app to /Applications, and link the command as in step 1. Then `betterlink status` should print the settings folder and the browsers it found.

Both of these include Pro with no license. The download on betterlink.dev is the same app, but its Pro features need a license after 14 days.

## 3. Learn the commands from the command

Don't guess commands or options. The command describes itself, and is always current:

- `betterlink --llms`: every command, one line each.
- `betterlink <group> --help`, or `betterlink <group> <command> --schema`, for one command's options.
- `betterlink skills add` installs one skill per command group, if you want the full reference loaded as skills.
- Output is TOON, which is compact. Add `--json` when you parse it.

## 4. What it can do

| Commands | What they change |
| --- | --- |
| `status` · `test` | See the setup at a glance; show where any link would open, and why, without opening it. |
| `sidebar` | Sidebar Profiles, Favorites, folders, saved links and folder icons, imports from bookmarks or Arc, and the sidebar's settings. |
| `bar` | The Command Bar: search open tabs, saved links, browser pages and betterlink settings at once, run its actions on the tab in front (pin, zoom, bookmark, clear browsing data, extensions, site permissions), or open it on screen. |
| `tabs` | Open tabs in browsers with the Tabs extension: list, switch, move, close and save them in the sidebar, copy a tab's link without trackers; set up a browser's tab helper. |
| `rules` · `keys` · `fallback` | Link Rules, modifier keys held while clicking, and where links that match no rule open. |
| `profiles` · `browsers` | The browser profiles links can open in, and the browsers installed. |
| `config` | config.ts, TypeScript rules type-checked exactly as the app checks them. |
| `default-apps` · `default-browser` | The app each file type or link scheme opens in; making betterlink the default browser. |
| `sync` | Sync between Macs through one folder a cloud drive keeps in sync, shared by every Mac. |
| `settings` · `login` · `menu-bar` · `text-size` | The Log page, Open at login, the menu bar icon and the text size. |
| `toast` · `ask` | The toast naming the profile a link opened in; the keys that ask where to open a link. |
| `updates` · `analytics` | Automatic updates and anonymous usage stats. |
| `tour` · `changelog` · `license` | The tour, what changed in each release, and betterlink Pro. |
| `agent-skill` | This skill, installed for the coding agents on the Mac (Claude Code, Codex, Cursor and others). |

## Working with the person

- Look before changing: `betterlink status`, `betterlink sidebar list` and `betterlink rules list` show what is set up.
- `rules list` and `keys list` show what this Mac uses. Rules synced from another Mac for a browser or profile this Mac doesn't have are passed over here and kept for that Mac: `betterlink rules list --all` shows them too. Don't delete them to tidy up.
- After adding a Link Rule, check it with `betterlink test <link>`.
- Changes show in the app at once. Don't change the default browser, Open at login, Sync or a license unless the person asks.
- Some steps only the person can take: answering macOS permission prompts, confirming a default app change (macOS asks Use or Keep), turning on the Safari extension, and adding the Tabs extension from the Chrome Web Store page `betterlink tabs extension --open` opens. Say what they will see, then wait for them.
