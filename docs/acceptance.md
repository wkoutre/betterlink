# Acceptance: every supported browser, every way tabs arrive

The sidebar is only right when every browser profile that has the Tabs extension sends its tabs, in every browser we support, however the person got there: a first install, a second profile, a profile synced from another Mac, betterlink started before or after the browser, an update. This page is the list of those flows, what each must do, and which check covers it. A pull request that changes how tabs reach the sidebar says on its `Acceptance:` line what was checked in each browser (`acceptance` check, below).

Why it exists: on 2026-12-17 a Dia profile ("UTILITY") with a freshly loaded extension showed a blank sidebar with a greyed settings button. The copy had said hello and then sent nothing: a browser call its first snapshot waited on never answered (on MAC-MINI-24's Dia "Uniswap" profile, extension 0.7.0 showed it was `tabGroups.query`), and the extension holds every event behind that first snapshot, so the app heard nothing more. The sidebar had no state for "connected, no tabs yet" and drew an empty list. Nothing tested a second profile, a browser call that never returns, or Dia at all.

## Supported browsers

| Browser | Extension | Profiles | Automated | Live |
| --- | --- | --- | --- | --- |
| Chrome | browser-extension (unpacked) | Chromium profile folders | `acceptance.e2e` in real Chromium, every PR | MAC-MINI-16 |
| Brave | same | same | same code path as Chrome (`acceptance.e2e`) | MAC-MINI-16 |
| Dia | same | profiles in one window, title `<profile>: <tab>` | the bridge and SyncHub parts; Dia itself only live | MAC-MINI-16 |
| Firefox, Zen | browser-extension/firefox | profiles.ini | `bridge.test.mjs`, `firefox.test.mjs` | MAC-MINI-16 |
| Safari | appex inside the app | one | `safari-link.test.mjs`, `SafariRelayTests` | MAC-MINI-16, signed build only |

Every one of them runs the same `bridge.js`, so a change there is a change in all six.

## Flows

Each flow ends the same way: within 1.5 s of the browser answering, the sidebar of every window of that profile lists its tabs, and `betterlink tabs helpers --json` gives that profile `"tabs": true`. While a copy is connected and has sent nothing, the sidebar says so in words ("Waiting for the Tabs extension in Dia's “UTILITY” profile to send its tabs."), never a blank list, and after 5 s it names the browser call that hasn't answered.

| | Flow | Expected | Automated |
| --- | --- | --- | --- |
| A | First run: a new browser profile loads the extension while betterlink runs | tabs in the sidebar; the profile is located by its own folder | `acceptance.e2e` A |
| B | A second profile of the same browser, while the first is connected | its own instance and its own tabs, the instance arriving before (never after) the tabs; the first unchanged | `acceptance.e2e` B, `background.test.mjs` |
| C | betterlink starts after the browsers | every connected profile's tabs | `acceptance.e2e` C |
| D | The browser never answers the extension's `windows.getAll` (or `tabGroups.query`) | the copy reports `stalled` with the step; `tabs helpers` gives `waitingOn`; other profiles unaffected; `ping` still answered | `acceptance.e2e` D, `bridge.test.mjs` |
| D2 | The browser never answers `tabGroups.query` (Dia 1.61, one profile on MAC-MINI-24) | the tabs arrive at once; the groups follow as events when the browser lists them | `acceptance.e2e` D2, `bridge.test.mjs` |
| E | A Sidebar Profile synced from another Mac, then the extension loaded in the matching browser profile | the window shows that browser profile's tabs; linking stays a person's choice (never automatic) | live; `SidebarLookTests` for each state |
| F | The extension updates (betterlink ships a newer copy) | the copy reloads into the new files, even mid-snapshot | `bridge.test.mjs` ("a copy stuck in a snapshot still reloads") |
| G | The browser restarts, or betterlink restarts | tabs back without a click | `browser.e2e`, live |
| H | Dia: switch profiles in one window | the sidebar follows the title's profile | `WindowPairingTests`, live |
| I | A profile without the extension | the sidebar says the extension isn't in that profile, with Set Up | `SidebarLookTests` |
| K | The tab switcher opens over a window of any supported browser | its cards carry page pictures (`capture`, `preview`) in Chrome, Brave, Dia, Firefox, Zen and Safari alike; in Safari a tab event sent while pictures flow arrives no later than without them | `previews.test.mjs`, `safari-link.test.mjs`, `SafariRelayTests`; live: `betterlink-tabs --browser Safari`, `capture <windowId>` |
| J | Safari, with another copy of betterlink (an old download, a build elsewhere) registered | the running betterlink takes the extension back at launch and on `SFErrorNoExtensionFound`; `tabs helpers` says the same state every run and commands reach Safari | `SafariCopiesTests`; live: `pluginkit -mADvvv -i com.wkoutre.betterlink.safari` lists one copy |
| L | A page changes its site icon and keeps its address (an unread badge) | the tab's row shows the new icon, the old one until then, never a letter; Safari and Firefox can't look a page's icon up, and Firefox sends its own when it holds the picture | `acceptance.e2e` L (Chrome, Brave, Dia), `bridge.test.mjs`, `TabStoreTests` |
| M | Zen: open, close, move and pin tabs (Zen counts an empty tab of its own that it never lists) | the sidebar's order is the tab strip's after every step, and a tab moved from betterlink lands where it was put, in Zen as in the others | `TabStoreTests`; live in Zen |
| N | Several apps connect at once (the app and a command) while tabs open and close | each gets every tab, in the browser's order; the extension reads one list at a time, in all six browsers | `acceptance.e2e` N (Chrome, Brave, Dia), `bridge.test.mjs` (Firefox, Zen and Safari run the same bridge.js) |
| O | One window's tabs are merged into another | each window shows one tab in front, the browser's, and every tab names the window it is in, in all six browsers; a message betterlink can't read has it ask for the list again | `acceptance.e2e` O (Chrome, Brave, Dia), `TabStoreTests`, `SyncHubTests` |
| P | Open new tabs at the top is on, and a new tab is opened with Command T | it goes under the pinned tabs in Chrome, Brave, Dia and Firefox (about:newtab); Zen opens its address bar and puts the tab by its own setting; Safari's is favorites:// | `NewTabsFirstTests`; live in Safari |
| Q | Zen: switch to another workspace, or open a second synced window | the sidebar lists that workspace's tabs, never another's among them | `TabStoreTests`, `bridge.test.mjs`; live in Zen |
| R | No helper answers (betterlink not set up or gone), and the person keeps browsing | each try says hello only; no window or icon is read until a helper (Safari: the app) answers | `background.test.mjs` (Chrome, Brave, Dia), `firefox.test.mjs` (Firefox, Zen), `safari-link.test.mjs` |
| S | One connected app stops reading (hung, stopped in a debugger) | the others and the browser carry on, in all six browsers; it is let go once 32 MB wait for it and connects again | `HostFanoutTests`, `SyncHubTests` |
| T | Safari: the extension is turned off and on, or set up again under a new id | the copy that is gone is let go 10 s after the new one's first message; a copy that was only slow comes back with its next message | `SafariRelayTests`; live: `betterlink tabs helpers` shows one connection for each Safari profile |
| U | Firefox, Zen: Delete Browsing Data and the extension pages of the Command Bar | the cache is deleted; site data, which Firefox deletes only all at once, asks for all time; turning an extension off is left to about:addons, which Firefox keeps from other add-ons | `acts.test.mjs`, `CommandBarActionsTests`; live in Firefox |
| V | Safari has had its extension updated several times since it was opened, and a command is sent | it runs once, though Safari can hand the page each of the app's messages many times over (7 times, measured) | `safari-link.test.mjs`, `SafariRelayTests`; live: one `betterlink tabs open … --browser Safari` makes one tab |

## Same features in every browser

A feature of the Tabs extension ships to every supported browser whose API can run it, never to Chrome alone. Safari once went without page pictures for the tab switcher and without the Command Bar's browser actions, though its API has `tabs.captureVisibleTab`, `tabs.update`, `tabs.setZoom` and the rest, because its hello listed a fixed set of commands and its background turned pictures off. So:

- Each background works out its features from its browser's API, with the same functions (`opsFor` and `actsFor`; Safari's `safariOps`), never a hand-kept list, and never turns off one its API has.
- `browser-extension/tests/parity.test.mjs` builds each engine's API from MDN's data for its current release (`tests/browser-apis.json`, written by `scripts/gen-browser-apis.mjs`), works out what each hello would offer, and fails when Firefox or Safari lacks a feature Chrome gets that isn't listed in `browser-extension/parity.json` with the API that browser lacks, or when one listed there is no longer missing. Brave and Dia follow Chrome, Zen follows Firefox.
- A new feature in the extension means either it works in every browser, or `parity.json` names the API a browser lacks. "Not built yet" is not a reason (the test refuses one).
- A feature on the app's side only (the sidebar, the Command Bar, the switcher) is weighed the same way on the PR's `Acceptance:` line: each browser either has it, checked, or the line says which browser API it lacks.

