#!/usr/bin/env python3
"""Live acceptance probe (docs/acceptance.md, "On a Mac").

Asks the running betterlink, through its command, which browser profiles
have the Tabs extension connected and whether each has sent its tabs, and
fails when any connected copy hasn't: the state that leaves a sidebar blank.
Read-only: it sends `tabs helpers`, which only asks each copy a question.

  python3 scripts/acceptance-probe.py [--cli <betterlink command>] [--expect Dia:UTILITY ...]

--expect names a browser profile that must be connected and have sent its
tabs (run it after loading the extension into a new profile). Exit status 0
means every connected copy sent its tabs and every --expect was met.
`--self-test` runs this file's own cases (make test).
"""
import json
import subprocess
import sys


def problems(data, expect):
    out = []
    seen = set()
    for b in data.get("browsers", []):
        for p in b.get("profiles", []):
            name = p.get("profile") or "(a profile betterlink can't name yet)"
            seen.add((b["browser"].lower(), str(p.get("profile")).lower()))
            where = f"{b['browser']} {name}"
            if "tabs" not in p:
                out.append(f"{where}: this betterlink doesn't report whether a copy sent its tabs (needs 1.0.59 or later).")
            elif p["tabs"] is False:
                if p.get("waitingOn"):
                    w = p["waitingOn"]
                    out.append(f"{where}: no tabs; the browser hasn't answered {w['step']} since {w['since']}.")
                elif p.get("answers") is False:
                    out.append(f"{where}: no tabs, and the copy doesn't answer: the browser may have stopped it.")
                else:
                    out.append(f"{where}: connected but hasn't sent its tabs.")
            if p.get("outdated"):
                out.append(f"{where}: runs extension {p.get('version')}, older than betterlink's copy.")
    for e in expect:
        browser, _, profile = e.partition(":")
        if (browser.lower(), profile.lower()) not in seen:
            out.append(f"{browser} {profile}: not connected (expected).")
    return out


def self_test():
    ok = True

    def expect(name, got, want):
        nonlocal ok
        if bool(got) != want:
            ok = False
            print(f"self-test failed: {name}: {got!r}", file=sys.stderr)

    good = {"browsers": [{"browser": "Dia", "profiles": [{"profile": "UTILITY", "version": "0.7.0", "outdated": False, "tabs": True}]}]}
    stuck = {"browsers": [{"browser": "Dia", "profiles": [{"profile": "Uniswap", "version": "0.7.0", "outdated": False, "tabs": False,
                                                            "waitingOn": {"step": "windows.getAll", "since": "2026-12-17T10:00:00Z"}}]}]}
    expect("every copy sent its tabs", problems(good, []), False)
    expect("an expected profile is there", problems(good, ["Dia:UTILITY"]), False)
    expect("an expected profile is missing", problems(good, ["Dia:Work"]), True)
    expect("a stuck copy fails", problems(stuck, []), True)
    expect("an old betterlink can't tell", problems({"browsers": [{"browser": "Dia", "profiles": [{"profile": "A"}]}]}, []), True)
    expect("an outdated copy fails", problems({"browsers": [{"browser": "Brave", "profiles": [{"profile": "A", "tabs": True, "outdated": True}]}]}, []), True)
    if ok:
        print("acceptance-probe self-test: ok")
    return ok


def main(argv):
    if "--self-test" in argv:
        return 0 if self_test() else 1
    cli = argv[argv.index("--cli") + 1] if "--cli" in argv else "betterlink"
    expect = [argv[i + 1] for i, a in enumerate(argv) if a == "--expect"]
    raw = subprocess.run([cli, "tabs", "helpers", "--json"], capture_output=True, text=True, timeout=30)
    if raw.returncode != 0:
        print(raw.stdout + raw.stderr, file=sys.stderr)
        return 2
    reply = json.loads(raw.stdout)
    data = reply.get("data", reply)
    found = problems(data, expect)
    for b in data.get("browsers", []):
        for p in b.get("profiles", []):
            print(f"{b['browser']:<10} {str(p.get('profile')):<24} {p.get('version')}  tabs={p.get('tabs')}")
    for f in found:
        print(f"FAIL {f}", file=sys.stderr)
    return 1 if found else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
