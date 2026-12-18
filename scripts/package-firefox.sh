#!/bin/sh
# Packs the Tabs extension as a Firefox (and Zen) add-on.
# Usage: scripts/package-firefox.sh [out-dir]   (default: dist)
# Writes <out-dir>/betterlink-tabs-firefox-<version>.xpi and prints its path.
#
# The add-on is browser-extension/firefox/manifest.json at the root, its
# background page under firefox/, and the Chromium extension's bridge.js,
# reconnect.js and icons beside them. Release Firefox installs only a file
# Mozilla has signed: with AMO_JWT_ISSUER and AMO_JWT_SECRET set (an
# addons.mozilla.org API key), the file is sent to Mozilla to be signed as an
# unlisted add-on and the signed copy replaces it.
#
# web-ext 8.3 to 8.8 uploaded the file as "blob" under the runner's Node
# (undici 7), so AMO refused it as "Unsupported file type"; 8.9 and later name it.
set -eu
cd "$(dirname "$0")/.."
out="${1:-dist}"
mkdir -p "$out"
out="$(cd "$out" && pwd)"
stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT

version="$(python3 -c 'import json; print(json.load(open("browser-extension/firefox/manifest.json"))["version"])')"
mkdir -p "$stage/firefox"
cp browser-extension/firefox/manifest.json "$stage/manifest.json"
cp browser-extension/firefox/background.html browser-extension/firefox/firefox-background.js "$stage/firefox/"
cp browser-extension/bridge.js browser-extension/acts.js browser-extension/previews.js browser-extension/reconnect.js "$stage/"
cp -R browser-extension/icons "$stage/icons"

xpi="$out/betterlink-tabs-firefox-$version.xpi"
rm -f "$xpi"
(cd "$stage" && zip -q -r -X "$xpi" manifest.json bridge.js acts.js previews.js reconnect.js firefox icons)

if [ -n "${AMO_JWT_ISSUER:-}" ] && [ -n "${AMO_JWT_SECRET:-}" ]; then
  signed="$(mktemp -d)"
  npx --yes web-ext@10.8.0 sign --source-dir "$stage" --artifacts-dir "$signed" --channel unlisted \
    --api-key "$AMO_JWT_ISSUER" --api-secret "$AMO_JWT_SECRET" >&2
  found="$(find "$signed" -name '*.xpi' | head -n 1)"
  [ -n "$found" ] || { echo "Mozilla returned no signed add-on." >&2; exit 1; }
  mv "$found" "$xpi"
  rm -rf "$signed"
fi
echo "$xpi"
