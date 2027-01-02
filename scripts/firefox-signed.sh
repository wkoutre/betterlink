#!/bin/sh
# Puts a Mozilla-signed copy of the Firefox add-on where the Makefile looks for
# it (browser-extension/firefox/signed/betterlink-tabs-firefox-<version>.xpi),
# so the release build carries an add-on release Firefox will keep.
# Usage: scripts/firefox-signed.sh        (the release workflow runs it)
#
# Mozilla signs each add-on version once: a second upload of the same version
# is refused. So a signed file is reused, not signed again (and the add-on's
# files change only with its version: browser-extension/tests/package.test.mjs
# fails otherwise):
#   1. already in signed/  -> nothing to do
#   2. an earlier GitHub Release carries it as an asset -> download it
#   3. with AMO_JWT_ISSUER and AMO_JWT_SECRET set, ask Mozilla about this
#      version (scripts/amo-version.py): signed -> download it; uploaded but
#      not approved yet (an earlier run timed out waiting) -> warn, ship
#      unsigned, a later run picks it up; unknown -> sign it now
#      (scripts/package-firefox.sh)
# The release uploads a signed file as an asset for the next run to reuse.
# Without a key and without an earlier signed copy it warns and exits 0: the
# app then carries the unsigned add-on, as before.
# Needs gh (GH_TOKEN) for step 2 and npx for step 3.
set -eu
cd "$(dirname "$0")/.."

version="$(python3 -c 'import json; print(json.load(open("browser-extension/firefox/manifest.json"))["version"])')"
name="betterlink-tabs-firefox-$version.xpi"
dir="browser-extension/firefox/signed"
target="$dir/$name"
mkdir -p "$dir"

if [ -f "$target" ]; then
  echo "Signed add-on $version is already in $dir."
  exit 0
fi

repo="${GITHUB_REPOSITORY:-wkoutre/betterlink}"
if command -v gh >/dev/null 2>&1; then
  for tag in $(gh release list --repo "$repo" --limit 30 --exclude-drafts --json tagName --jq '.[].tagName' 2>/dev/null); do
    if gh release view "$tag" --repo "$repo" --json assets --jq '.assets[].name' 2>/dev/null | grep -qx "$name"; then
      gh release download "$tag" --repo "$repo" --pattern "$name" --dir "$dir" --clobber
      echo "Reused the signed add-on $version from $tag."
      exit 0
    fi
  done
fi

if [ -z "${AMO_JWT_ISSUER:-}" ] || [ -z "${AMO_JWT_SECRET:-}" ]; then
  echo "::warning::No signed Firefox add-on $version and no AMO_JWT_ISSUER/AMO_JWT_SECRET: the app carries the unsigned add-on."
  exit 0
fi

guid="$(python3 -c 'import json; print(json.load(open("browser-extension/firefox/manifest.json"))["browser_specific_settings"]["gecko"]["id"])')"
if ! state="$(python3 scripts/amo-version.py "$guid" "$version" "$target")"; then
  echo "::warning::Could not ask Mozilla about Firefox add-on $version (see above): the app carries the unsigned add-on."
  exit 0
fi
case "$state" in
  signed)
    echo "Downloaded the add-on $version Mozilla signed: $target"
    exit 0 ;;
  pending)
    echo "::warning::Mozilla has Firefox add-on $version but has not signed it yet: the app carries the unsigned add-on; a later release picks up the signed one."
    exit 0 ;;
esac

out="$(mktemp -d)"
# A refused signing must not stop the app's release: warn, ship unsigned.
if ! xpi="$(scripts/package-firefox.sh "$out")"; then
  rm -rf "$out"
  echo "::warning::Mozilla did not sign Firefox add-on $version (see above): the app carries the unsigned add-on."
  exit 0
fi
mv "$xpi" "$target"
rm -rf "$out"
echo "Mozilla signed add-on $version: $target"
