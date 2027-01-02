# betterlink Tabs in the Chrome Web Store

How the Tabs extension gets into the store, and every field to paste. The dashboard only works by hand (Chrome blocks extensions and automation on its pages).

## The id

The item exists in the store as a draft: id `gjjllnebeeegbipppiclhlomdppbnljh`, <https://chromewebstore.google.com/detail/gjjllnebeeegbipppiclhlomdppbnljh> once it is published.

The store gives each item its own id and refuses an upload whose manifest has a `key`. So the item was created first, from a package without one, and its public key (Dashboard › Package › View public key) is now the `key` in `browser-extension/manifest.json`. An unpacked copy and the store copy therefore have the same id, which is `HostRegistration.extensionId`; a test checks the key gives that id.

A copy loaded before that change had another id. Reload it, then press Set Up Again in betterlink: the app shows a registration written for the old id as "Set up for an older betterlink".

## The package

```sh
scripts/package-extension.sh        # writes dist/betterlink-tabs-<version>.zip
```

The zip holds the manifest without its `key`, `background.js`, `bridge.js`, `reconnect.js` and `icons/`. The app bundle carries the same files with the `key` (docs/tabs.md, "The extension on a Mac without the repository"): that is how the extension reaches a Mac until the store item is published. The icons are betterlink's app icon (`swift scripts/make-icon.swift browser-extension/icons/128.png 128`, and 48, 32, 16).

## When to submit

The extension does nothing without a betterlink that has the Sidebar page, and a reviewer has to be able to run it: submit only what the newest betterlink release works with. The package must be the current one. 0.2.0 was submitted by mistake on 2027-01-02 and pulled back: it asks for 4 of today's 15 permissions, so everyone who installed it would have had the extension turned off by the next update until they accepted the rest.

## Submitting, step by step

