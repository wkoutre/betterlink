# Back/Forward live test: betterlink PR 227 and Paneler PR 32

Run 2026-12-12 on MAC-MINI-16 (macOS 27.2, Darwin 27.2.0), dev builds from `make build` (vtool: sdk 26.5, minos 15.0).

| Build | Commit |
|---|---|
| betterlink AFTER | `6dd1848` (origin/claude/project-thread-2g7lx4) |
| betterlink BEFORE | `11e5ee3` (origin/main, 1.0.35) |
| Paneler AFTER | `fc5ee18` (origin/claude/project-thread-2g7lx4) |
| Paneler BEFORE | `992e6b0` (origin/main, 0.1.26) |

Each app ran from the shell with a fresh temp `BETTERLINK_HOME` / `PANELER_HOME`, tour off. Input was posted with CGEvent from a small Swift driver: ⌘[ = keycode 33 + command flag, ⌘] = keycode 30, mouse side buttons as otherMouseDown/Up with buttonNumber 3 (Back) and 4 (Forward), posted inside the window's content. Clicks were real left-click CGEvents. "Observed" is read from the app's Accessibility tree after each step (selected sidebar row + page heading); each step also has a window-only screenshot (`screencapture -l`).

Substitution: this Mac's Chrome profile folder can't be read by processes started from my session (EPERM, macOS privacy), so the dev app saw only Safari. I seeded two Link Rules for **Safari** instead of Chrome (`github.com`, `example.com` via `betterlink rules add`); the Link Rules page showed a "Safari, 2 rules" group, which exercises the same profile page.

## betterlink AFTER (PR 227)

