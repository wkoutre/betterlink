#!/bin/bash
# Which version the release workflow ships HEAD as, in GITHUB_OUTPUT form:
#   sha=<HEAD>
#   version=X.Y.Z
#   shipped=true|false   (true: that version is already a published release)
#
# The version lives in the tags, not in a commit (RELEASING.md):
#   - HEAD already has a vX.Y.Z tag: that version (a rerun, or a queued run
#     whose changes an earlier release already shipped)
#   - Info.plist's version is above every tag: that version (a PR raised it
#     with scripts/set-version.sh minor, major or X.Y.Z)
#   - otherwise: the newest tag's patch plus one
#
# Pushes nothing and changes nothing. Needs the tags (fetch-depth: 0) and,
# for shipped, gh signed in (GH_TOKEN); without gh, shipped is false.
#   scripts/release-version.sh              HEAD of this clone
#   scripts/release-version.sh --self-test  its own cases, in a scratch repo
set -euo pipefail
cd "$(dirname "$0")/.."

newest() { sort -t. -k1,1n -k2,2n -k3,3n | tail -1; }

# Prints the version for HEAD of the repo in the current directory.
pick_version() {
  local tag current last
  for tag in $(git tag --points-at HEAD -l 'v*'); do
    if [[ $tag =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]]; then echo "${tag#v}"; return; fi
  done
  current=$(perl -0ne 'print $1 if m{<key>CFBundleShortVersionString</key>\s*<string>([^<]*)</string>}' Info.plist)
  [[ $current =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "Info.plist: can't read CFBundleShortVersionString ($current)." >&2; exit 1; }
  # Every release tag, merged or not: a version is never reused.
  last=$(git tag -l 'v*' | grep -E '^v[0-9]+\.[0-9]+\.[0-9]+$' | sed 's/^v//' | newest || true)
  if [ -z "$last" ]; then
    echo "$current"
  elif [ "$current" != "$last" ] && [ "$(printf '%s\n%s\n' "$current" "$last" | newest)" = "$current" ]; then
    echo "$current"
  else
    IFS=. read -r major minor patch <<<"$last"
    echo "$major.$minor.$((patch + 1))"
  fi
}

self_test() {
  local dir fails=0
  dir=$(mktemp -d)
  trap 'rm -rf "$dir"' RETURN
  (
    failed=0
    cd "$dir"
    git init -q
    git config user.email t@example.com
    git config user.name t
    git config commit.gpgsign false
    git config tag.gpgsign false
    plist() { printf '<plist><dict><key>CFBundleShortVersionString</key>\n<string>%s</string></dict></plist>\n' "$1" > Info.plist; }
    commit() { git add -A && git commit -qm "$1"; }
    expect() {
      local got
      got=$(pick_version)
      if [ "$got" = "$2" ]; then echo "ok: $1"; else echo "FAIL: $1: got $got, want $2"; failed=1; fi
    }
    plist 0.1.0; commit first
    expect "no tags: Info.plist's version" 0.1.0
    git tag v0.1.0
    expect "HEAD tagged: that version" 0.1.0
    echo a > a; commit "a change"
    expect "tagged Info.plist: next patch" 0.1.1
    git tag v0.1.1; echo b > b; commit "b change"; git tag v0.1.2; echo c > c; commit "c change"
    expect "floor below the tags: newest tag plus one" 0.1.3
    git tag v0.1.10 HEAD~1
    expect "tags compare as numbers, not text" 0.1.11
    plist 0.2.0; commit "minor"
    expect "a PR raised the floor: that version" 0.2.0
    git tag v0.2.0; echo d > d; commit "d change"
    expect "after the raised floor ships: its patch plus one" 0.2.1
    git tag not-a-version
    expect "other tags don't count" 0.2.1
    exit $failed # every case counts: set -e is off left of ||
  ) || fails=1
  return $fails
}

if [ "${1:-}" = "--self-test" ]; then
  self_test
  exit
fi

sha=$(git rev-parse HEAD)
version=$(pick_version)
shipped=false
if command -v gh >/dev/null 2>&1 &&
  # This endpoint never returns drafts: an answer means published.
  gh api "repos/${GITHUB_REPOSITORY:-wkoutre/betterlink}/releases/tags/v$version" --jq .tag_name >/dev/null 2>&1; then
  shipped=true
fi
echo "sha=$sha"
echo "version=$version"
echo "shipped=$shipped"
