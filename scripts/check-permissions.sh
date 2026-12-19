#!/bin/bash
# Prints whether a betterlink build has Full Disk Access and Accessibility, as
# macOS itself answers the app (Betterlink --permissions), and fails unless it
# has both. Opens no window and changes no setting.
#
#   scripts/check-permissions.sh [app]     default: dist/betterlink.app
set -euo pipefail
cd "$(dirname "$0")/.."
app=${1:-dist/betterlink.app}
[ -d "$app" ] || { echo "No app at $app (make build)" >&2; exit 1; }
app=$(cd "$app" && pwd)
LSREGISTER=/System/Library/Frameworks/CoreServices.framework/Versions/A/Frameworks/LaunchServices.framework/Versions/A/Support/lsregister
out=$(mktemp)
finish() {
  rm -f "$out"
  # Opening a build registers it as a browser; links must keep going to the
  # installed copy (CONTRIBUTING.md).
  case "$app" in /Applications/*) ;; *) "$LSREGISTER" -u "$app" >/dev/null 2>&1 || true ;; esac
}
trap finish EXIT

signature=$(codesign -dvvv "$app" 2>&1 | grep -E '^(CDHash|Signature|TeamIdentifier)=' || true)
echo "$signature"
# An older copy would start as the app instead. (Into a variable: grep -q would
# end the pipe early, which pipefail counts as a failure.)
knows=$(strings "$app/Contents/MacOS/Betterlink" | grep -c 'Start --permissions with open' || true)
if [ "$knows" = 0 ]; then
  echo "This copy of betterlink is too old to say (no --permissions)." >&2; exit 1
fi
# Not open -W: it fails when the app has already quit by the time it waits.
open -n --stdout "$out" "$app" --args --permissions
for _ in $(seq 1 100); do
  if grep -q '^Accessibility: ' "$out"; then break; fi
  sleep 0.1
done
[ -s "$out" ] || { echo "The app didn't answer within 10 seconds." >&2; exit 1; }
cat "$out"
if ! grep -qx 'Full Disk Access: granted' "$out" || ! grep -qx 'Accessibility: granted' "$out"; then
  if grep -q '^Signature=adhoc' <<< "$signature"; then
    echo "This build is ad-hoc signed, so it can't share the installed betterlink's permissions (scripts/setup-dev-signing.sh)." >&2
  else
    echo "Remove betterlink from the list in System Settings › Privacy & Security with −, then add /Applications/betterlink.app again." >&2
  fi
  exit 1
fi