## On every pull request

1. `make test` (`SidebarLookTests`, `ConnectionsTests`, the extension's node tests with the parity check above, the self-tests of the two scripts below).
2. CI's `browser-e2e` job runs `e2e/browser/browser.e2e.test.mjs` and `acceptance.e2e.test.mjs` in a real Chromium on Linux, with the real `betterlink-tabhost` and SyncHub. Locally: `make test-browser`.
3. The `acceptance` check (`scripts/check-acceptance-pr.py`) reads the description. A PR that touches `browser-extension/`, `Sources/TabSyncCore/`, the tab helper, `Sources/Betterlink/Sidebar/` or the tabs model needs a line naming every browser in the table above:

   ```
   Acceptance: Chrome, Brave: acceptance.e2e A-D pass. Dia: live on MAC-MINI-16, flows A, B, E, H.
   Firefox, Zen: bridge.js node tests. Safari: same bridge.js, safari-link.test.mjs.
   ```

   or `Acceptance: none, <why in a few words>` when nothing a browser runs changed. A line that puts a browser off ("not yet", "for now", "follow-up") fails: the browser gets the feature in the same PR, or the line names the API it lacks.

## On a Mac

For a change to the extension, the helper, pairing or the sidebar's states, run the flows that have no automated check on MAC-MINI-16 (never on MAC-MINI-24, Nick's daily computer, beyond read-only commands):

1. Build: `make build`, run the dev build with `BETTERLINK_HOME` set to a temporary folder, and start each browser with the same variable (CONTRIBUTING.md), or its tabs never reach the dev build.
2. In Dia and in Chrome, make a new browser profile, add the extension from the Chrome Web Store, or load `betterlink tabs extension`'s folder with Load unpacked when testing an unpublished one (flow A), then a second (flow B).
3. Quit and start the dev build again (C, G). Switch Dia profiles in one window (H).
4. After each step: `python3 scripts/acceptance-probe.py --cli <dev build's betterlink> --expect Dia:<profile>`. It exits 0 only when every connected copy has sent its tabs, and otherwise prints what each is waiting for. Take a screenshot of each window's sidebar for the PR.

After a release reaches a Mac, `python3 scripts/acceptance-probe.py` against the installed `betterlink` is the same check, read-only, on real profiles.
