#!/bin/bash
# Once per Mac: puts the Developer ID certificate in the login keychain, so
# every `make build` after it is signed as releases are and macOS keeps the
# permissions betterlink has (Full Disk Access, Accessibility) from build to
# build. Without it each build is ad-hoc signed, which macOS sees as a new app.
#
#   bash scripts/setup-dev-signing.sh <Developer ID .p12>
#
# The .p12 is the certificate with its private key, exported from Keychain
# Access on the Mac that has it (RELEASING.md, part 1, step 5). macOS asks for
# the .p12's password, then once for your Mac login password: choose Always
# Allow, so later builds sign without asking.
set -euo pipefail
die() { printf '%s\n' "$*" >&2; exit 1; }
KEYCHAIN="$HOME/Library/Keychains/login.keychain-db"
# Apple's public Developer ID G2 certificate. A .p12 rarely holds it, and
# without it macOS doesn't trust the identity.
G2_URL=https://www.apple.com/certificateauthority/DeveloperIDG2CA.cer
G2_SHA256=f16cd3c54c7f83cea4bf1a3e6a0819c8aaa8e4a1528fd144715f350643d2df3a

identity() { security find-identity -v -p codesigning 2>/dev/null | grep -m1 '"Developer ID Application: ' | awk '{print $2}' || true; }

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

if [ -z "$(identity)" ]; then
  P12=${1:-}
  [ -n "$P12" ] || die "Usage: bash scripts/setup-dev-signing.sh <Developer ID .p12>"
  [ -f "$P12" ] || die "No file at $P12"
  curl -fsSL "$G2_URL" -o "$work/g2.cer"
  echo "$G2_SHA256  $work/g2.cer" | shasum -a 256 -c - >/dev/null || die "Apple's intermediate certificate isn't the one expected; nothing was installed."
  # Fails when it is already there, which is fine: identity() below decides.
  security import "$work/g2.cer" -k "$KEYCHAIN" >/dev/null 2>&1 || true
  # -x: the private key can't be exported from this Mac again.
  # -T: codesign may use it. No -P, so macOS asks for the password itself.
  security import "$P12" -k "$KEYCHAIN" -x -T /usr/bin/codesign >/dev/null || die "The .p12 wasn't imported (wrong password?)."
elif [ -n "${1:-}" ]; then
  echo "This Mac already has a Developer ID, so $1 was not imported."
fi
ID=$(identity)
[ -n "$ID" ] || die "No valid Developer ID Application identity in the keychain. Check that the .p12 was exported with its private key."

# Signs something now, so macOS asks about the key while a person is here.
echo "If macOS asks about the key, enter your Mac login password and choose Always Allow."
cp /usr/bin/true "$work/signed"
codesign --force --timestamp=none --sign "$ID" "$work/signed" 2>/dev/null || die "codesign couldn't use the key."
team() { codesign -dv "$1" 2>&1 | sed -n 's/^TeamIdentifier=//p'; }
TEAM=$(team "$work/signed")
if [ -d /Applications/betterlink.app ] && [ "$(team /Applications/betterlink.app)" != "$TEAM" ]; then
  die "make build signs with the first Developer ID in the keychain, which is team $TEAM's, but /Applications/betterlink.app is signed by team $(team /Applications/betterlink.app), so they can't share permissions. Remove that certificate and run this again with the right .p12."
fi
echo "Ready: make build now signs for team $TEAM. If you copied a .p12 here, you can delete it."