| Step | Action | Expected | Observed | Result | Shot |
|---|---|---|---|---|---|
| A1 | Click "Safari, 2 rules" on Link Rules | Safari rules | Link Rules › Safari | PASS | betterlink-after-A1-safari-rules.png |
| A2 | Click Sidebar in nav | Sidebar | Sidebar | PASS | betterlink-after-A2-sidebar.png |
| A3 | ⌘[ | Safari rules | Link Rules › Safari | PASS | betterlink-after-A3-cmd-bracket-back.png |
| A4 | ⌘[ | Link Rules list | Link Rules | PASS | betterlink-after-A4-cmd-bracket-back.png |
| A5 | ⌘] | Safari rules | Link Rules › Safari | PASS | betterlink-after-A5-cmd-bracket-forward.png |
| A6 | Mouse button 3 | Link Rules list | Link Rules | PASS | betterlink-after-A6-mouse3-back.png |
| A7 | Mouse button 4 | Safari rules | Link Rules › Safari | PASS | betterlink-after-A7-mouse4-forward.png |
| A8 | Mouse button 4 | Sidebar | Sidebar | PASS | betterlink-after-A8-mouse4-forward.png |
| A9a | Click "Edit Rules…" (sheet) | Sheet open | "Rules for Safari" sheet, page Safari | PASS | betterlink-after-A9a-sheet-open.png |
| A9b | ⌘[ with sheet open | Page under sheet unchanged | Safari, sheet still open | PASS | betterlink-after-A9b-sheet-cmd-bracket-back.png |
| A9c | Mouse 3 with sheet open | Page under sheet unchanged | Safari, sheet still open | PASS | betterlink-after-A9c-sheet-mouse3-back.png |
| A9d | Esc | Sheet closes, page Safari | Safari, no sheet | PASS | betterlink-after-A9d-sheet-closed.png |
| A10 | Synthetic two-finger swipe right (scroll events, phases began/changed/ended) | — | No change | NOT TESTABLE | betterlink-after-A10-synthetic-swipe-right.png |
| A11 | Synthetic swipe left | — | No change | NOT TESTABLE | betterlink-after-A11-synthetic-swipe-left.png |

Timing (event post to Accessibility tree showing the new page, includes the driver's own waits and AX polling, so it is an upper bound): ⌘[ 138 ms, ⌘] 124 ms, mouse 3 182 ms, mouse 4 184 ms. The mouse figures include the driver's 50 ms move and 40 ms down/up wait.

## betterlink BEFORE (main)

| Step | Action | Expected (old behaviour) | Observed | Result | Shot |
|---|---|---|---|---|---|
| B1 | Click "Safari, 2 rules" | Safari rules | Link Rules › Safari | as expected | betterlink-before-B1-safari-rules.png |
| B2 | Click Sidebar | Sidebar | Sidebar | as expected | betterlink-before-B2-sidebar.png |
| B3 | ⌘[ | nothing across pages | Sidebar (no change) | as expected (no Back) | betterlink-before-B3-cmd-bracket-back.png |
| B4 | ⌘[ | nothing | Sidebar | as expected | betterlink-before-B4-cmd-bracket-back.png |
| B5 | ⌘] | nothing | Sidebar | as expected | betterlink-before-B5-cmd-bracket-forward.png |
| B6 | Mouse 3 | nothing | Sidebar | as expected | betterlink-before-B6-mouse3-back.png |
| B7 | Mouse 4 | nothing | Sidebar | as expected | betterlink-before-B7-mouse4-forward.png |
| B8 | Mouse 4 | nothing | Sidebar | as expected | betterlink-before-B8-mouse4-forward.png |
| B9 | Inside Safari rules, ⌘[ | back to Link Rules list (old in-page shortcut) | Link Rules | as expected | betterlink-before-B9b-in-profile-cmd-bracket-back.png |

## Paneler AFTER (PR 32)

| Step | Action | Expected | Observed | Result | Shot |
|---|---|---|---|---|---|
| C1 | Click Drop Zones | Drop Zones | Drop Zones | PASS | paneler-after-C1-drop-zones.png |
| C2 | Click Layouts | Layouts | Layouts | PASS | paneler-after-C2-layouts.png |
| C3 | Click General | General | General | PASS | paneler-after-C3-general.png |
| C4 | ⌘[ | Layouts | Layouts | PASS | paneler-after-C4-cmd-bracket-back.png |
| C5 | ⌘[ | Drop Zones | Drop Zones | PASS | paneler-after-C5-cmd-bracket-back.png |
| C6 | ⌘] | Layouts | Layouts | PASS | paneler-after-C6-cmd-bracket-forward.png |
| C7 | Mouse 3 | Drop Zones | Drop Zones | PASS | paneler-after-C7-mouse3-back.png |
| C8 | Mouse 4 | Layouts | Layouts | PASS | paneler-after-C8-mouse4-forward.png |
| C9 | Mouse 4 | General | General | PASS | paneler-after-C9-mouse4-forward.png |
| C10 | Synthetic swipe right | — | No change | NOT TESTABLE | paneler-after-C10-synthetic-swipe-right.png |

Timing (upper bound, as above): ⌘[ 130 ms, ⌘] 139 ms, mouse 3 190 ms, mouse 4 193 ms.

## Paneler BEFORE (main)

| Step | Action | Observed | Shot |
|---|---|---|---|
| D1–D3 | Click Drop Zones, Layouts, General | each page opens | paneler-before-D1…D3 |
| D4 | ⌘[ | General (no change) | paneler-before-D4-cmd-bracket-back.png |
| D5 | ⌘[ | General | paneler-before-D5-cmd-bracket-back.png |
| D6 | ⌘] | General | paneler-before-D6-cmd-bracket-forward.png |
| D7 | Mouse 3 | General | paneler-before-D7-mouse3-back.png |
| D8 | Mouse 4 | General | paneler-before-D8-mouse4-forward.png |
| D9 | Synthetic swipe right | General | paneler-before-D9-synthetic-swipe-right.png |

## Trackpad swipe: why it is not tested here

- MAC-MINI-16 has no trackpad: `ioreg -c AppleMultitouchDevice` finds no device, and Bluetooth lists only a mouse.
- `defaults read -g AppleEnableSwipeNavigateWithScrolls`: key not set (system default). `NSEvent.isSwipeTrackingFromScrollEventsEnabled` = true.
- Synthetic continuous scroll events (pixel units, wheel2 = horizontal delta, IsContinuous = 1, phase began → changed ×12 → ended) changed nothing in either AFTER build. The code path (`WindowNavigation.trackScrollSwipe`) hands the gesture to `NSEvent.trackSwipeEvent`, which follows the real trackpad gesture stream; posted scroll events alone don't drive it. This needs a real trackpad (MAC-MINI-24 or a laptop) to verify.

## Side notes (not caused by these PRs)

- betterlink profile page text reads "open in Safari Safari" for Safari's single profile (see betterlink-after-A3). Present on main (betterlink-before-B1) and the AFTER build, so it predates PR 227; looks like browser name + profile name both printed.
