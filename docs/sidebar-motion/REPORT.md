# Sidebar motion, measured frame by frame (MAC-MINI-16, 2026-12-10)

What each sidebar show and hide does at every refresh of the display, for today's motion and the prototypes from 533cd4a, and what ships from it. The trace is `MotionTrace` (BETTERLINK_TRACE=1); `scripts/motion-run.sh` drives it and `scripts/motion-report.py` makes these tables.

- [Setup](#setup)
- [What ships](#what-ships)
- [The browser's far edge on the left](#far-edge)
- [Nick's lockstep idea](#lockstep)
- [Round 1: the prototypes of 533cd4a](#round-1)
- [Round 2: B4 and a lead on hides only](#round-2)
- [Round 3: a lead on hides only, alone](#round-3)
- [Verification: the shipped build against 533cd4a](#verification)
- [Columns](#columns)

<h2 id="setup">Setup</h2>

MAC-MINI-16, macOS 27.2.1, one display, 7680 x 2160 at 60 Hz. Chrome for Testing (Playwright's chromium-1255) with a throwaway profile, the dev build attached to it alone (BETTERLINK_TRACE_ATTACH), BETTERLINK_HOME a temporary folder. Sidebar 280 pt. Layouts: `fill` (the window fills the screen, 7680 x 2130) and `half` (a window at the left, 3560 pt wide, its right edge free). Each row is 20 shows (`in`) or 20 hides (`out`). Base ran in all three rounds and repeats within a few percent.

The dev build is ad hoc signed and shares the release's bundle id, so it was started from a shell that has Accessibility (`motion-run.sh app`) instead of with `open`.

<h2 id="what-ships">What ships</h2>

A hide aims the browser's frames 33 ms ahead of the slide (`SidebarSlide.hideLead`, `browserProgress`); a show is unchanged. Against base, over all four layouts and sides (round 3):

- Browser lag behind the sidebar on hides: 60-65 pt to 13-20 pt.
- Panel error against the curve on hides: 62-72 pt to 15-26 pt; frame-to-frame step error 37-41 pt to 13-24 pt.
- Browser settles 17-38 ms sooner; slides end 12-17 ms sooner.
- Gap between panel and browser: unchanged (0-1 pt). Far edge moving in: still 0. Shows: unchanged (they don't use the lead).
- Costs: on the left, doubled panel steps 1.8-2.0 to 1.8-2.6 per hide, and the panel's overlap of the browser on hides grows (the browser widens under the panel a frame early; nothing shows through).
- Not measured: a 120 Hz display. The lead is in time, not refreshes, and an early browser on a hide is followed by the panel, so a lead too long costs smoothness, never a gap.

Removed, with the numbers below: B1 (tick on the display link), B2 (Accessibility calls off the main thread), B3 (panel on the curve alone), B4 (panel on the display link, browser on the timer), and the lead on shows. The trace stays (off unless BETTERLINK_TRACE=1).

<h2 id="far-edge">The browser's far edge on the left</h2>

Over 1,280 left slides in rounds 1-2 (every variant) and 320 in round 3, the far edge never moved in (`far in` 0.0 everywhere): PR 114's order holds. What MINI-24 saw (99 pt on shows, 201 on hides) is the far edge going **out**:

- A left glide frame is two Accessibility calls, a position and a size (a show sends the position first, a hide the size). The window server can show a refresh with only the first of them landed: in the trace, a size returning 9-18 ms after its position, and the refresh in between shows the window moved at its old width, its right edge out by the whole frame's step (93 pt in slide 32006-8, 40 pt in 32006-7).
- Fill: every hide keeps the window 1 pt past the screen's right edge for 8-9 frames (the `nudge`), and any split landing puts it further out. All of it is off screen.
- Half: about one refresh per slide, up to 160-170 pt, visible over whatever is to the window's right. PR 114 lists it as a known limit.
- It is not a defect in our code: any order of two calls shows one of them alone for a refresh, and in leaves a gap where out covers. One call for the whole frame would end it, but Chromium's window lists AXFrame as not settable (checked live on the throwaway window: settable are AXPosition, AXSize, AXMain, AXMinimized, AXFullScreen, AXSections). No unit test, since no code change follows from it.
- Chrome for Testing against Chrome: not run. A throwaway Google Chrome has Chrome's bundle id, so the installed betterlink would attach to it and move it too.

<h2 id="lockstep">Nick's lockstep idea</h2>

Driving the browser and the sidebar from one animated value is what B3 measures: the panel on the curve alone. The browser shows a frame 1.5-2 refreshes after its calls (median 20 ms) and moves at most every 17-22 ms, so the panel on the curve runs ahead of it, and on hides the desktop shows between them (130-205 pt, rounds 1-2). One value can't drive both while the browser lags it. The workable form is the browser aimed ahead by its own latency, so both land on the same value at the same refresh: that is the lead. It helps only where running ahead can't open a gap: hides. On shows, any lead opened 60-90 pt gaps (round 1, `lead16`).

<h2 id="round-1">Round 1: the prototypes of 533cd4a</h2>

b1: tick on the display link, progress at the refresh target time. b2: calls off the main thread. b3: panel on the curve alone. lead16: browser aimed 16 ms ahead on shows and hides.

| config | variant | dir | slides | dur ms | panel err | step err | stalls | doubles | b cad ms | b lag | gap max | over max | far in | far out | tick p95 | uneven | lat p50 |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| fill-left | b1 | in | 20 | 385 | 12.0 | 7.85 | 0.00 | 2.60 | 30.9 | 27.9 | 0.0 | 210.6 | 0.0 | 83.0 | 6.36 | 0.00 | 21.9 |
| fill-left | b1 | out | 20 | 229 | 57.0 | 32.56 | 2.05 | 1.55 | 25.7 | 46.3 | 0.0 | 163.0 | 0.0 | 153.0 | 10.94 | 0.00 | 20.9 |
| fill-left | b1+b2 | in | 20 | 386 | 12.5 | 7.57 | 1.00 | 2.30 | 31.3 | 28.2 | 26.0 | 162.9 | 0.0 | 26.0 | 2.33 | 0.00 | 21.1 |
| fill-left | b1+b2 | out | 20 | 228 | 61.8 | 33.45 | 2.70 | 1.40 | 26.5 | 48.3 | 1.0 | 163.0 | 0.0 | 164.0 | 1.78 | 0.00 | 20.5 |
| fill-left | b1+b2+lead16 | in | 20 | 365 | 12.6 | 7.97 | 0.20 | 2.70 | 30.0 | 18.4 | 89.5 | 96.4 | 0.0 | 175.0 | 2.29 | 0.00 | 21.6 |
| fill-left | b1+b2+lead16 | out | 20 | 226 | 45.4 | 30.62 | 2.15 | 1.65 | 28.3 | 32.5 | 1.0 | 244.0 | 0.0 | 206.0 | 2.26 | 0.00 | 20.2 |
| fill-left | b2 | in | 20 | 331 | 16.1 | 10.61 | 0.10 | 2.65 | 20.1 | 33.6 | 2.0 | 172.6 | 0.0 | 146.0 | 2.32 | 2.25 | 21.1 |
| fill-left | b2 | out | 20 | 187 | 67.4 | 39.44 | 1.25 | 1.95 | 22.1 | 61.7 | 1.0 | 162.0 | 0.0 | 128.0 | 2.25 | 1.90 | 18.8 |
| fill-left | b3 | in | 20 | 331 | 15.1 | 10.02 | 0.00 | 2.75 | 20.6 | 33.5 | 0.0 | 156.1 | 0.0 | 134.0 | 4.97 | 3.30 | 21.3 |
| fill-left | b3 | out | 20 | 183 | 26.7 | 17.90 | 0.15 | 2.30 | 20.2 | 66.2 | 185.3 | -0.0 | 0.0 | 141.0 | 8.24 | 4.05 | 20.9 |
| fill-left | base | in | 20 | 329 | 14.3 | 9.66 | 0.10 | 2.45 | 20.9 | 30.9 | 0.0 | 174.4 | 0.0 | 89.0 | 8.09 | 5.05 | 19.4 |
| fill-left | base | out | 20 | 189 | 68.1 | 38.88 | 1.40 | 1.95 | 22.8 | 60.3 | 1.0 | 159.0 | 0.0 | 113.0 | 10.64 | 4.05 | 20.0 |
| fill-right | b1 | in | 20 | 363 | 13.2 | 8.20 | 1.10 | 2.85 | 25.7 | 27.6 | 21.0 | 162.6 | 0.0 | 0.0 | 4.83 | 0.00 | 21.5 |
| fill-right | b1 | out | 20 | 208 | 57.5 | 33.24 | 2.55 | 1.50 | 26.2 | 48.4 | 0.0 | 163.0 | 0.0 | 0.0 | 6.80 | 0.00 | 18.9 |
| fill-right | b1+b2 | in | 20 | 368 | 13.1 | 7.86 | 1.05 | 2.80 | 25.3 | 27.0 | 21.0 | 163.5 | 0.0 | 0.0 | 2.20 | 0.00 | 21.2 |
| fill-right | b1+b2 | out | 20 | 215 | 57.2 | 33.42 | 2.90 | 1.30 | 30.0 | 49.1 | 0.0 | 163.0 | 0.0 | 0.0 | 2.05 | 0.00 | 19.8 |
| fill-right | b1+b2+lead16 | in | 20 | 352 | 13.2 | 8.25 | 0.30 | 2.80 | 24.1 | 16.9 | 73.7 | 96.8 | 0.0 | 0.0 | 2.03 | 0.00 | 22.3 |
| fill-right | b1+b2+lead16 | out | 20 | 195 | 39.1 | 27.80 | 2.25 | 1.85 | 26.5 | 32.0 | 0.0 | 163.0 | 0.0 | 0.0 | 1.95 | 0.00 | 21.0 |
| fill-right | b2 | in | 20 | 323 | 17.1 | 10.63 | 0.30 | 2.75 | 17.7 | 34.5 | 2.0 | 163.0 | 0.0 | 0.0 | 2.09 | 0.70 | 19.3 |
| fill-right | b2 | out | 20 | 173 | 64.3 | 38.45 | 1.25 | 2.15 | 18.7 | 63.2 | 0.0 | 88.0 | 0.0 | 0.0 | 1.93 | 1.70 | 19.5 |
| fill-right | b3 | in | 20 | 326 | 15.5 | 10.16 | 0.05 | 2.40 | 19.2 | 34.1 | 0.0 | 167.3 | 0.0 | 0.0 | 4.53 | 2.90 | 21.0 |
| fill-right | b3 | out | 20 | 171 | 27.7 | 19.62 | 0.05 | 2.75 | 18.9 | 63.3 | 205.0 | 0.0 | 0.0 | 0.0 | 6.38 | 2.80 | 19.7 |
| fill-right | base | in | 20 | 322 | 15.0 | 9.25 | 0.70 | 2.60 | 19.2 | 32.2 | 3.0 | 171.8 | 0.0 | 0.0 | 6.46 | 4.50 | 18.6 |
| fill-right | base | out | 20 | 170 | 62.3 | 38.59 | 0.85 | 2.20 | 19.6 | 57.9 | 0.0 | 139.0 | 0.0 | 0.0 | 9.51 | 3.30 | 17.3 |
| half-left | b1 | in | 20 | 379 | 12.2 | 7.63 | 0.00 | 2.70 | 28.3 | 26.0 | 0.5 | 163.2 | 0.0 | 161.0 | 6.63 | 0.00 | 22.0 |
| half-left | b1 | out | 20 | 211 | 55.2 | 32.21 | 2.50 | 1.55 | 25.0 | 49.4 | 0.0 | 162.0 | 0.0 | 157.0 | 7.31 | 0.00 | 22.1 |
| half-left | b1+b2 | in | 20 | 386 | 12.4 | 7.49 | 1.00 | 2.70 | 31.0 | 26.4 | 23.0 | 160.8 | 0.0 | 156.0 | 2.71 | 0.00 | 21.2 |
| half-left | b1+b2 | out | 20 | 214 | 55.2 | 32.86 | 2.55 | 1.40 | 28.9 | 45.7 | 0.0 | 163.0 | 0.0 | 163.0 | 1.88 | 0.00 | 18.1 |
| half-left | b1+b2+lead16 | in | 20 | 365 | 12.7 | 7.97 | 0.00 | 2.80 | 26.9 | 17.9 | 84.3 | 96.8 | 0.0 | 150.0 | 2.68 | 0.00 | 21.2 |
| half-left | b1+b2+lead16 | out | 20 | 199 | 44.8 | 30.16 | 2.55 | 1.65 | 29.1 | 32.4 | 0.0 | 161.0 | 0.0 | 158.0 | 2.07 | 0.00 | 18.7 |
| half-left | b2 | in | 20 | 342 | 16.5 | 11.10 | 0.05 | 2.70 | 21.5 | 31.5 | 0.0 | 165.8 | 0.0 | 150.0 | 2.66 | 3.05 | 19.6 |
| half-left | b2 | out | 20 | 171 | 74.6 | 43.77 | 2.40 | 1.70 | 22.9 | 66.9 | 0.0 | 164.0 | 0.0 | 164.0 | 1.86 | 2.65 | 20.1 |
| half-left | b3 | in | 20 | 334 | 13.9 | 9.48 | 0.05 | 2.45 | 20.6 | 32.8 | 0.0 | 193.3 | 0.0 | 129.0 | 5.91 | 3.50 | 20.9 |
| half-left | b3 | out | 20 | 180 | 27.0 | 19.41 | 0.10 | 2.65 | 21.9 | 65.5 | 178.4 | -0.0 | 0.0 | 108.0 | 7.21 | 3.35 | 20.0 |
| half-left | base | in | 20 | 327 | 15.3 | 10.17 | 0.20 | 2.45 | 21.1 | 32.9 | 3.0 | 151.5 | 0.0 | 155.0 | 6.66 | 4.25 | 19.7 |
| half-left | base | out | 20 | 177 | 65.6 | 39.31 | 1.40 | 2.15 | 20.2 | 63.2 | 0.0 | 157.0 | 0.0 | 154.0 | 7.42 | 3.15 | 20.3 |
| half-right | b1 | in | 20 | 365 | 13.2 | 7.95 | 1.05 | 2.85 | 20.9 | 24.4 | 21.0 | 99.7 | 0.0 | 0.0 | 5.14 | 0.00 | 21.6 |
| half-right | b1 | out | 20 | 205 | 55.7 | 34.48 | 2.45 | 1.55 | 26.3 | 47.7 | 0.0 | 163.0 | 0.0 | 0.0 | 7.03 | 0.00 | 20.9 |
| half-right | b1+b2 | in | 20 | 359 | 13.4 | 8.08 | 1.00 | 3.00 | 23.9 | 26.2 | 18.0 | 161.6 | 0.0 | 0.0 | 2.51 | 0.00 | 19.9 |
| half-right | b1+b2 | out | 20 | 214 | 53.1 | 32.26 | 2.45 | 1.45 | 27.2 | 46.9 | 0.0 | 158.0 | 0.0 | 0.0 | 2.14 | 0.00 | 19.9 |
| half-right | b1+b2+lead16 | in | 20 | 350 | 13.4 | 8.34 | 0.55 | 2.80 | 24.7 | 15.9 | 61.3 | 95.9 | 0.0 | 0.0 | 2.57 | 0.00 | 20.7 |
| half-right | b1+b2+lead16 | out | 20 | 200 | 41.4 | 28.53 | 2.40 | 1.70 | 27.7 | 30.0 | 0.0 | 162.0 | 0.0 | 0.0 | 2.29 | 0.00 | 19.2 |
| half-right | b2 | in | 20 | 323 | 16.7 | 10.14 | 0.30 | 2.60 | 18.3 | 33.6 | 2.0 | 161.9 | 0.0 | 0.0 | 2.60 | 1.25 | 18.4 |
| half-right | b2 | out | 20 | 173 | 62.2 | 37.95 | 0.70 | 2.40 | 18.3 | 61.7 | 0.0 | 63.0 | 0.0 | 0.0 | 1.96 | 1.65 | 17.9 |
| half-right | b3 | in | 20 | 324 | 15.0 | 9.92 | 0.00 | 2.55 | 18.2 | 34.1 | 0.0 | 188.9 | 0.0 | 0.0 | 5.21 | 3.80 | 19.9 |
| half-right | b3 | out | 20 | 172 | 27.2 | 18.21 | 0.00 | 2.55 | 17.4 | 61.4 | 129.6 | -0.0 | 0.0 | 0.0 | 6.47 | 3.30 | 18.9 |
| half-right | base | in | 20 | 325 | 15.3 | 9.83 | 0.65 | 2.50 | 18.3 | 33.1 | 1.0 | 131.4 | 0.0 | 0.0 | 6.48 | 2.90 | 20.7 |
| half-right | base | out | 20 | 172 | 61.5 | 35.99 | 0.70 | 2.20 | 16.9 | 61.5 | 0.0 | 18.0 | 0.0 | 0.0 | 8.08 | 3.30 | 21.1 |

<h2 id="round-2">Round 2: B4 and a lead on hides only</h2>

b4: the panel set once per refresh at its target time, the browser still on the 120 Hz timer. leadhide: the lead on hides only.

| config | variant | dir | slides | dur ms | panel err | step err | stalls | doubles | b cad ms | b lag | gap max | over max | far in | far out | tick p95 | uneven | lat p50 |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| fill-left | b2 | in | 20 | 333 | 16.0 | 10.13 | 0.25 | 2.45 | 19.8 | 33.4 | 3.0 | 167.4 | 0.0 | 90.0 | 2.31 | 3.00 | 21.6 |
| fill-left | b2 | out | 20 | 186 | 74.8 | 39.96 | 1.85 | 1.65 | 22.2 | 64.9 | 1.0 | 186.0 | 0.0 | 162.0 | 1.41 | 2.95 | 19.0 |
| fill-left | b2+b4 | in | 20 | 354 | 13.2 | 8.38 | 0.80 | 2.75 | 21.3 | 32.0 | 2.0 | 183.9 | 0.0 | 40.0 | 1.31 | 3.50 | 22.9 |
| fill-left | b2+b4 | out | 20 | 205 | 79.4 | 40.16 | 2.35 | 1.50 | 20.6 | 59.2 | 1.0 | 162.0 | 0.0 | 163.0 | 0.65 | 2.40 | 20.3 |
| fill-left | b2+b4+leadhide+lead16 | in | 20 | 354 | 13.4 | 8.22 | 0.75 | 2.95 | 19.5 | 31.9 | 4.0 | 172.3 | 0.0 | 4.0 | 1.31 | 3.60 | 22.8 |
| fill-left | b2+b4+leadhide+lead16 | out | 20 | 194 | 59.5 | 35.79 | 1.60 | 1.80 | 22.6 | 39.5 | 1.0 | 166.0 | 0.0 | 162.0 | 0.85 | 2.50 | 19.3 |
| fill-left | b2+leadhide+lead16 | in | 20 | 335 | 16.4 | 10.59 | 0.15 | 2.70 | 19.9 | 34.5 | 2.0 | 174.9 | 0.0 | 2.0 | 2.29 | 2.90 | 22.2 |
| fill-left | b2+leadhide+lead16 | out | 20 | 184 | 51.1 | 33.29 | 1.00 | 2.30 | 22.7 | 44.3 | 1.0 | 120.0 | 0.0 | 114.0 | 1.63 | 2.05 | 20.0 |
| fill-left | b2+leadhide+lead24 | in | 20 | 339 | 17.0 | 12.05 | 0.05 | 2.55 | 26.8 | 33.0 | 2.0 | 158.2 | 0.0 | 119.0 | 4.10 | 3.75 | 21.6 |
| fill-left | b2+leadhide+lead24 | out | 20 | 187 | 38.9 | 28.78 | 0.95 | 2.30 | 25.5 | 31.2 | 1.0 | 147.0 | 0.0 | 272.0 | 3.62 | 2.05 | 22.5 |
| fill-left | b4 | in | 20 | 352 | 13.4 | 8.10 | 0.60 | 2.75 | 19.9 | 32.2 | 2.0 | 186.5 | 0.0 | 102.0 | 5.01 | 5.00 | 22.5 |
| fill-left | b4 | out | 20 | 205 | 75.0 | 39.74 | 2.20 | 1.75 | 20.0 | 55.5 | 1.0 | 172.0 | 0.0 | 76.0 | 7.33 | 4.50 | 20.1 |
| fill-left | base | in | 20 | 336 | 14.8 | 9.95 | 0.10 | 2.55 | 22.2 | 32.6 | 0.0 | 179.4 | 0.0 | 56.0 | 5.93 | 4.95 | 19.9 |
| fill-left | base | out | 20 | 187 | 69.0 | 39.05 | 1.30 | 1.70 | 22.8 | 63.2 | 1.0 | 166.0 | 0.0 | 148.0 | 10.44 | 4.10 | 20.5 |
| fill-right | b2 | in | 20 | 326 | 18.5 | 11.63 | 0.65 | 2.80 | 19.8 | 35.7 | 2.0 | 154.8 | 0.0 | 0.0 | 2.03 | 2.95 | 20.6 |
| fill-right | b2 | out | 20 | 172 | 65.1 | 39.99 | 1.10 | 2.45 | 18.7 | 63.2 | 0.0 | 110.0 | 0.0 | 0.0 | 1.38 | 2.15 | 18.5 |
| fill-right | b2+b4 | in | 20 | 340 | 14.1 | 8.49 | 0.90 | 2.90 | 17.9 | 33.4 | 2.0 | 172.7 | 0.0 | 0.0 | 1.21 | 3.60 | 22.3 |
| fill-right | b2+b4 | out | 20 | 192 | 78.8 | 40.66 | 1.75 | 1.85 | 17.2 | 57.0 | 0.0 | 132.0 | 0.0 | 0.0 | 0.63 | 1.20 | 20.6 |
| fill-right | b2+b4+leadhide+lead16 | in | 20 | 343 | 14.2 | 8.43 | 1.10 | 2.80 | 17.9 | 32.6 | 2.0 | 163.4 | 0.0 | 0.0 | 1.12 | 1.75 | 20.2 |
| fill-right | b2+b4+leadhide+lead16 | out | 20 | 178 | 56.4 | 35.31 | 1.75 | 2.05 | 17.8 | 35.1 | 0.0 | 135.0 | 0.0 | 0.0 | 0.69 | 1.80 | 20.3 |
| fill-right | b2+leadhide+lead16 | in | 20 | 325 | 17.8 | 11.19 | 0.35 | 2.90 | 19.3 | 34.2 | 3.0 | 163.1 | 0.0 | 0.0 | 1.89 | 1.90 | 19.4 |
| fill-right | b2+leadhide+lead16 | out | 20 | 162 | 41.9 | 30.10 | 0.65 | 2.45 | 19.2 | 39.5 | 0.0 | 100.0 | 0.0 | 0.0 | 2.11 | 2.15 | 19.2 |
| fill-right | b2+leadhide+lead24 | in | 20 | 330 | 17.4 | 10.78 | 0.40 | 2.80 | 18.0 | 33.4 | 2.0 | 130.2 | 0.0 | 0.0 | 2.01 | 1.45 | 20.3 |
| fill-right | b2+leadhide+lead24 | out | 20 | 161 | 29.4 | 22.62 | 0.55 | 2.60 | 18.3 | 27.4 | 0.0 | 124.0 | 0.0 | 0.0 | 1.93 | 1.20 | 18.8 |
| fill-right | b4 | in | 20 | 340 | 14.1 | 8.52 | 0.95 | 2.95 | 17.9 | 33.0 | 2.0 | 161.9 | 0.0 | 0.0 | 4.40 | 5.20 | 21.4 |
| fill-right | b4 | out | 20 | 191 | 76.4 | 39.40 | 1.65 | 1.80 | 17.0 | 56.7 | 0.0 | 145.0 | 0.0 | 0.0 | 6.45 | 3.20 | 19.7 |
| fill-right | base | in | 20 | 326 | 14.3 | 9.52 | 0.55 | 2.80 | 19.0 | 33.1 | 2.0 | 169.6 | 0.0 | 0.0 | 6.75 | 4.10 | 19.9 |
| fill-right | base | out | 20 | 172 | 63.2 | 40.46 | 1.60 | 2.30 | 19.5 | 61.2 | 0.0 | 90.0 | 0.0 | 0.0 | 8.62 | 4.60 | 19.8 |
| half-left | b2 | in | 20 | 334 | 17.2 | 10.95 | 0.15 | 2.75 | 19.9 | 34.4 | 2.0 | 157.4 | 0.0 | 6.0 | 1.87 | 2.65 | 22.5 |
| half-left | b2 | out | 20 | 180 | 67.4 | 39.29 | 1.45 | 2.10 | 20.6 | 64.9 | 0.0 | 142.0 | 0.0 | 142.0 | 1.26 | 1.30 | 21.3 |
| half-left | b2+b4 | in | 20 | 347 | 13.7 | 8.28 | 0.75 | 2.90 | 18.8 | 33.0 | 3.0 | 190.1 | 0.0 | 3.0 | 1.21 | 1.10 | 22.6 |
| half-left | b2+b4 | out | 20 | 194 | 71.3 | 38.66 | 2.30 | 1.50 | 19.9 | 59.0 | 0.0 | 129.0 | 0.0 | 109.0 | 0.68 | 0.95 | 20.9 |
| half-left | b2+b4+leadhide+lead16 | in | 20 | 343 | 14.0 | 9.50 | 0.85 | 2.70 | 19.4 | 32.9 | 59.0 | 141.5 | 0.0 | 3.0 | 1.17 | 0.35 | 23.7 |
| half-left | b2+b4+leadhide+lead16 | out | 20 | 181 | 59.6 | 35.24 | 1.70 | 1.95 | 19.5 | 39.1 | 0.0 | 124.0 | 0.0 | 99.0 | 0.57 | 0.25 | 21.8 |
| half-left | b2+leadhide+lead16 | in | 20 | 330 | 16.1 | 10.28 | 0.10 | 2.80 | 20.4 | 33.6 | 2.0 | 166.1 | 0.0 | 156.0 | 2.35 | 2.10 | 21.3 |
| half-left | b2+leadhide+lead16 | out | 20 | 163 | 51.6 | 34.92 | 1.50 | 2.25 | 22.0 | 45.4 | 0.0 | 168.0 | 0.0 | 168.0 | 1.88 | 1.35 | 20.1 |
| half-left | b2+leadhide+lead24 | in | 20 | 329 | 15.8 | 10.56 | 0.15 | 2.65 | 20.4 | 33.0 | 2.0 | 166.5 | 0.0 | 95.0 | 1.97 | 1.85 | 20.5 |
| half-left | b2+leadhide+lead24 | out | 20 | 159 | 44.0 | 31.76 | 1.80 | 2.25 | 24.9 | 34.0 | 0.0 | 168.0 | 0.0 | 168.0 | 2.17 | 2.30 | 19.0 |
| half-left | b4 | in | 20 | 350 | 13.6 | 8.30 | 0.70 | 2.85 | 18.3 | 32.3 | 3.0 | 140.6 | 0.0 | 113.0 | 4.71 | 3.25 | 22.5 |
| half-left | b4 | out | 20 | 197 | 75.3 | 40.79 | 2.45 | 1.55 | 20.3 | 58.0 | 0.0 | 209.0 | 0.0 | 116.0 | 6.22 | 3.45 | 20.5 |
| half-left | base | in | 20 | 334 | 15.0 | 9.92 | 0.25 | 2.55 | 20.6 | 32.9 | 2.0 | 128.9 | 0.0 | 116.0 | 6.95 | 5.50 | 21.2 |
| half-left | base | out | 20 | 183 | 68.5 | 39.64 | 2.20 | 1.90 | 22.4 | 64.4 | 0.0 | 159.0 | 0.0 | 159.0 | 8.03 | 5.10 | 20.5 |
| half-right | b2 | in | 20 | 324 | 17.5 | 11.32 | 0.40 | 2.65 | 18.9 | 35.8 | 2.0 | 204.8 | 0.0 | 0.0 | 1.83 | 1.25 | 21.2 |
| half-right | b2 | out | 20 | 175 | 63.6 | 36.60 | 0.50 | 2.25 | 17.9 | 63.5 | 0.0 | 8.0 | 0.0 | 0.0 | 2.05 | 0.85 | 20.8 |
| half-right | b2+b4 | in | 20 | 340 | 14.4 | 8.60 | 1.30 | 2.50 | 18.6 | 33.0 | 3.0 | 193.0 | 0.0 | 0.0 | 1.62 | 0.65 | 20.2 |
| half-right | b2+b4 | out | 20 | 189 | 78.1 | 40.49 | 1.80 | 1.80 | 17.3 | 58.8 | 0.0 | 140.0 | 0.0 | 0.0 | 0.60 | 1.00 | 21.2 |
| half-right | b2+b4+leadhide+lead16 | in | 20 | 343 | 14.2 | 8.41 | 1.20 | 2.75 | 16.8 | 34.1 | 4.0 | 146.9 | 0.0 | 0.0 | 0.55 | 0.20 | 23.7 |
| half-right | b2+b4+leadhide+lead16 | out | 20 | 178 | 62.6 | 36.93 | 0.85 | 2.15 | 16.7 | 39.4 | 0.0 | 128.0 | 0.0 | 0.0 | 0.44 | 0.15 | 23.0 |
| half-right | b2+leadhide+lead16 | in | 20 | 320 | 17.5 | 10.72 | 0.35 | 2.75 | 18.3 | 34.3 | 1.0 | 148.1 | 0.0 | 0.0 | 1.98 | 1.20 | 18.4 |
| half-right | b2+leadhide+lead16 | out | 20 | 161 | 45.4 | 31.73 | 0.55 | 2.65 | 18.8 | 42.0 | 0.0 | 138.0 | 0.0 | 0.0 | 1.27 | 0.95 | 18.9 |
| half-right | b2+leadhide+lead24 | in | 20 | 322 | 16.6 | 10.27 | 0.20 | 2.80 | 17.5 | 32.8 | 1.0 | 163.4 | 0.0 | 0.0 | 2.39 | 0.90 | 17.8 |
| half-right | b2+leadhide+lead24 | out | 20 | 161 | 30.8 | 24.38 | 0.60 | 2.40 | 19.1 | 28.4 | 0.0 | 156.0 | 0.0 | 0.0 | 2.53 | 1.30 | 19.1 |
| half-right | b4 | in | 20 | 343 | 14.2 | 8.28 | 1.10 | 2.90 | 17.2 | 33.3 | 2.0 | 172.0 | 0.0 | 0.0 | 4.57 | 2.90 | 21.3 |
| half-right | b4 | out | 20 | 191 | 76.1 | 40.23 | 1.70 | 1.80 | 17.8 | 58.3 | 0.0 | 108.0 | 0.0 | 0.0 | 5.81 | 2.40 | 22.3 |
| half-right | base | in | 20 | 326 | 14.7 | 9.64 | 0.75 | 2.50 | 18.3 | 33.2 | 2.0 | 161.4 | 0.0 | 0.0 | 6.60 | 4.70 | 21.1 |
| half-right | base | out | 20 | 172 | 62.4 | 37.49 | 1.00 | 2.15 | 18.6 | 58.6 | 0.0 | 163.0 | 0.0 | 0.0 | 8.61 | 3.55 | 19.3 |

<h2 id="round-3">Round 3: a lead on hides only, alone</h2>

| config | variant | dir | slides | dur ms | panel err | step err | stalls | doubles | b cad ms | b lag | gap max | over max | far in | far out | tick p95 | uneven | lat p50 |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| fill-left | base | in | 20 | 335 | 14.2 | 9.82 | 0.45 | 2.55 | 21.3 | 30.4 | 0.0 | 160.4 | 0.0 | 45.0 | 7.02 | 4.65 | 19.3 |
| fill-left | base | out | 20 | 189 | 67.8 | 38.61 | 0.95 | 1.95 | 21.1 | 63.6 | 1.0 | 116.0 | 0.0 | 117.0 | 10.13 | 3.30 | 21.0 |
| fill-left | leadhide+lead16 | in | 20 | 338 | 14.1 | 9.50 | 0.15 | 2.55 | 21.1 | 30.5 | 0.0 | 172.7 | 0.0 | 78.0 | 6.83 | 4.95 | 20.0 |
| fill-left | leadhide+lead16 | out | 20 | 180 | 50.0 | 32.19 | 1.20 | 2.30 | 21.8 | 40.7 | 1.0 | 150.0 | 0.0 | 121.0 | 6.73 | 3.65 | 19.7 |
| fill-left | leadhide+lead24 | in | 20 | 334 | 13.9 | 9.08 | 0.20 | 2.55 | 21.8 | 31.0 | 2.0 | 184.9 | 0.0 | 44.0 | 6.80 | 5.20 | 18.5 |
| fill-left | leadhide+lead24 | out | 20 | 176 | 35.4 | 23.63 | 1.20 | 2.35 | 21.9 | 29.4 | 1.0 | 151.0 | 0.0 | 152.0 | 5.94 | 4.50 | 19.5 |
| fill-left | leadhide+lead33 | in | 20 | 339 | 13.7 | 9.89 | 0.45 | 2.45 | 22.2 | 31.3 | 2.0 | 174.4 | 0.0 | 162.0 | 8.13 | 6.45 | 20.2 |
| fill-left | leadhide+lead33 | out | 20 | 172 | 25.5 | 24.06 | 1.30 | 2.55 | 23.8 | 19.6 | 1.0 | 218.0 | 0.0 | 147.0 | 6.53 | 3.90 | 20.4 |
| fill-right | base | in | 20 | 329 | 15.1 | 10.03 | 0.80 | 2.55 | 20.0 | 33.2 | 2.0 | 170.1 | 0.0 | 0.0 | 6.36 | 5.00 | 20.6 |
| fill-right | base | out | 20 | 174 | 63.8 | 38.06 | 1.35 | 2.15 | 19.8 | 61.0 | 0.0 | 127.0 | 0.0 | 0.0 | 7.97 | 3.70 | 20.0 |
| fill-right | leadhide+lead16 | in | 20 | 321 | 14.4 | 8.87 | 0.45 | 2.60 | 18.1 | 33.0 | 7.0 | 138.6 | 0.0 | 0.0 | 6.79 | 3.60 | 19.9 |
| fill-right | leadhide+lead16 | out | 20 | 162 | 45.5 | 32.71 | 0.80 | 2.50 | 19.3 | 40.7 | 0.0 | 145.0 | 0.0 | 0.0 | 7.29 | 3.15 | 20.8 |
| fill-right | leadhide+lead24 | in | 20 | 323 | 14.2 | 8.79 | 0.45 | 2.70 | 18.6 | 31.4 | 2.0 | 141.9 | 0.0 | 0.0 | 7.67 | 5.75 | 19.4 |
| fill-right | leadhide+lead24 | out | 20 | 166 | 29.1 | 20.95 | 0.70 | 2.55 | 19.9 | 24.9 | 0.0 | 171.0 | 0.0 | 0.0 | 7.83 | 3.35 | 18.6 |
| fill-right | leadhide+lead33 | in | 20 | 326 | 13.7 | 8.83 | 0.55 | 2.70 | 18.7 | 31.5 | 2.0 | 164.6 | 0.0 | 0.0 | 7.64 | 5.50 | 19.4 |
| fill-right | leadhide+lead33 | out | 20 | 162 | 15.3 | 13.42 | 0.80 | 1.30 | 20.3 | 12.7 | 0.0 | 133.0 | 0.0 | 0.0 | 9.17 | 4.15 | 19.4 |
| half-left | base | in | 20 | 340 | 14.1 | 9.68 | 0.15 | 2.60 | 20.8 | 32.5 | 0.0 | 173.2 | 0.0 | 71.0 | 6.98 | 5.25 | 20.6 |
| half-left | base | out | 20 | 178 | 71.8 | 41.38 | 2.00 | 1.80 | 22.6 | 65.3 | 0.0 | 161.0 | 0.0 | 150.0 | 9.17 | 5.70 | 20.8 |
| half-left | leadhide+lead16 | in | 20 | 332 | 14.6 | 9.59 | 0.10 | 2.50 | 19.9 | 32.8 | 0.0 | 171.5 | 0.0 | 2.0 | 6.52 | 3.95 | 20.2 |
| half-left | leadhide+lead16 | out | 20 | 162 | 52.1 | 34.21 | 1.60 | 1.95 | 23.2 | 46.2 | 0.0 | 160.0 | 0.0 | 138.0 | 7.55 | 3.25 | 20.4 |
| half-left | leadhide+lead24 | in | 20 | 330 | 14.9 | 10.28 | 0.45 | 2.70 | 20.4 | 31.9 | 2.0 | 175.2 | 0.0 | 156.0 | 7.10 | 4.55 | 20.0 |
| half-left | leadhide+lead24 | out | 20 | 161 | 38.7 | 26.64 | 1.20 | 2.20 | 21.4 | 31.2 | 0.0 | 151.0 | 0.0 | 168.0 | 6.11 | 4.20 | 20.9 |
| half-left | leadhide+lead33 | in | 20 | 329 | 13.9 | 9.71 | 0.25 | 2.35 | 21.0 | 30.3 | 1.0 | 160.8 | 0.0 | 107.0 | 7.19 | 4.55 | 19.1 |
| half-left | leadhide+lead33 | out | 20 | 161 | 25.5 | 22.00 | 1.55 | 1.75 | 23.6 | 18.0 | 0.0 | 163.0 | 0.0 | 129.0 | 6.51 | 3.70 | 19.6 |
| half-right | base | in | 20 | 325 | 15.1 | 9.71 | 0.65 | 2.75 | 19.0 | 32.6 | 2.0 | 166.7 | 0.0 | 0.0 | 6.76 | 5.45 | 20.6 |
| half-right | base | out | 20 | 174 | 62.1 | 36.93 | 0.90 | 2.15 | 18.1 | 59.6 | 0.0 | 107.0 | 0.0 | 0.0 | 9.01 | 5.35 | 19.5 |
| half-right | leadhide+lead16 | in | 20 | 323 | 14.7 | 9.54 | 0.50 | 2.75 | 18.5 | 32.3 | 2.0 | 168.8 | 0.0 | 0.0 | 7.49 | 5.45 | 18.6 |
| half-right | leadhide+lead16 | out | 20 | 163 | 41.9 | 28.57 | 0.50 | 2.60 | 18.9 | 38.1 | 0.0 | 142.0 | 0.0 | 0.0 | 8.18 | 3.80 | 19.8 |
| half-right | leadhide+lead24 | in | 20 | 326 | 15.0 | 9.32 | 0.65 | 2.75 | 18.4 | 32.7 | 2.0 | 149.5 | 0.0 | 0.0 | 6.78 | 4.60 | 20.3 |
| half-right | leadhide+lead24 | out | 20 | 161 | 29.7 | 21.84 | 0.60 | 2.60 | 19.2 | 25.5 | 0.0 | 98.0 | 0.0 | 0.0 | 7.85 | 3.40 | 19.2 |
| half-right | leadhide+lead33 | in | 20 | 325 | 14.5 | 9.37 | 0.65 | 2.55 | 18.9 | 32.6 | 2.0 | 164.5 | 0.0 | 0.0 | 7.08 | 4.80 | 19.1 |
| half-right | leadhide+lead33 | out | 20 | 162 | 17.1 | 14.77 | 0.85 | 1.50 | 19.6 | 13.7 | 0.0 | 98.0 | 0.0 | 0.0 | 7.83 | 3.45 | 20.6 |

<h2 id="verification">Verification: the shipped build against 533cd4a</h2>

The two builds side by side, after the change: `base` is 533cd4a with no prototype on, `hidelead33` is df4a88b's build. Run 23:02-23:09 UTC, nothing else on the screen. Hides: panel error 63-64 pt to 16-24 pt, step error 35-38 pt to 13-18 pt, browser lag 61-63 pt to 14-20 pt, slides 10-18 ms shorter; gap unchanged, far edge never in. Shows: unchanged within run to run noise. Costs as in round 3: stalls on fill hides 0.4-0.6 to 0.7-0.8 a slide, doubles on fill-left hides 1.9 to 2.4.

| config | variant | dir | slides | dur ms | panel err | step err | stalls | doubles | b cad ms | b lag | gap max | over max | far in | far out | tick p95 | uneven | lat p50 |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| fill-left | base | in | 20 | 329 | 14.9 | 10.17 | 0.15 | 2.55 | 22.4 | 30.6 | 0.0 | 162.5 | 0.0 | 167.0 | 5.68 | 4.65 | 19.0 |
| fill-left | base | out | 20 | 187 | 63.3 | 34.94 | 0.40 | 1.90 | 18.9 | 62.3 | 1.0 | 95.0 | 0.0 | 135.0 | 5.23 | 2.45 | 22.8 |
| fill-left | hidelead33 | in | 20 | 333 | 14.7 | 9.52 | 0.15 | 2.40 | 22.5 | 34.1 | 0.0 | 255.7 | 0.0 | 116.0 | 9.33 | 4.85 | 21.0 |
| fill-left | hidelead33 | out | 20 | 171 | 24.4 | 17.94 | 0.70 | 2.40 | 22.5 | 20.3 | 1.0 | 172.0 | 0.0 | 225.0 | 5.05 | 2.80 | 21.4 |
| fill-right | base | in | 20 | 327 | 15.7 | 10.08 | 0.70 | 2.80 | 19.3 | 33.2 | 4.0 | 189.0 | 0.0 | 0.0 | 4.49 | 3.45 | 20.0 |
| fill-right | base | out | 20 | 172 | 63.9 | 37.64 | 0.60 | 2.10 | 18.3 | 63.0 | 0.0 | 85.0 | 0.0 | 0.0 | 4.49 | 1.80 | 21.8 |
| fill-right | hidelead33 | in | 20 | 326 | 14.5 | 8.73 | 0.40 | 2.60 | 18.5 | 32.5 | 2.0 | 132.8 | 0.0 | 0.0 | 6.35 | 4.25 | 20.3 |
| fill-right | hidelead33 | out | 20 | 162 | 17.5 | 15.79 | 0.80 | 2.00 | 20.4 | 13.7 | 0.0 | 153.0 | 0.0 | 0.0 | 6.53 | 4.70 | 19.0 |
| half-left | base | in | 20 | 336 | 15.6 | 10.03 | 0.05 | 2.60 | 20.2 | 33.3 | 0.0 | 166.7 | 0.0 | 6.0 | 4.39 | 3.70 | 22.4 |
| half-left | base | out | 20 | 181 | 64.4 | 37.24 | 1.05 | 2.10 | 19.9 | 62.8 | 0.0 | 125.0 | 0.0 | 154.0 | 4.40 | 1.50 | 22.7 |
| half-left | hidelead33 | in | 20 | 337 | 15.0 | 10.21 | 0.15 | 2.60 | 20.2 | 32.3 | 0.0 | 157.4 | 0.0 | 146.0 | 6.74 | 5.05 | 20.8 |
| half-left | hidelead33 | out | 20 | 163 | 22.4 | 18.42 | 1.05 | 2.10 | 22.4 | 17.1 | 0.0 | 177.0 | 0.0 | 153.0 | 5.90 | 2.65 | 21.7 |
| half-right | base | in | 20 | 326 | 15.3 | 9.73 | 0.40 | 2.85 | 19.0 | 31.8 | 5.0 | 165.0 | 0.0 | 0.0 | 6.31 | 5.15 | 19.4 |
| half-right | base | out | 20 | 173 | 63.7 | 37.19 | 0.60 | 2.25 | 18.6 | 61.0 | 0.0 | 148.0 | 0.0 | 0.0 | 6.20 | 1.80 | 19.9 |
| half-right | hidelead33 | in | 20 | 326 | 16.0 | 10.56 | 0.70 | 2.55 | 19.8 | 32.9 | 3.0 | 175.9 | 0.0 | 0.0 | 5.85 | 4.80 | 19.4 |
| half-right | hidelead33 | out | 20 | 162 | 16.1 | 12.93 | 0.60 | 1.60 | 18.6 | 13.9 | 0.0 | 146.0 | 0.0 | 0.0 | 6.56 | 2.60 | 21.1 |

<h2 id="columns">Columns</h2>

Every number is per slide, then averaged over the slides of a configuration
(`max` columns are the worst slide's). Display frames are the panel display's
refreshes, from its display link:

- frames: refreshes from the press until the slide is over.
- panel err: how far the panel's revealed edge is from the curve's inner
  edge at that refresh's target time (pt, mean and max).
- stalls / doubles: refreshes where the curve moved (> 0.5 pt) and the panel
  didn't; refreshes where the panel moved more than 1.5 times the curve's step.
- b cadence: ms between the browser's seam edge changes (mean, max).
- b lag: how far the browser's seam edge is from the curve (pt, mean, max).
- gap / overlap: the desktop seen between panel and browser / the panel over
  the browser, worst pt and pt x frames.
- far: how far the browser's far edge moved from where it should stay (pt);
  far in: toward the sidebar (what the far edge covered shows), far out: away
  from it (past the screen's edge for a window that fills it); far in f: frames in.
- tick: a slide tick's length, ms p50/p95/max; ax: its time in Accessibility.
- step err: how far the panel's step at a refresh is from the curve's step (pt, mean).
- ticks/frame: the usual number of slide ticks between two refreshes; no tick:
  refreshes with none; uneven: refreshes with a count other than the usual.
- missed: refreshes the trace's own display link missed (gaps over 1.5x).
- latency: a glide call's return to its frame being seen, ms p50 / p95.

The panel's edge is what betterlink had set when the refresh's callback ran
(it shows at that refresh or the next); the browser's is what the window
server had then. Both are sampled in the same callback.
