#!/bin/bash
# Drives sidebar shows and hides for the motion trace (`MotionTrace`,
# scripts/motion-report.py) on a throwaway browser and a dev build, so runs
# of each build are measured the same way.
#
#   scripts/motion-run.sh <state dir> chrome <fill|half>   # (re)starts the throwaway browser
#   scripts/motion-run.sh <state dir> app [app path]   # (re)starts dist/betterlink.app, or another build
#   scripts/motion-run.sh <state dir> side <left|right>
#   scripts/motion-run.sh <state dir> cycle <label> <runs>  # runs hides and runs shows
#   scripts/motion-run.sh <state dir> stop
#
# The state dir holds BETTERLINK_HOME (home/) and the pids of what this
# script started; it only ever terminates those. The browser is Chrome for
# Testing from Playwright's cache with its own temporary profile: no
# installed betterlink attaches to it, and the dev build attaches to it alone
# (BETTERLINK_TRACE_ATTACH). A slide's variant column names the build's
# motion (its hide lead); to compare builds, label the runs (cycle <label>).
set -euo pipefail
S=${1:?state dir}; shift
mkdir -p "$S/home/motion"
export BETTERLINK_HOME="$S/home"
ROOT=$(cd "$(dirname "$0")/.." && pwd)
APP="$ROOT/dist/betterlink.app"
CLI="$APP/Contents/Helpers/betterlink"
CFT=$(ls -d "$HOME"/Library/Caches/ms-playwright/chromium-*/chrome-mac*/"Google Chrome for Testing.app" | tail -1)
CFT_BIN="$CFT/Contents/MacOS/Google Chrome for Testing"
BUNDLE=com.google.chrome.for.testing

alive() { [ -f "$1" ] && kill -0 "$(cat "$1")" 2>/dev/null; }

window_of() { # the throwaway browser's front normal window number
  osascript -l JavaScript -e "ObjC.import('CoreGraphics');ObjC.import('Foundation');
    var a=ObjC.deepUnwrap(ObjC.castRefToObject(\$.CGWindowListCopyWindowInfo(1|16,0)));
    var w=a.filter(x=>x.kCGWindowOwnerPID==$1&&x.kCGWindowLayer==0&&x.kCGWindowBounds.Height>200);
    w.length?w[0].kCGWindowNumber:''"
}

case "${1:?command}" in
chrome)
  layout=${2:?fill|half}
  if alive "$S/chrome.pid"; then kill "$(cat "$S/chrome.pid")"; sleep 2; fi
  read -r W H < <(osascript -l JavaScript -e 'ObjC.import("AppKit");var v=$.NSScreen.mainScreen.visibleFrame;v.size.width+" "+v.size.height')
  [ "$layout" = half ] && W=$((W / 2))
  rm -rf "$S/profile"; mkdir -p "$S/profile"
  "$CFT_BIN" --user-data-dir="$S/profile" --no-first-run --no-default-browser-check --disable-search-engine-choice-screen \
    --window-position=0,0 --window-size="$W,$H" --new-window about:blank >/dev/null 2>&1 &
  echo $! > "$S/chrome.pid"
  for _ in $(seq 40); do n=$(window_of "$(cat "$S/chrome.pid")"); [ -n "$n" ] && break; sleep 0.25; done
  echo "${n:?no window}" > "$S/window"
  echo "browser pid $(cat "$S/chrome.pid") window $n ($layout ${W}x$H)"
  ;;
app)
  APP=${2:-$APP}; CLI="$APP/Contents/Helpers/betterlink"
  if alive "$S/app.pid"; then kill "$(cat "$S/app.pid")"; sleep 2; fi
  # Started from this shell, not with `open`: macOS then asks this shell's app (the terminal) for
  # Accessibility, which a dev build, ad hoc signed and sharing the release's bundle id, can't be given
  # beside an installed betterlink.
  BETTERLINK_TRACE=1 BETTERLINK_TOUR=off BETTERLINK_TRACE_ATTACH=$BUNDLE \
    nohup "$APP/Contents/MacOS/Betterlink" >"$S/app.out" 2>&1 &
  echo $! > "$S/app.pid"
  sleep 3
  "$CLI" sidebar settings set --enabled on --shown on --width 280 >/dev/null
  echo "app pid $(cat "$S/app.pid") $APP"
  ;;
side)
  "$CLI" sidebar settings set --side "${2:?left|right}" >/dev/null; sleep 1.5
  ;;
cycle)
  label=${2:?label}; runs=${3:-20}
  printf '%s' "$label" > "$S/home/motion/label"
  n=$(cat "$S/window")
  for _ in $(seq "$runs"); do
    for _ in 1 2; do
      notifyutil -s io.betterlink.trace.toggle "$n"; notifyutil -p io.betterlink.trace.toggle
      sleep 0.9
    done
  done
  ;;
stop)
  alive "$S/app.pid" && kill "$(cat "$S/app.pid")" || true
  alive "$S/chrome.pid" && kill "$(cat "$S/chrome.pid")" || true
  ;;
esac
