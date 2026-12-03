#!/bin/sh
# Signs dist/betterlink.app with a certificate: its nested parts innermost
# first, then the app, with the hardened runtime and the entitlements each part
# needs. One sequence for both uses:
#
#   scripts/sign.sh "<identity>" --release   releases (scripts/release.sh): adds
#       the secure timestamp notarization needs; any failure stops the release.
#   scripts/sign.sh "<identity>"             local builds (`make build`, Makefile
#       DEV_SIGN_IDENTITY, a Developer ID identity): macOS matches a Developer
#       ID signature by bundle id and team, which stay the same across
#       rebuilds, so it keeps the app's permissions. If signing fails, the
#       app is signed ad hoc again so it still runs, and macOS will ask for
#       its permissions again.
#   scripts/sign.sh "<identity>" --strict    the local signing alone, failing on
#       the first error (what the local mode runs).
set -eu
SELF=$(cd "$(dirname "$0")" && pwd)/$(basename "$0")
cd "$(dirname "$SELF")/.."
ID=$1
MODE=${2:-}
APP=dist/betterlink.app
# No secure timestamp for a local build: getting one asks Apple's server, so
# an offline build would fail to sign.
TS=--timestamp=none
if [ "$MODE" = --release ]; then TS=--timestamp; fi
APPEX="$APP/Contents/PlugIns/betterlink-tabs.appex"

# The app group the app and its Safari extension share (SafariRelay): the
# certificate's team id, then the app's bundle id. The team is the one in
# parentheses in the identity's name.
team() {
  security find-identity -v -p codesigning 2>/dev/null | grep -F "$ID" | sed -n 's/.*(\([A-Z0-9]\{10\}\))".*/\1/p' | head -1
}

# Writes <base entitlements> plus the app group to a temporary file, prints its path.
with_group() {
  out=$(mktemp -t betterlink-entitlements)
  cp "$1" "$out"
  /usr/libexec/PlistBuddy -c "Add :com.apple.security.application-groups array" \
    -c "Add :com.apple.security.application-groups:0 string $2.com.wkoutre.betterlink" "$out" >/dev/null
  echo "$out"
}

sign() {
  # Sparkle comes signed by its own team; the hardened runtime only loads code
  # from betterlink's team, so sign its parts again, innermost first.
  SPARKLE="$APP/Contents/Frameworks/Sparkle.framework/Versions/B"
  for part in "$SPARKLE/XPCServices/Installer.xpc" "$SPARKLE/Autoupdate" "$SPARKLE/Updater.app"; do
    if [ -e "$part" ]; then codesign --force $TS --options runtime --sign "$ID" "$part"; fi
  done
  if [ -e "$SPARKLE/XPCServices/Downloader.xpc" ]; then
    codesign --force $TS --options runtime --preserve-metadata=entitlements \
      --sign "$ID" "$SPARKLE/XPCServices/Downloader.xpc"
  fi
  codesign --force $TS --options runtime --sign "$ID" "$APP/Contents/Frameworks/Sparkle.framework"
  # The nested command first (a Bun executable: it needs JIT entitlements), then
  # the app (JavaScriptCore runs config.ts in-process and needs allow-jit).
  codesign --force $TS --options runtime \
    --entitlements scripts/cli.entitlements \
    --sign "$ID" "$APP/Contents/Helpers/betterlink"
  # The Tabs host a browser launches over native messaging: plain Swift, no entitlements.
  codesign --force $TS --options runtime \
    --sign "$ID" "$APP/Contents/Helpers/betterlink-tabhost"
  TEAM=$(team)
  if [ -z "$TEAM" ]; then echo "No team id in the name of signing identity $ID." >&2; return 1; fi
  APPEX_ENT=$(with_group scripts/safari-extension.entitlements "$TEAM")
  APP_ENT=$(with_group scripts/app.entitlements "$TEAM")
  # Safari's app extension: sandboxed, in the app group with the app.
  codesign --force $TS --options runtime \
    --entitlements "$APPEX_ENT" \
    --sign "$ID" "$APPEX"
  codesign --force $TS --options runtime \
    --entitlements "$APP_ENT" \
    --sign "$ID" "$APP"
  rm -f "$APPEX_ENT" "$APP_ENT"
  codesign --verify --deep --strict --verbose=2 "$APP"
}

if [ "$MODE" = --release ] || [ "$MODE" = --strict ]; then
  sign
# A separate process, so `set -e` stops at the first failed step (it doesn't
# apply inside a function run as an `if` condition).
elif sh "$SELF" "$ID" --strict; then
  echo "Signed $APP with $ID"
else
  echo "Couldn't sign $APP with $ID (is the keychain locked?). Signing it ad hoc instead: it runs, but macOS will ask for its permissions again, and Safari's extension can't reach it." >&2
  # --deep signs the nested parts without entitlements: the app extension
  # needs its sandbox back, then the app is sealed around it again.
  codesign --force --deep --sign - "$APP"
  codesign --force --sign - --entitlements scripts/safari-extension.entitlements "$APPEX"
  codesign --force --sign - "$APP"
fi
