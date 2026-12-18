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
| J | Safari, with another copy of betterlink (an old download, a build elsewhere) registered | the running betterlink takes the extension back at launch and on `SFErrorNoExtensionFound`; `tabs helpers` says the same state every run and commands reach Safari | `SafariCopiesTests`; live: `pluginkit -mADvvv -i com.wkoutre.betterlink.safari` lists one copy |

## On every pull request

1. `make test` (`SidebarLookTests`, `ConnectionsTests`, the extension's node tests, the self-tests of the two scripts below).
2. CI's `browser-e2e` job runs `e2e/browser/browser.e2e.test.mjs` and `acceptance.e2e.test.mjs` in a real Chromium on Linux, with the real `betterlink-tabhost` and SyncHub. Locally: `make test-browser`.
3. The `acceptance` check (`scripts/check-acceptance-pr.py`) reads the description. A PR that touches `browser-extension/`, `Sources/TabSyncCore/`, the tab helper, `Sources/Betterlink/Sidebar/` or the tabs model needs a line naming every browser in the table above:

   ```
   Acceptance: Chrome, Brave: acceptance.e2e A-D pass. Dia: live on MAC-MINI-16, flows A, B, E, H.
   Firefox, Zen: bridge.js node tests. Safari: same bridge.js, safari-link.test.mjs.
   ```

   or `Acceptance: none, <why in a few words>` when nothing a browser runs changed.

## On a Mac

For a change to the extension, the helper, pairing or the sidebar's states, run the flows that have no automated check on MAC-MINI-16 (never on MAC-MINI-24, Nick's daily computer, beyond read-only commands):

1. Build: `make build`, run the dev build with `BETTERLINK_HOME` set to a temporary folder.
2. In Dia and in Chrome, make a new browser profile, load `betterlink tabs extension` with Load unpacked (flow A), then a second (flow B).
3. Quit and start the dev build again (C, G). Switch Dia profiles in one window (H).
4. After each step: `python3 scripts/acceptance-probe.py --cli <dev build's betterlink> --expect Dia:<profile>`. It exits 0 only when every connected copy has sent its tabs, and otherwise prints what each is waiting for. Take a screenshot of each window's sidebar for the PR.

After a release reaches a Mac, `python3 scripts/acceptance-probe.py` against the installed `betterlink` is the same check, read-only, on real profiles.
