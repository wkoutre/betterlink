# AGENTS.md

For coding agents and reviewers working in this repository. [CONTRIBUTING.md](CONTRIBUTING.md) has the toolchain, how to test without touching real settings, and the pull request rules; this file holds what an agent gets wrong without being told.

## Building

One Swift build at a time, always through make: `make test`, `make build`. The Makefile holds the machine-wide lock, the compiler cap and the Command Line Tools flags (see its comments). Several builds at once, from parallel agents for example, ran a 24 GB Mac out of memory.

## Design

Read [DESIGN.md](DESIGN.md) before changing anything a person sees, and follow it: token names only, the shared controls, and its Do's and Don'ts. If you have the `design-loop` skill, run it for any new or restyled screen. The token block at the top of DESIGN.md is generated: change `Design/tokens.json`, then run `make tokens`. The rest is written by hand, so when a change makes a line there untrue, fix the line in the same pull request.

## macOS permissions in test builds

macOS ties Full Disk Access and Accessibility to an app's bundle id and signature. On a Mac with betterlink's own Developer ID certificate (team JJDAHS4TUV), `make build` signs as releases do, so a test build has whatever the installed betterlink has. To test something that needs them, run `make check-permissions` first. If it fails because the build is ad-hoc signed, the Mac needs `scripts/setup-dev-signing.sh`, which a person runs once. Don't start an old ad-hoc build either; build it again first. Never ask a person to give an ad-hoc build a permission: that ties it to the one build and takes it from the installed app.

## The changelog

The Changelog page, `betterlink changelog list` and each GitHub Release's notes are one list, and nobody writes it: `scripts/gen-changelog.py` reads it from git history when the app is built. A release is a `vX.Y.Z` tag; its changes are the squash commits merged since the tag before, minus version bumps, Dependabot's dependency updates, and commits that touch only what the release workflow's `paths-ignore` skips (docs, tests, CI). So:

- Never add a CHANGELOG file or a hand kept list of changes. It would drift from the tags.
- The PR title becomes the line. Write it as a person who uses betterlink would want to read it, and keep the `(#123)` GitHub adds.
- When you squash-merge, a `Changelog: <line>` in the commit message replaces the title in the changelog, and `Changelog: none` leaves out a change nobody would notice (a refactor, a build fix). Use these when the title is about how, not what.
- `scripts/release.sh` fails a release with no entry, and `make test` runs the generator's own cases (`--self-test`).

## The agent skill

`skills/betterlink/SKILL.md` is the skill people give their agents (`npx skills add wkoutre/betterlink`). It stays short on purpose: find or install the `betterlink` command, learn it from `betterlink --llms` and `--help`, what each command group changes, and what to leave to the person. Never copy command options or examples from `--help` into it; the command describes itself and can't go stale.

Its "What it can do" table is the one list of what the command can change: `make skill` (`scripts/gen-skill.py`) writes the Agents page's list from it. `make test` fails when a command group is added, renamed or removed without the table following, when the skill names a command or option that doesn't exist, or when the generated Swift is out of date. It can't tell when a row's sentence no longer says what its group does, or when the install steps change (a new cask name, a new download link). Those are yours: read the skill against your change.

The app carries the same file (`make build` copies it to `Contents/Resources/skills/betterlink/SKILL.md`). **Install Skill** on the Agents page, the tour's `skill` step and `betterlink agent-skill install` write it into each coding agent's skills folder (`AgentSkill` in BetterlinkCore, folders from vercel-labs/skills' agent table), with no network. Each launch replaces an older betterlink skill with the app's, so an installed skill follows updates. A test run never writes agents' real folders: with `BETTERLINK_HOME` set the skill goes under `$BETTERLINK_HOME/agent-home`, or `BETTERLINK_SKILL_HOME`.

## The tour

betterlink has a tour: the first-run flow and What's New, both drawn from the steps in `Tour/tour.json` ([docs/tour.md](docs/tour.md) says how it works and how to edit it). It is only useful while it is true, so every change is weighed against it.

`make test` fails when a new page, setting control, command group or macOS permission has no step. It can't see a new command inside a group that already has a step, a new option, or a control that now does something else. Those, and everything below, take judgment, and it is yours to apply on every change:

**Add a step** when the change gives a person something new: something they can now do, a new place in the window or the sidebar, a new browser betterlink works with, a new thing macOS or a browser will ask them to allow, or a new command group. A change that ships a feature without its step is not finished.

**Raise a step's `revision`**, and write its `changed` sentence, when what an existing step describes now behaves differently in a way someone who already saw the step would want to know: its default changed, it moved to another page, it needs a new permission, a shortcut changed, a limit went away. The sentence says what is different, not that something is.

A raised revision shows its `changed` sentence under a Changed badge in What's New; it never puts up the "New in betterlink" banner, which is only for new steps. Still, every raise asks an everyday user to read about a feature they know, so keep the bar high. A fix that makes a feature do what people already expected (Esc now cancels, a window no longer switches another's sidebar) is a bug fix: no revision.

**Change the words only** (no new revision) when the step was unclear or wrong and the feature is the same.

**Change nothing** for a bug fix that makes the app do what the step already says, a refactor, a performance change, tests, docs, CI. Say so on the PR's `Tour:` line with the reason. "Tour: none" alone fails the `tour` check.

**Remove a step** when its feature is gone, and add its id to `retired`.

When unsure whether a change is worth showing again, ask what a person who set betterlink up a month ago would be surprised by. If nothing, leave the revision alone.

Writing a step:

- Two or three plain sentences: what the thing is for, then what happens when the control is used. No feature lists, no exclamation marks, no dashes as punctuation, no "simply" or "just".
- Say what macOS will show before the button that makes it show. Never describe a permission as required unless betterlink can't route a link without it.
- A step holds the real control, the one its page has, never a picture or a link to documentation.
- Every step with a control names the `betterlink` command that does the same (`cli`). If the control has no command, add the command in the same PR. `cliWhy` is only for what macOS lets only a person do.
- Only what nobody can use betterlink without goes in tier `essential`, which is capped at six steps. Everything else is tier `more`.
- The tour never opens by itself except once, on the first run. Don't add anything that opens a window after an update, on a link click, or on a timer.

Reviewing a pull request, check each of these and say which you checked:

1. Does the diff add or change something a person sees, can do, or is asked to allow? Then `Tour/tour.json` should have changed. A `Tour: none` line on such a PR is a finding.
2. Does a changed step still describe what its control does after this diff? Read the step's body against the code it drives.
3. If an existing feature behaves differently, was `revision` raised with a `changed` sentence that names the difference?
4. Does anything new in the GUI have its `betterlink` command, and does the step show it?
5. Is the PR's `Tour:` line true?

## Acceptance across browsers

The sidebar supports Chrome, Brave, Dia, Firefox, Zen and Safari, and they all run the same `bridge.js`. [docs/acceptance.md](docs/acceptance.md) lists the flows every one of them must pass (first run, a second profile, a late start, a browser that never answers, a synced Sidebar Profile, updates, restarts) and which check covers each. A PR that touches the extension, the tab helper, TabSyncCore, the sidebar or the tabs model carries an `Acceptance:` line naming each of those browsers with what was checked there, or `Acceptance: none, <why>`; the `acceptance` check fails without it. A new flow or a bug in one gets a case in `e2e/browser/acceptance.e2e.test.mjs` when a real Chromium can show it, and a line in the playbook either way.
