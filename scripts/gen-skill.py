#!/usr/bin/env python3
"""Checks skills/betterlink/SKILL.md against the command line, and generates the
Agents page's list of what agents can do from it.

skills/betterlink/SKILL.md is the agent skill people install with
`npx skills add wkoutre/betterlink`: it gets an agent to find or install the
`betterlink` command, learn it from `betterlink --llms`, and know what it can
change. Its "What it can do" table is the one list of that. `make skill`
writes Sources/Betterlink/AgentCapabilities.swift from it, and `make test`
runs this with --check, which writes nothing and fails when:

- a top-level command or group of cli/src/bin.ts is missing from the table, or
  the table names one the command line no longer has;
- the skill tells an agent to run a `betterlink` command or option that
  doesn't exist;
- the skill's front matter breaks the Agent Skills format;
- the Swift file is out of date.

So a change that adds or renames a command group can't merge without the skill
saying so. It reads the source as text, so it needs no build.
"""
import pathlib, re, sys

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
from cli_commands import cli_commands

ROOT = pathlib.Path(__file__).resolve().parent.parent
SKILL = ROOT / "skills/betterlink/SKILL.md"
OUT = ROOT / "Sources/Betterlink/AgentCapabilities.swift"
TABLE_HEADING = "What it can do"
# What incur adds to every command line (`betterlink --help` lists them).
BUILTIN_COMMANDS = {"skills add", "skills list", "mcp add", "mcp doctor", "completions"}
GLOBAL_OPTIONS = {"help", "llms", "llms-full", "schema", "json", "format", "version", "full-output",
                  "filter-output", "token-count", "token-limit", "token-offset", "mcp", "depth", "no-global"}


def front_matter(text, problems):
    m = re.match(r"---\n(.*?)\n---\n", text, re.S)
    if not m:
        problems.append("SKILL.md must start with front matter between --- lines.")
        return {}
    fields = {}
    for line in m.group(1).splitlines():
        key, _, value = line.partition(":")
        fields[key.strip()] = value.strip()
    name, description = fields.get("name", ""), fields.get("description", "")
    if name != SKILL.parent.name:
        problems.append(f"Its name is {name!r}; the Agent Skills format wants the folder's name, {SKILL.parent.name!r}.")
    if not re.fullmatch(r"[a-z0-9]+(-[a-z0-9]+)*", name) or len(name) > 64:
        problems.append("Its name must be lowercase letters, digits and hyphens, at most 64 characters.")
    if not 1 <= len(description) <= 1024 or re.search(r"[<>]", description):
        problems.append("Its description must be 1 to 1024 characters, with no < or >.")
    return fields


def table(text, problems):
    """The rows of the "What it can do" table: [(["status", "test"], "See the setup…")]."""
    m = re.search(rf"^##[^\n]*{re.escape(TABLE_HEADING)}[^\n]*\n(.*?)(?=^## |\Z)", text, re.M | re.S)
    if not m:
        problems.append(f"SKILL.md has no \"{TABLE_HEADING}\" section.")
        return []
    rows = []
    for line in m.group(1).splitlines():
        cells = [c.strip() for c in line.strip().strip("|").split("|")]
        if len(cells) != 2 or set(cells[0]) <= set("- ") or cells[0] == "Commands": continue
        names = re.findall(r"`([^`]+)`", cells[0])
        if not names:
            problems.append(f"The row {line.strip()!r} names no command in backticks.")
            continue
        rows.append((names, cells[1]))
    return rows


def commands_mentioned(text):
    """Every `betterlink …` the skill tells an agent to run, inline or on a line of a code block."""
    out = re.findall(r"`(betterlink [^`]+)`", text)
    for block in re.findall(r"^```[^\n]*\n(.*?)^```", text, re.M | re.S):
        out += [line.strip() for line in block.splitlines() if line.strip().startswith("betterlink ")]
    return out


