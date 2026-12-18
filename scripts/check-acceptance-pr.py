#!/usr/bin/env python3
"""Checks a pull request against the acceptance playbook (docs/acceptance.md).

A change to how tabs reach the sidebar (the Tabs extension, its helper, the
app's SyncHub and the sidebar that shows them) has to be weighed against
every browser the sidebar supports, not only the one it was written for. So
such a PR says, on an "Acceptance:" line in its description, what was checked
in each of them:

  Acceptance: Chrome, Brave: acceptance.e2e A-D pass. Dia: live on MAC-MINI-16,
  flows A, B, E. Firefox, Zen: same bridge.js, node tests. Safari: not run,
  the change is in background.js, which Safari doesn't load.

Every browser in BROWSERS is named on the line (one line, or the paragraph
that starts with it), so none is skipped by forgetting it. A PR that touches
those paths and changes nothing a browser runs says why instead:

  Acceptance: none, a comment and a renamed local variable.

Run by .github/workflows/acceptance.yml:
  python3 scripts/check-acceptance-pr.py --files <file of changed paths>
with the description in PR_BODY. `--self-test` runs this file's own cases
(make test).
"""
import os
import re
import sys

# The browsers the sidebar supports (README, "Sidebar and tabs"). Dia is a
# Chromium browser but has its own profile model and window titles, which is
# where the bug this check came from lived, so it is named on its own.
BROWSERS = ["Chrome", "Brave", "Dia", "Firefox", "Zen", "Safari"]

# How tabs reach the sidebar, end to end.
TABS = re.compile(
    r"^(browser-extension/(?!tests/)"
    r"|Sources/TabSyncCore/"
    r"|Sources/betterlink-tabhost/"
    r"|Sources/betterlink-tabs/"
    r"|Sources/SafariExtension/"
    r"|Sources/Betterlink/Sidebar/"
    r"|Sources/Betterlink/(TabsModel|AgentTabs|SafariBridge|TabsSetupSheet)\.swift$)")

# A browser left without a feature "for now" (Safari's tab previews shipped
# that way, 2026-12-18). A browser that can't run a feature says which API it
# lacks (browser-extension/parity.json); one that only wasn't built for has
# to be built for.
DEFERRED = re.compile(r"\b(not yet|yet to|for now|later|follow[- ]?up|todo|not supported yet|no \w+ yet)\b", re.I)

NO_CHANGE = re.compile(r"^(none|n/a|not needed)\b[\s,.:;()\-–—]*(.*)$", re.I | re.S)
MIN_REASON_WORDS = 3


def acceptance(body):
    """The description's "Acceptance:" text (with the lines that follow it up
    to a blank line), or None with no such line."""
    text = re.sub(r"<!--.*?-->", "", body or "", flags=re.S)
    lines = text.splitlines()
    found = None
    for i, line in enumerate(lines):
        m = re.match(r"^[ \t>*_-]*Acceptance[*_]*:[*_]*[ \t]*(.*)$", line, re.I)
        if not m:
            continue
        parts = [m.group(1)]
        for more in lines[i + 1:]:
            if not more.strip() or re.match(r"^[ \t>*_-]*\w[\w ]*[*_]*:[*_]*[ \t]", more) and not re.match(r"^[ \t>*_-]*(" + "|".join(BROWSERS) + r")\b", more, re.I):
                break
            parts.append(more)
        joined = " ".join(p.strip() for p in parts).strip().strip("*_ ")
        if joined:
            found = joined
    return found


def touched(files):
    return [f for f in files if TABS.match(f)]