1. Open the [developer dashboard](https://chrome.google.com/webstore/devconsole) and click **betterlink Tabs (preview)**.
2. **Package** › **Upload new package** › `betterlink-tabs-<version>.zip`. The draft then shows the new version.
3. **Store listing**: paste the [fields below](#store-listing-tab), then **Save draft**.
4. **Privacy practices**: paste every [justification](#privacy-tab), set the two data boxes, tick the three certifications, then **Save draft**.
5. **Test instructions**: paste [the steps for the reviewer](#test-instructions-tab), then **Save draft**.
6. **Submit for review**. Leave "Publish automatically after it has passed review" ticked. The item's status becomes **Pending review**.

If **Submit for review** is greyed out, **Why can't I submit?** beside it names the field that is missing. A submission that went out wrong can be taken back: Store listing › ⋮ › [Cancel review](https://developer.chrome.com/docs/webstore/cancel-review).

## Uploads

| Upload | Where in the dashboard | File |
|---|---|---|
| Package | Package › Upload new package | `dist/betterlink-tabs-<version>.zip` |
| Store icon, 128×128 | Store listing › Graphic assets › Store icon | `browser-extension/icons/128.png` |
| Screenshot, 1280×800 (at least one) | Store listing › Screenshots | the sidebar beside a Chrome window |

## Store listing tab

The name and the summary come from the manifest.

**Description**

```text
betterlink Tabs connects this browser to betterlink, an open source Mac app that opens every link in the right browser and profile.

With it, betterlink's sidebar shows this window's tabs beside the browser, the way Arc and Dia do, in any Chromium browser: Chrome, Brave, Edge, Vivaldi.

WHAT YOU GET
• Your tabs in a sidebar that follows the browser window. Click to switch, close, reorder, mute, duplicate or reload.
• Favorites and nested folders of saved links above your tabs. A saved link keeps its tab, like a pinned tab.
• One Sidebar Profile per browser profile, tinted with that profile's color.
• A Command Bar that searches your tabs, bookmarks, history and recently closed tabs, and runs browser actions you pick.
• A tab switcher that shows each tab as a card with a small picture of its page.

THIS EXTENSION NEEDS THE BETTERLINK APP
It does nothing by itself. Install betterlink for macOS from github.com/wkoutre/betterlink, open its Sidebar page, turn on Show the sidebar and press Set Up next to this browser. Add the extension in each browser profile you want in the sidebar.

PRIVATE
Everything the extension reads goes only to the betterlink app on the same Mac, through the browser's native messaging: tab titles, addresses and icons, small pictures of the page in front for the tab switcher, and the bookmarks and history that match what you type in the Command Bar. No servers, no account, no analytics, no network requests. It never reads the text of a page or what you type on one.

OPEN SOURCE
MIT licensed. Read every line at github.com/wkoutre/betterlink. Found a bug? github.com/wkoutre/betterlink/issues.
```

- **Category:** Tools
- **Language:** English

**Homepage URL**

```text
https://github.com/wkoutre/betterlink
```

**Support URL**

```text
https://github.com/wkoutre/betterlink/issues
```

## Privacy tab

**Single purpose**

```text
Connects the browser to the betterlink Mac app so betterlink's sidebar and its Command Bar can show and control this browser's tabs.
```

One box per permission:

**`tabs`**

```text
Read each tab's title and address to list the tabs in betterlink's sidebar, and switch to, close, move, mute, duplicate and reload tabs when the user asks in the sidebar.
```

**`tabGroups`**

```text
Show the window's tab groups in the sidebar, and make, rename or ungroup them when the user asks.
```

**`nativeMessaging`**

```text
Talk to the betterlink app installed on the same Mac. This is the extension's only channel; it makes no network requests.
```

**`favicon`**

```text
Show each tab's icon in the sidebar, from the browser's local icon cache.
```

**`storage`**

```text
Keep one random id so betterlink can tell which browser profile this copy of the extension runs in, and remember the site permissions the user set from the Command Bar, because the browser can't list them back.
```

**`sessions`**

```text
List recently closed tabs in betterlink's Command Bar while the user searches in it, and reopen one when they pick it.
```

**`bookmarks`**

```text
Find the user's own bookmarks that match what they type in betterlink's Command Bar, and add a bookmark when they ask.
```

**`history`**

```text
Find pages in the user's own history that match what they type in betterlink's Command Bar. Nothing is read until they search.
```

**`readingList`**

```text
Find the user's Reading List entries in betterlink's Command Bar while they search in it, and add one when they ask.
```

**`search`**

```text
Run a web search typed in betterlink's Command Bar with the browser's own search engine.
```

**`downloads`**

```text
Show the newest download or clear the download list when the user runs that action in betterlink's Command Bar.
```

**`browsingData`**

```text
Delete browsing data when the user picks that action in betterlink's Command Bar and confirms it.
```

**`management`**

```text
List the user's other extensions in betterlink's Command Bar and turn one on or off when the user asks.
```

**`privacy`**

```text
Show the browser's privacy switches in betterlink's Command Bar and flip one when the user asks.
```

**`contentSettings`**

```text
Change a permission of the site in front, such as its camera or sound, when the user picks that in betterlink's Command Bar.
```

**Host permission**

```text
Take a small picture of the page in front (tabs.captureVisibleTab, which needs <all_urls>) for betterlink's tab switcher, which shows the window's tabs as cards while the user switches tabs. Pictures go only to the betterlink app on the same Mac and are kept in memory. No script is run on any page and no page text is read.
```

- **Remote code:** No, I am not using remote code.
- **Data usage:** tick **Web history** (the addresses and titles of tabs, history and bookmarks) and **Website content** (the page pictures for the tab switcher). Nothing else. The data never leaves the Mac, but the store asks what the extension handles, not only what it uploads.
- **Certifications:** tick all three.

**Privacy policy URL**

```text
https://github.com/wkoutre/betterlink/blob/main/docs/tabs-privacy.md
```

## Distribution tab

Public, all regions, free.

## Test instructions tab

No username or password.

**Additional instructions** (at most 500 characters)

```text
Needs the betterlink Mac app. No account.
1. Install it from https://github.com/wkoutre/betterlink/releases (notarized, Apple silicon) and open it.
2. Click Sidebar on the left. Turn on Show the sidebar and allow Accessibility when macOS asks.
3. Under Browsers, press Set Up next to Google Chrome.
4. Add this extension in Chrome.
A sidebar listing the window's tabs appears beside Chrome. Click a tab in it to switch.
```
