# Motion lab test plan (prototype, not shipped)

`scripts/motion-lab.swift` tries three sidebar show/hide motions on one real
browser window and measures each the same way. This is the plan a Mac session
follows. It moves only windows of a throwaway browser instance it starts
itself, and quits only that instance.

## Rules

- Never quit or restart the person's own Chrome, Brave or Dia, and never move
  their windows. The lab's `--browser chrome|brave|dia` starts a separate
  instance with a temporary profile and terminates only that process.
- Change no system settings. If the lab says Accessibility or Screen Recording
  is missing for the app you run it from, skip what needs it and report that.
- No betterlink settings are read or written; the lab doesn't use the app.
- One build at a time on the Mac: if another `swift build` is running, wait.
- Keep the screen awake while you test: `caffeinate -d -t 3600 &`.

## Setup

```
cd <betterlink checkout>
git fetch origin claude/project-thread-wr6yqv
git worktree add -f /tmp/motion-lab-wt FETCH_HEAD   # leaves the main checkout alone
cd /tmp/motion-lab-wt
mkdir -p .build && swiftc -O scripts/motion-lab.swift -o .build/motion-lab
```

If it doesn't compile, fix it minimally (it was written without a Mac
compiler), commit, and push to `claude/project-thread-wr6yqv`.

Results go to `OUT=/Volumes/Storage/Projects/motion-lab-results/<hostname>`
on MAC-MINI-24, or `~/Projects/motion-lab-results/<hostname>` on MAC-MINI-16.

## Runs

Each config shows and hides the sidebar `--runs` times (left side, 280 pt,
the 0.22 s slide). Run them one after another, never two at once:

```
L=.build/motion-lab; R="--runs 20 --out $OUT"
for b in chrome brave dia; do
  $L --mode glide   --browser $b $R
  $L --mode cdp     --browser $b $R
  $L --mode standin --browser $b --cut middle $R
done
$L --mode standin --browser chrome --cut translate $R
$L --mode standin --browser chrome --cut crop $R
$L --mode glide   --browser chrome --fill $R
$L --mode cdp     --browser chrome --fill $R
$L --mode standin --browser chrome --fill $R
$L --mode glide   --browser chrome --side right $R
$L --mode cdp     --browser chrome --side right $R
```

Dia: if launching `Dia.app/Contents/MacOS/Dia --user-data-dir=…` doesn't
give a separate instance (the lab says it found no window, or a window opens
in the person's Dia instead), skip Dia and say so. Don't touch the person's
Dia windows.

## Recordings

For each of chrome glide, cdp, standin middle, translate and crop, and brave
glide, cdp and standin, record a short video while 3 runs play:

```
screencapture -v -V 8 -x $OUT/<label>.mov & sleep 1; $L --mode … --runs 3 --out $OUT/rec; wait
```

## Report

Send back: each config's printed summary line (show and hide), anything that
failed or was skipped and why, the macOS version, the display refresh rate,
and the folder with the .mov, .csv, .json and .png files.

What the numbers mean: `start` is press to the first frame that moves;
`edge lag` is how far the browser's edge trails the slide's curve (glide and
cdp only: it is the jitter); `stalls` are ticks the curve moved but the
browser didn't; `far edge` is how far the edge that should stay put moved;
`missed ticks` are display refreshes the lab itself missed; for standin,
`capture` is the picture's time, `repaint` how long the browser took to paint
at its new size, and `pop` the share of pixels that change when the picture
gives way to the real browser.