def check(files, body):
    tabs = touched(files)
    if not tabs:
        return []
    some = ", ".join(tabs[:3]) + (f" and {len(tabs) - 3} more" if len(tabs) > 3 else "")
    text = acceptance(body)
    if text is None:
        return [
            f"This PR changes how tabs reach the sidebar ({some}), and its description has no \"Acceptance:\" line.\n"
            "  Say what was checked in each browser the sidebar supports (docs/acceptance.md has the flows), for example\n"
            "    Acceptance: Chrome, Brave: acceptance.e2e A-D pass. Dia: live on MAC-MINI-16, flows A-E. "
            "Firefox, Zen, Safari: not affected, <why>.\n"
            "  or, when nothing a browser runs changed:\n"
            "    Acceptance: none, <why in a few words>."]
    none = NO_CHANGE.match(text)
    if none:
        if len(none.group(2).split()) < MIN_REASON_WORDS:
            return [f"\"Acceptance: {text}\" gives no reason. Say in a few words why no browser needs checking."]
        return []
    missing = [b for b in BROWSERS if not re.search(rf"\b{b}\b", text, re.I)]
    if missing:
        return [f"The \"Acceptance:\" line doesn't name {', '.join(missing)}. Say for each supported browser what was "
                "checked, or why it isn't affected (docs/acceptance.md)."]
    deferred = DEFERRED.search(text)
    if deferred:
        return [f"The \"Acceptance:\" line puts a browser off (\"{deferred.group(0)}\"). Every supported browser gets the "
                "feature in this PR, or the line names the browser API it lacks, as browser-extension/parity.json does "
                "(docs/acceptance.md, \"Same features in every browser\")."]
    return []


def self_test():
    ok = True

    def expect(name, got, want):
        nonlocal ok
        if bool(got) != want:
            ok = False
            print(f"self-test failed: {name}: {got!r}", file=sys.stderr)

    ext, docs = ["browser-extension/bridge.js"], ["docs/tabs.md", "browser-extension/tests/bridge.test.mjs"]
    every = "Acceptance: Chrome, Brave: e2e pass. Dia: live. Firefox, Zen: node tests. Safari: same bridge.js."
    expect("docs and tests only need nothing", check(docs, ""), False)
    expect("an extension change with no line fails", check(ext, "Tour: none, a fix."), True)
    expect("every browser named passes", check(ext, every), False)
    expect("a missing browser fails", check(ext, "Acceptance: Chrome, Brave, Dia, Firefox, Zen pass."), True)
    expect("a bare none fails", check(ext, "Acceptance: none"), True)
    expect("none with a reason passes", check(ext, "Acceptance: none, a comment fix only."), False)
    expect("the line may run over several lines",
           check(ext, "Acceptance: Chrome, Brave: e2e pass.\nDia: live on MINI-16.\nFirefox, Zen, Safari: node tests.\n\nTour: none, x y z."), False)
    expect("the next field ends it", check(ext, "Acceptance: Chrome, Brave, Dia pass.\nTour: Firefox Zen Safari"), True)
    expect("bold markdown works", check(ext, "**Acceptance:** " + every[len("Acceptance: "):]), False)
    expect("a comment doesn't count", check(ext, "<!-- " + every + " -->"), True)
    expect("the sidebar counts", check(["Sources/Betterlink/Sidebar/SidebarLook.swift"], ""), True)
    expect("the tabs model counts", check(["Sources/Betterlink/TabsModel.swift"], ""), True)
    expect("other app code doesn't", check(["Sources/Betterlink/RulesEditor.swift"], ""), False)
    expect("a browser put off for later fails",
           check(ext, "Acceptance: Chrome, Brave, Dia, Firefox, Zen: e2e pass. Safari: no pictures yet, follow-up."), True)
    expect("a browser put off 'for now' fails",
           check(ext, "Acceptance: Chrome, Brave, Dia, Firefox, Zen: e2e pass. Safari: skipped for now."), True)
    expect("a browser that lacks the API passes",
           check(ext, "Acceptance: Chrome, Brave, Dia, Firefox, Zen: e2e pass. Safari: no tabGroups API, so no groups (parity.json)."), False)
    expect("a whole word only", check(ext, "Acceptance: Chromes, Braves, Diana, Firefox, Zen, Safari."), True)
    if ok:
        print("check-acceptance-pr self-test: ok")
    return ok


def main(argv):
    if "--self-test" in argv:
        return 0 if self_test() else 1
    if "--files" not in argv:
        print(__doc__, file=sys.stderr)
        return 2
    with open(argv[argv.index("--files") + 1]) as f:
        files = [line.strip() for line in f if line.strip()]
    problems = check(files, os.environ.get("PR_BODY", ""))
    for p in problems:
        print(f"::error::{p.splitlines()[0]}")
        print(p, file=sys.stderr)
    if not problems and touched(files):
        print("Acceptance line covers every supported browser.")
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
