"""Reads every command of the betterlink CLI, and its options, out of cli/src/bin.ts.

scripts/gen-tour.py and scripts/gen-skill.py both check text against the real
command line with this, so they read it the same way. It reads the source as
text, so it needs no build and runs anywhere Python does.
"""
import pathlib, re, sys

ROOT = pathlib.Path(__file__).resolve().parent.parent

def fatal(text):
    sys.exit(f"cli_commands: {text}")

def balanced(text, start):
    """The text of the expression starting at `start`, up to the comma or closing bracket that ends it."""
    depth, i, quote = 0, start, None
    while i < len(text):
        c = text[i]
        if quote:
            if c == "\\": i += 1
            elif c == quote: quote = None
        elif c in "'\"`": quote = c
        elif c in "({[": depth += 1
        elif c in ")}]":
            if depth == 0: break
            depth -= 1
        elif c == "," and depth == 0: break
        i += 1
    return text[start:i]

def object_keys(expression, shared):
    """The option names in `z.object({ a: …, b, ...c })`, `z.object(c)`, `c` or `c.extend({ a: … })`."""
    expression = expression.strip()
    m = re.match(r"(?:z\.object\(\s*)?(\w+)\s*\)?\s*\Z", expression)
    if m: return set(shared.get(m.group(1), ()))
    base = re.match(r"(\w+)\.extend\(", expression)
    brace = expression.find("{")
    if brace < 0: return set()
    keys, i = set(shared.get(base.group(1), ())) if base else set(), brace + 1
    while i < len(expression):
        entry = balanced(expression, i)
        word = entry.strip()
        if word.startswith("..."): keys |= set(shared.get(word[3:].strip(), ()))
        else:
            m = re.match(r"(\w+)", word)
            if m: keys.add(m.group(1))
        i += len(entry) + 1
        if i - 1 < len(expression) and expression[i - 1] in ")}]": break
    return keys

def cli_commands():
    """Every command of the betterlink CLI with its options: {"rules add": {"kind", "pattern", …}}."""
    text = (ROOT / "cli/src/bin.ts").read_text()
    # Options kept in a shared object (`const profileOptions = {…}`, `const tabId = z.object({…})`).
    shared = {}
    for m in re.finditer(r"^const (\w+) = ((?:z\.object\()?\{)", text, re.M):
        shared[m.group(1)] = object_keys(balanced(text, m.start(2)), shared)
    blocks = {}
    starts = list(re.finditer(r"^(?:export )?const (\w+) = Cli\.create\('([^']+)'", text, re.M))
    for i, m in enumerate(starts):
        end = starts[i + 1].start() if i + 1 < len(starts) else len(text)
        blocks[m.group(1)] = (m.group(2), text[m.start():end])
    if "cli" not in blocks: fatal("couldn't find `const cli = Cli.create(` in cli/src/bin.ts.")
    out = {}
    def walk(var, prefix):
        _, body = blocks[var]
        subs = list(re.finditer(r"^\s*\.command\((?:'([^']+)'|(\w+))", body, re.M))
        for j, s in enumerate(subs):
            if s.group(2):
                if s.group(2) in blocks: walk(s.group(2), prefix + [blocks[s.group(2)][0]])
                continue
            chunk = body[s.start():subs[j + 1].start() if j + 1 < len(subs) else len(body)]
            o = re.search(r"\boptions:\s*", chunk)
            out[" ".join(prefix + [s.group(1)])] = object_keys(balanced(chunk, o.end()), shared) if o else set()
    walk("cli", [])
    if len(out) < 20: fatal(f"found only {len(out)} commands in cli/src/bin.ts. If its shape changed, teach scripts/cli_commands.py to read it.")
    return out