def check(text, commands):
    problems = []
    front_matter(text, problems)
    rows = table(text, problems)
    groups = {name.split()[0] for name in commands}
    listed = [n for names, _ in rows for n in names]
    for name in sorted(groups - set(listed)):
        problems.append(f"`betterlink {name}` isn't in the \"{TABLE_HEADING}\" table. Add it to a row that fits.")
    for name in sorted(set(listed) - groups):
        problems.append(f"The table names `{name}`, and the command line has no `betterlink {name}`.")
    for name in sorted({n for n in listed if listed.count(n) > 1}):
        problems.append(f"The table names `{name}` more than once.")

    known = set(commands) | BUILTIN_COMMANDS
    for line in commands_mentioned(text):
        path, words = [], line.split()[1:]
        for w in words:
            if w.startswith(("-", "<")) or " ".join(path) in known: break
            nxt = " ".join(path + [w])
            if not any(k == nxt or k.startswith(nxt + " ") for k in known):
                problems.append(f"SKILL.md says to run `{line}`, and the command line has no `betterlink {nxt}`.")
                path = None
                break
            path.append(w)
        if path is None: continue
        name = " ".join(path)
        allowed = GLOBAL_OPTIONS | commands.get(name, set())
        for option in re.findall(r"--([A-Za-z][\w-]*)", line):
            if option not in allowed:
                problems.append(f"SKILL.md says to run `{line}`, and `betterlink {name}` has no --{option}.".replace("betterlink  ", "betterlink "))
    return rows, problems


def swift_string(s):
    return '"' + s.replace("\\", "\\\\").replace('"', '\\"') + '"'


def generate(rows):
    out = ["// Generated by scripts/gen-skill.py from skills/betterlink/SKILL.md. Don't edit;",
           "// change the skill's \"What it can do\" table and run `make skill`.",
           "",
           "/// What the betterlink command can change, as the Agents page lists it: the",
           "/// same rows as the agent skill's table, so the two never disagree.",
           "enum AgentCapabilities {",
           "    static let rows: [(commands: String, what: String)] = ["]
    for names, what in rows:
        plain = re.sub(r"`([^`]*)`", r"\1", re.sub(r"\*\*([^*]*)\*\*", r"\1", what))
        out.append(f"        ({swift_string(' · '.join(names))}, {swift_string(plain)}),")
    out += ["    ]", "}", ""]
    return "\n".join(out)


def self_test():
    commands = {"status": set(), "rules add": {"kind"}, "rules list": set(), "tabs list": set()}
    good = ("---\nname: betterlink\ndescription: Use betterlink.\n---\n\n## What it can do\n\n"
            "| Commands | What they change |\n| --- | --- |\n| `status` · `rules` | Rules. |\n| `tabs` | Tabs. |\n\n"
            "Run `betterlink rules add --kind domain` and `betterlink --llms`.\n")
    rows, problems = check(good, commands)
    assert not problems, problems
    assert rows == [(["status", "rules"], "Rules."), (["tabs"], "Tabs.")], rows
    cases = {
        "a missing group": (good.replace("| `tabs` | Tabs. |\n", ""), "`betterlink tabs` isn't in"),
        "a gone group": (good.replace("`tabs`", "`tabs` · `sidebar`"), "no `betterlink sidebar`"),
        "a gone command": (good + "Then `betterlink rules move 1`.\n", "no `betterlink rules move`"),
        "a gone option": (good.replace("--kind", "--sort"), "has no --sort"),
        "a code block": (good + "```sh\nbetterlink tabs close\n```\n", "no `betterlink tabs close`"),
        "a wrong name": (good.replace("name: betterlink", "name: Betterlink"), "folder's name"),
    }
    for what, (text, expected) in cases.items():
        _, problems = check(text, commands)
        assert any(expected in p for p in problems), f"{what}: expected {expected!r} in {problems}"
    assert "\"status · rules\", \"Rules.\"" in generate(rows)
    print(f"gen-skill: self-test passed ({len(cases)} cases)")


def main():
    if "--self-test" in sys.argv:
        return self_test()
    rows, problems = check(SKILL.read_text(), cli_commands())
    text = generate(rows)
    if "--check" in sys.argv:
        if not OUT.exists() or OUT.read_text() != text:
            problems.append("Sources/Betterlink/AgentCapabilities.swift is out of date; run `make skill`.")
    elif not problems:
        OUT.write_text(text)
        print(f"wrote {OUT.relative_to(ROOT)}")
    if problems:
        print("gen-skill: skills/betterlink/SKILL.md and the command line disagree (AGENTS.md, \"The agent skill\").", file=sys.stderr)
        for p in problems: print(f"  - {p}", file=sys.stderr)
        sys.exit(1)


main()
