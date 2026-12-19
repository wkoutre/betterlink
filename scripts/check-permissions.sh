#!/bin/bash
# Prints whether a betterlink build has Full Disk Access and Accessibility, as
# macOS itself answers the app (Betterlink --permissions), and fails unless it
# has both. Opens no window. It only starts a build macOS can match to the
# installed betterlink: asking for any other makes macOS record a refusal under
# betterlink's name.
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
team() { codesign -dv "$1" 2>&1 | sed -n 's/^TeamIdentifier=//p'; }
if grep -q '^Signature=adhoc' <<< "$signature"; then
  echo "This build is ad-hoc signed, so it can't share the installed betterlink's permissions. Once per Mac: scripts/setup-dev-signing.sh, then build again." >&2; exit 1
fi
installed=/Applications/betterlink.app
if [ -d "$installed" ] && [ "$(team "$installed")" != "$(team "$app")" ]; then
  echo "This build is signed by team $(team "$app") and $installed by team $(team "$installed"), so they can't share permissions." >&2; exit 1
fi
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
status=0
for list in "Full Disk Access" "Accessibility"; do
  if grep -qx "$list: granted" "$out"; then continue; fi
  status=1
  echo "Repair: System Settings › Privacy & Security › $list (each permission has its own list). Remove betterlink with −, then add $installed with + and turn it on." >&2
done
exit $status
