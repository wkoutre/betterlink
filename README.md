# betterlink

A native macOS link router. Set it as your default browser, and it opens each link in the right browser and profile:
- Modifier keys: hold a combination such as ⌥⌘ while you click a link to open it in a chosen profile.
- Link Rules, made in a Dia-style editor, decide where a link opens.
- An optional `config.ts` in TypeScript runs before those rules.
- Everything else opens in your fallback profile.

It also picks the app for each kind of file (.md in Zed, .csv in Numbers) and for links such as mailto:, and keeps those choices the same on every Mac you sync.

Derived from [Finch](https://github.com/expelledboy/finch) (MIT). It fixes three things Finch gets wrong:

| Finch | betterlink |
|---|---|
| Reads the host with string searches. `https://evil.com\@example.com/` matched an `example.com` rule, but the browser loads evil.com. | Parses links the way browsers do (WHATWG). It opens the link it rebuilt from that parse, so the browser loads the host the rules saw. A host it can't read with certainty only ever opens in the fallback profile. |
| Brave ignores the chosen profile when it is already running. | Passes the profile and the link together on a fresh Brave command line. The link comes after `--`. |
| A missing browser hands the link back to the system, which is Finch itself. A broken config drops links silently. | Never hands a link back to the system. A broken `config.ts` keeps the last version that worked and shows the error. |

betterlink is an independent project. It is not affiliated with, endorsed by, sponsored by or otherwise connected to The Browser Company, the maker of Arc, or to any other browser maker it works with. Arc is a trademark of The Browser Company; other browser names are trademarks of their owners.

## Install

Requires macOS 15 or later on Apple silicon.

With Homebrew (it asks you to trust a tap before it installs from it):

```sh
brew trust wkoutre/tap
brew install --cask wkoutre/tap/betterlink
```

Or download `betterlink-macos.zip` from the [latest release](https://github.com/wkoutre/betterlink/releases/latest), unzip it and move `betterlink.app` to `/Applications`. Releases are signed with a Developer ID and notarized by Apple.

Homebrew and GitHub Releases install the whole app, Pro included, with no license. The download on [betterlink.dev](https://betterlink.dev) is the same app with Pro behind a license, for people who want to support its development.

Or build it yourself (needs Xcode 16 or later):

```sh
make install          # builds dist/betterlink.app and copies it to /Applications
```

To bring in the profiles of the browsers you already have, run this once:

```sh
/Applications/betterlink.app/Contents/MacOS/Betterlink --import-profiles
```

The first time its window opens, betterlink shows a short tour: making it the default browser, your profiles, the fallback and a first Link Rule, then the optional parts (modifier keys, the sidebar, Sync, the command). Every step can be skipped, and **About › Tour** shows it again. After an update, anything new is offered as one line at the top of the window; it never opens by itself. See [docs/tour.md](docs/tour.md).

The same settings are under **Permissions** in the window:
- **Default browser** (required): click **Make Default Browser**.
- **Browser data** (optional): lets betterlink read each browser's profile list by itself. macOS calls this Full Disk Access; **Open Privacy Settings** goes straight to it. The page shows, per browser, whether its profiles are readable and, if not, why. Chrome and Brave usually need no grant at all; if a browser shows **Blocked** with Full Disk Access on, something else on the Mac refuses the read (often a work Mac's security software), so add its profiles by hand.

**Open at login** (optional) is under **General › Always running**, with the menu bar icon.

### Updates

betterlink updates itself with [Sparkle](https://sparkle-project.org). Once an hour it fetches `appcast.xml` from the latest GitHub release (`website-appcast.xml` for the betterlink.dev download, so each copy stays the kind it is), a plain request that carries nothing about you or your links. When a newer version is out it downloads it in the background, checks it against betterlink's update key, and installs it the next time you leave the Mac alone for two minutes (or when betterlink quits), which restarts betterlink in about a second. The menu bar menu shows **Restart to Update** while one waits. **General › Updates** turns the hourly check or the automatic install off (then it asks first) and has **Check Now**; `betterlink updates set --automatic off` and `--install off` do the same. Only release builds check; a build from source (`make install`) never does.

### Anonymous usage stats

Once a day betterlink sends one anonymous note to [TelemetryDeck](https://telemetrydeck.com): its version, the macOS version, which features are on, and counts rounded into ranges. Never a link, a page title, a profile name or anything about you. It is on by default and offered in the first run; **General › Privacy** turns it off, as does `betterlink analytics set --enabled off`. [docs/analytics.md](docs/analytics.md) lists every field. Builds from source send nothing.

betterlink runs in the background with no Dock icon. Closing its window (⌘W or the red button) keeps it running. Its menu bar icon opens the window and lists recent links; **General › Always running** hides the icon. With the icon hidden, open betterlink from Spotlight or Finder to get the window back.

Without browser data access, add profiles under **Profiles › Edit Profiles…**, or copy them in once from Terminal, which macOS lets read other apps' data: `/Applications/betterlink.app/Contents/MacOS/Betterlink --import-profiles`. A Chromium profile's folder is shown at `chrome://version`, at the end of Profile Path.

## Browsers

Rules and the fallback each name a browser and, where it has them, a profile.

| Family | Browsers | How a profile is chosen | Tested |
|---|---|---|---|
| Chromium | Brave, Chrome (also Beta, Canary), Chromium, Edge, Comet, Vivaldi, Helium, Opera, Opera GX, Ecosia, Wavebox, Yandex, Brave Nightly | `--profile-directory=<folder> -- <link>` on a fresh process, which a running browser hands to itself | Brave, by hand. The rest are expected to work. |
| Dia | Dia | Dia allows one copy of itself and calls its profiles spaces, so betterlink switches Dia's front window to the space with the profile's name (AppleScript `focus profile`), then hands Dia the link. macOS asks once to let betterlink control Dia. With no space of that name, or without that permission, the link opens in your fallback profile instead, so it never lands in another Dia profile, and the Log says why. Only a link already headed for a fallback that is itself a Dia space still opens in Dia's current space. | By hand (Dia 1.58). |
| Firefox | Firefox, Firefox Developer Edition, Zen | `-P <name> <link>` | Expected to work, not yet tested. |
| No profiles | Safari, Arc | the link is handed to the browser the ordinary way | Expected to work. |

betterlink finds a browser's profiles in its own files: `Local State` for Chromium and `profiles.ini` for Firefox. For the Tabs sidebar's profile color it also reads a Chromium profile's `Preferences` (its theme color) and the frame color in `Local State`. Bundle ids and data folders come from [Finicky](https://github.com/johnste/finicky)'s browser list (MIT). Profiles can also be added by hand under **Edit Profiles…**.

## Link Rules

Each rule reads "Open … in a profile". Rules are checked top to bottom, across every profile, and the first one that matches decides.

The Link Rules page lists the profiles that have rules. Click one to see and edit only its rules; each keeps its number in the full order, and **All Rules in Order** shows the whole list. Grouping hides the order between profiles, so a profile's page says where it still matters: a rule for another profile above that takes the links a rule is written for ("domains matching example.com" in Personal above "domains matching app.example.com" in Work) is marked hidden, with a button to move it above, and an exception that only works while it stays above ("URLs starting with https://github.com/acme" in Work above "domains matching github.com" in Personal) says so on both rules. Editing one profile's rules leaves every other profile's rules in their places; new rules go last.

- **domains matching** `example.com` matches example.com and every subdomain. It never matches `evil-example.com` or `example.com.evil.com`.
- **URLs starting with** `https://app.example.com/billing` needs exactly that host, then that path, ending at a `/`, `?` or `#` (so it doesn't match `/billingx`); a prefix that reaches into the query (`?tab=`) or the fragment (`/#/billing`) is matched as plain text. Use this for one port, such as `localhost:3000`: a domain rule covers them all. Leave the scheme out to match both http and https.
- **URLs containing** `text` matches the text anywhere in the link, so a link to any site can match it.

A rule can name more than one profile, in order: "Open domains matching example.com in Dia Primary, or in Brave Primary". The **+** beside a rule's profile in **Edit Rules** adds another. Each Mac opens the link in the first of the rule's profiles it has (the profile is listed and its browser is installed), so one rule synced to a Mac with Dia and a Mac with only Brave does the right thing on both. A rule is listed under the profile it uses on this Mac, with a note naming the others. Add the profiles a Mac doesn't have from a Mac that does: each Mac can only pick its own. From the command line, `--then` adds them, repeated in order: `betterlink rules add --kind domain --pattern example.com --profile Primary --browser Dia --then Brave:Primary`, and `betterlink rules update <id> --then none` removes them. `rules list` gives each rule its `backups` and `opensIn`, the profile it uses here. A rule (or modifier key) that names no profile this Mac has, synced from a Mac with another browser, is passed over here, so the next matching rule gets the link; Link Rules keeps such rules under **Rules for Other Macs**, and `rules list --all` lists them with `appliesHere: false`.

Rules and profiles are stored in `rules.json` in betterlink's settings folder (`~/Library/Application Support/betterlink`), readable only by you.

## Modifier keys

Hold keys while you click a link to choose its profile for that one click, like Finicky's modifier rules. Set them under **Link Rules › Modifier keys › Edit Keys…**: each row reads "Hold ⌥⌘ to open links in Work".

- They are checked first, before config.ts and the Link Rules, because holding the keys is a choice made for that click.
- The keys must match exactly. ⌥⌘ doesn't match ⌥⇧⌘ or a plain ⌘-click (which is how Terminal opens links), so each combination can have its own profile. Caps Lock and fn are ignored.
- Leave ⌃ out. In most apps a Control-click opens a menu instead of the link, so the click never reaches betterlink. Combinations with ⌃ saved before still work where an app hands the link on.
- They work for any link betterlink would open, including a local file and a link whose host it can't read with certainty: the keys don't depend on the host, so a lookalike host can't fool them. Links betterlink refuses stay refused.
- betterlink reads the keys as the link arrives, so keep holding them until the browser comes forward. If betterlink isn't running yet, it may start too late to see them; turn on **Open at login** to avoid that.
- Some apps treat a modified click as their own shortcut and never send the link. Pick a combination the app ignores.

Test a combination in the link tester on the Link Rules page (the **Holding** keys), or with `betterlink test <link> --keys option,command`.

### Ask where

Link Rules › Modifier keys › **Ask where a link goes** (off by default, this Mac only, or `betterlink ask set --keys option,shift`) picks two keys that, held while you click a link in another app, show a small panel instead of opening it at once, like Arc's Little Arc without a built-in browser. It lists where the link was going, your other Sidebar Profiles (each opens in its linked browser profile) and every sidebar folder (saves the link there, named by its site, then opens it). Type to narrow the list, Up and Down to move, Return to pick. Esc, or a click anywhere else, cancels: the link isn't opened. If another link arrives while the panel is up, the first one opens where it was going. These keys are checked before the Modifier keys and can't be a combination a Modifier key already uses. Only web links ask; a local file opens as usual. It sees links other apps hand to betterlink as the default browser (Slack, Mail, Messages), not links clicked inside a browser. ⌃ can't be one of the keys, because a Control-click opens the app's menu instead of the link; ⇧⌘ suits apps such as Slack that take a ⌥-click for themselves.

## Default apps

The **Default Apps** page, or `betterlink default-apps`, picks the app macOS opens for a file extension (`--extension md`), a file type (`--type public.plain-text`) or a link scheme (`--scheme mailto`), like duti or SwiftDefaultApps. Each row shows the app you chose and whether this Mac uses it. betterlink sets it with macOS's own default app setting and reads it back, so a change made in Finder's Get Info shows too.

- macOS 26.4 and later ask you to confirm every change (Use or Keep). betterlink waits for your answer and saves nothing if you choose Keep. `default-apps set` waits too, so an agent can set several and you confirm each.
- The choices are in `rules.json` and sync with the Link Rules. A Mac that gets a choice from another Mac doesn't change by itself, since macOS would ask at a moment you didn't pick: its Default Apps page lists it with **Apply**, or run `betterlink default-apps apply`. A choice whose app isn't on that Mac says so and changes nothing.
- **Remove** stops keeping a choice and leaves the app as it is. **Remove and Restore** also puts back the app the type opened in before betterlink first changed it on that Mac (`default-apps remove --restore`).
- http and https stay betterlink's (it is the default browser); use Link Rules to pick browsers. With `BETTERLINK_HOME` set, betterlink doesn't change this Mac's real defaults unless `BETTERLINK_DEFAULT_APPS=live` is set too.

## Where settings live

Each Mac keeps its settings in `~/Library/Application Support/betterlink`, the standard place for a Mac app's files: `rules.json` (Link Rules, modifier keys, profiles, the fallback, default apps, the Log switch), `sidebar.json` (Sidebar Profiles, Favorites, folders) and `config.ts`. There is nothing to choose here. To share them between Macs, or keep a copy in the cloud, pick a **Sync** folder: the same folder on every Mac, which any number of Macs can use at once (see [Sync](docs/sync.md)). For development and tests, the `BETTERLINK_HOME` environment variable overrides the folder.

Earlier versions had a **Sync › Settings folder** setting that could move these files somewhere else, such as a cloud drive folder. A Mac that had moved them brings them back to the standard folder the first time a newer betterlink starts, with its sync history; whatever they replace there is kept in a dated "Earlier settings" folder beside them, the folder that was chosen is left as it was, and the Log says what happened. If that folder isn't there yet or is empty (its cloud drive isn't running), betterlink never writes to it: that Mac runs on its earlier copy in the standard folder with Sync paused, says so, and tries again at the next launch.

If a synced fallback names a browser a Mac doesn't have, that Mac opens unmatched links in the Default profile of the first Chromium browser it has installed, trying them in this order: Brave, Brave Nightly, Chrome, Chrome Beta, Chrome Canary, Chromium, Edge, Dia, Comet, then the rest of the Chromium row in [Browsers](#browsers); or in Safari if it has none.

## config.ts (optional)

`config.ts` in the settings folder runs before the Link Rules. Return a profile name to choose it, or `undefined` to let the rules decide. `link.modifiers` lists the modifier keys held for the click (`["control", "command"]`) when no modifier key rule claimed it:

```ts
export default function route(link: Link): Target | undefined {
  if (link.opener === "com.tinyspeck.slackmacgap" && link.host.endsWith("example.com")) {
    return { browser: "Google Chrome", profile: "Work" };
  }
  return undefined;
}
```

Return a profile name on its own (`"Work"`) when only one profile has that name, or `{ browser, profile }`. Return a list of them, first choice first, for a config.ts that syncs to Macs with different browsers: `[{ browser: "Dia", profile: "Primary" }, { browser: "Brave", profile: "Primary" }]` opens in the first one this Mac has. Entries in a list aren't limited to this Mac's profile names, so the same file type-checks on every Mac. A name more than one profile uses is left out of `ProfileName`, so returning it bare fails the type check. That means adding a same-named profile to another browser (or installing Firefox Developer Edition next to Firefox, which share profiles) stops a config.ts that returns that name until you add the browser. Two profiles with the same name in one browser can't be told apart at all: rename one under **Profiles › Edit Profiles…**. betterlink keeps a name or color you choose there when it reads the browser's profiles again. Dia is the exception: it finds a profile by its name there, so rename it in Dia.

How it's checked and run:
- betterlink type-checks it with its own copy of the TypeScript compiler, 6.0.3, the last release written in JavaScript. Nothing needs to be installed.
- It checks the file each time you save it, not on every link.
- It writes `betterlink.d.ts` and `tsconfig.json` next to the file, so your editor shows the same types, including your real profile names.
- The script runs in JavaScriptCore with no file, network or process access.
- Each call has a 0.25 s limit. `console.log` writes to the in-app log.
- If the file throws, runs too long, or returns an unknown profile, the link goes to the fallback profile.

## Link toast

When held keys, config.ts or a Link Rule picks the profile, a small badge fades in at the top middle of the screen the pointer is on, for example "● Work  Rule 2", and fades out after about two seconds. Links that open in the fallback show none. It never takes focus or clicks. Turn it off, or move it to the bottom, under **General › See where links go** (this Mac only), or with `betterlink toast set --shown off` / `--position bottom`. With Reduce Motion on, it fades without sliding.

## Text size

**General › Appearance › Text size** sets how large the words are in betterlink's window and in the sidebar beside your browser: Small (12 pt), Default (13 pt), Large (14 pt), Larger (16 pt) or Largest (18 pt). Rows, buttons and icons are drawn to match, and the window's smallest size grows with larger text. The change shows at once, without a restart. It is kept on this Mac only, since what reads well depends on the display. The same from the command line: `betterlink text-size set --size large`.

## Log

Turn on **General › Show the Log page** to see every link, where it went, and why. The log is kept in memory only:
- it is gone when betterlink quits;
- links are never written to disk or the system log.

## Sidebar

A sidebar beside every Chromium browser, Firefox, Zen and Safari window, Arc-style, with every open tab synced both ways the instant anything changes and no polling: a small browser extension pushes each tab event to betterlink over native messaging, and betterlink's open, switch and close commands go back the same way. Off until you open the Sidebar page, show the sidebar and connect a browser. The Sidebar page shows only **Show the sidebar** until that is on. The browser's **Set Up…** on the Sidebar page walks you through it: it opens [the extension in the Chrome Web Store](https://chromewebstore.google.com/detail/gjjllnebeeegbipppiclhlomdppbnljh), you click Add, once per browser profile, and the guide turns green when it connects. The browser keeps it up to date. Firefox and Zen install it as an add-on that comes with betterlink. A copy you loaded from a folder in an earlier version still works; **Switch to Store…** in the browser's row moves it over. Safari's copy comes inside the app: turn on betterlink Tabs in Safari Settings, Extensions, set it to Always Allow on Every Website, and turn on the Safari row's Attach switch (a signed betterlink only). See [docs/tabs.md](docs/tabs.md).

With the extension connected, Sidebar page › Tabs › **Switch to a tab that has the link** (off by default, part of Pro) makes a link from another app whose page is already open in the profile it was routed to bring that tab forward instead of opening a second copy. Where the link goes is decided exactly as before.

## betterlink Pro

Everything that decides where a link goes is free and always will be: routing, Link Rules, modifier keys, config.ts, default apps, Sync, the command line, Arc and bookmarks import, and up to 3 Sidebar Profiles. Pro adds more than 3 Sidebar Profiles, Sidebar Profile themes, Favorites shortcuts and switching to a tab that has the link. **Pro is included, with no license, when you install with Homebrew, from GitHub Releases or from source.** Buying it supports betterlink and its continued development. The download from betterlink.dev starts a 14-day Pro trial on its first run and then needs a license; a Mac that had betterlink set up before Pro existed keeps Pro for life. When Pro ends nothing is deleted: Sidebar Profiles past the third keep working but can't be changed, and themes go back to the browser profile's color.

A license is $20 a year or $59 once, sold through Polar. Paste the key on the General page, or run `betterlink license activate <key>`; `betterlink license status` shows what this Mac has and `betterlink license deactivate` frees it for another Mac. Activating sends Polar the key and the kind of Mac (such as Mac15,3), and betterlink checks the key again about once a week; a license keeps working for 30 days without a network.

## Accepted risks

1. **Another app can reroute your links.** Any program running as you can edit `config.ts` or `rules.json`. betterlink refuses either file if someone else owns it, or if other users can write to it or to its folder. It does not defend against malware already running as you.
   It doesn't lend that program its own permissions, though. The `betterlink` command runs with the permissions of whatever started it (your terminal, a script, an agent), and it refuses to start the way an app is started (`open -a betterlink.app --args agent …`), where it would run with betterlink's own Full Disk Access. Bringing back a settings folder chosen in an earlier version links a symlinked `rules.json` or `config.ts` into the standard folder instead of copying what it points to.
2. **betterlink sees every link you open.** It keeps them in memory only and never sends one anywhere. Its only network requests are the update check (see Updates), unless turned off the daily anonymous usage note (see Anonymous usage stats), and, once you enter a Pro license key, Polar's license check (see betterlink Pro). None of them carries a link or a setting.
3. **A build from source isn't notarized.** Releases are signed and notarized. `make build` and `make install` sign a local build with a Developer ID Application certificate when your keychain has one, and macOS then keeps its permissions (such as Full Disk Access and Accessibility) across rebuilds. If that certificate is betterlink's own (team JJDAHS4TUV), macOS can't tell the build from the release, so the two share those permissions. Without a certificate the build is ad-hoc signed, and macOS forgets its permissions each time you rebuild.
4. **Lookalike domains open in the fallback profile.** For example `exаmple.com` with a Cyrillic а. betterlink doesn't try to detect them.

## Command line and coding agents

betterlink includes a `betterlink` command for people and coding agents (Claude Code, Codex and others). It can change everything the window can:
- Link Rules;
- modifier keys;
- default apps for file types and link schemes;
- the fallback;
- profiles;
- config.ts;
- the Log switch;
- Open at login;
- the menu bar icon;
- automatic update checks;
- anonymous usage stats;
- the link toast;
- the text size;
- default browser;
- the sidebar: Sidebar Profiles (and which browser profile shows each), Favorites, folders and saved links (add, rename, repoint, move, delete, open or close, one or several at once, and a folder's icon: an emoji or a built-in symbol), imports from bookmarks or Arc, and its settings (on or off, shown or hidden, side, width, browsers, tab-strip takeover, switching a routed link to a tab that already has it);
- open tabs in browsers with the Tabs extension: list, open, switch, move, mute, duplicate, reload, navigate, move to a new window, close, close others, close below (the last two leave saved links' tabs open), and save their pages in the sidebar; mute, reload, close and save take several tabs at once;
- a browser's tab helper (the Sidebar page's Set Up);
- Sync: the folder, what syncs, and off;
- the tour: what was seen, showing it, and putting it back.

The app keeps its log in memory only, so the command can't read it. A few sidebar actions still need the sidebar itself: opening a saved link so it holds its tab, Back to Saved Page, and Save This Page Here.

```sh
betterlink sidebar list                                       # every Sidebar Profile, with ids
betterlink sidebar add-link --url https://mail.google.com --to favorites
betterlink sidebar add-folder --name Reading
betterlink sidebar icon set 3f2a --emoji 📚                   # a folder's icon: an emoji, or --symbol star.fill
betterlink sidebar move 3f2a --to favorites --position 1      # the first 4+ characters of an id are enough
betterlink sidebar move 3f2a,9c1d --to top                    # several at once, as Command-click and Shift-click pick them in the sidebar
betterlink sidebar add-folder --name Trip --with 3f2a,9c1d    # a new folder holding them
betterlink sidebar profiles assign --profile Work --browser "Google Chrome" --browserProfile "Profile 1"
betterlink sidebar profiles theme --profile Work --color "#3366CC" --opacity 85 --blur off   # or --reset
betterlink sidebar settings set --side left --width 300
betterlink tabs list
betterlink tabs close-others --tab 1234
betterlink tabs save 1234,1235 --folder "Read later"          # save open tabs in a new folder (or --to favorites, or a folder's id)
betterlink tabs extension                                     # the Tabs extension: its Chrome Web Store page, and its folder
betterlink tabs setup --browser "Google Chrome"               # set up a browser's tab helper, as the Sidebar page does
betterlink tabs setup --browser Safari                         # open Safari Settings at the betterlink Tabs extension, which only you can turn on
betterlink sync set --folder ~/Dropbox/betterlink             # sync through a folder your cloud drive keeps in sync
betterlink sync history                                       # what sync deleted or replaced here; sync restore <id> puts one back
betterlink sync merge --profile Primary                       # make another Mac's "Primary" and this Mac's one profile everywhere
betterlink tour status                                        # every step of the tour, with the command that does it
```

The command ships inside the app at `betterlink.app/Contents/Helpers/betterlink`. **Agents › Install Command** in the window links it into `~/.local/bin`, creating that folder if needed (it never replaces a file, or a link that isn't betterlink's). Or link it yourself, using wherever betterlink.app is (usually `/Applications`):

```sh
mkdir -p ~/.local/bin
ln -s /Applications/betterlink.app/Contents/Helpers/betterlink ~/.local/bin/betterlink
```

If your shell then can't find `betterlink`, `~/.local/bin` isn't on your PATH. Add `export PATH="$HOME/.local/bin:$PATH"` to `~/.zshrc`, or run the command by its full path.

```sh
betterlink status                                    # settings folder, counts, fallback, browsers
betterlink rules list                                # every rule this Mac uses, in order, and which rules for other profiles come first
betterlink rules list --all                          # also the rules synced from Macs with other browsers, which this Mac passes over
betterlink rules profiles                            # the profiles that have rules, as the Link Rules page lists them
betterlink rules list --profile Work                 # one profile's rules, numbered by their place in the full order
betterlink rules add --kind domain --pattern example.com --profile Work
betterlink test https://app.example.com/billing      # where it would open, and why
betterlink keys add --keys option,command --profile Work   # hold ⌥⌘ to open in Work
betterlink test https://example.com --keys option,command  # as if ⌥⌘ were held
betterlink fallback set --browser Brave --profile Personal
betterlink config check                              # type errors in config.ts, exactly as the app sees them
betterlink --llms                                    # the full command list, for agents
betterlink skills add                                # installs one skill per command group for your agents
```

To give an agent betterlink before it is even installed, add the betterlink skill ([skills/betterlink/SKILL.md](skills/betterlink/SKILL.md)). It shows the agent how to find the command, install betterlink with Homebrew when it is missing, and learn the rest from `betterlink --llms`. With [skills](https://github.com/vercel-labs/skills), for Claude Code, Codex, Cursor and other agents:

```sh
npx skills add wkoutre/betterlink
```

With betterlink installed, **Install Skill** on the Agents page adds it for every coding agent found on your Mac in one click (or `betterlink agent-skill install`), and keeps it current as betterlink updates. You can also copy the `skills/betterlink` folder into your agent's skills folder yourself (`~/.claude/skills/` for Claude Code).

How it works:
- It is built with [incur](https://github.com/wevm/incur) and compiled with Bun.
- Every command calls the app's own binary (`Betterlink agent <command> '<json>'`), so each check and each write uses the code the app routes with.
- Writes are locked against the app's own, and a running betterlink picks up changes at once.
- The command never touches the network: incur's update check is off.
- Output is TOON by default, compact and agent-friendly. Use `--json` for JSON.

## Design

The window follows betterlink's design system: `Design/tokens.json` holds the colours (light and dark), type, spacing, radii, sizes and shadows, and is the same file as the "betterlink" Design System artifact. `make tokens` turns it into `Sources/Betterlink/DesignTokens.swift` and the token block at the top of [DESIGN.md](DESIGN.md); `make test` fails if either is out of date. DESIGN.md says how to use them, and what not to do. Every control (buttons, fields, selects, toggles, the sidebar) is drawn from these tokens in `Sources/Betterlink/Controls.swift` and `Components.swift`. The app icon is drawn from code by `scripts/make-icon.swift`, which `make build` turns into `AppIcon.icns`.

## Develop

See [CONTRIBUTING.md](CONTRIBUTING.md) for the toolchain and the rules for testing without touching your real settings. Report security problems privately, as [SECURITY.md](SECURITY.md) describes.

```sh
make test       # fetches the pinned TypeScript compiler, checks design tokens and the tour, then runs swift test
make tour       # after editing Tour/tour.json: regenerates the tour's Swift registry and checks it covers the app
make build      # dist/betterlink.app, with the command inside; needs Bun 1.4.4 (https://bun.sh)
make test-cli   # builds, then runs the command's tests against the built app
dist/betterlink.app/Contents/MacOS/Betterlink --test 'https://app.example.com'   # prints the decision; opens nothing
```

For screenshots and manual checks, these environment variables change how betterlink starts, in any build (`open -n --env NAME=value dist/betterlink.app`):

| Variable | Effect |
|---|---|
| `BETTERLINK_HOME` | Settings folder to use instead of the standard one. Use a temporary folder so tests never touch your real rules. This Mac's own settings (the sidebar, Sync, the toast, the text size) are separate for each such folder too. |
| `BETTERLINK_TABS_SOCKET_DIR` | Folder the sidebar and the browsers' Tabs extensions meet in, instead of the standard one (under `BETTERLINK_HOME`, `tabs-sockets` in there, or a short folder in `/tmp` when that path is too long for a socket). Start the browser under test with the same variables as betterlink, or the two don't meet. |
| `BETTERLINK_TABS_EXTENSION_DIR` | Folder betterlink keeps the Tabs extension in, instead of the standard one (under `BETTERLINK_HOME`, `tabs-extension` in there). |
| `BETTERLINK_APPEARANCE` | `light` or `dark`, regardless of the system setting. |
| `BETTERLINK_PAGE` | Page to open: `rules`, `profiles`, `permissions`, `config`, `general`, `log` (while it is shown), `about`. |
| `BETTERLINK_SYNC_DEVICE` | Tests only: this copy's sync device id, with its own sync settings, so two copies on one Mac sync like two Macs. |
| `BETTERLINK_TRACE` | `1` logs sidebar diagnostics to `trace.log` in the settings folder: how far the sidebar trailed each window drag, each show and hide, each word on the focus from macOS and from the extension, each pairing the focus made or lost, how long each read of the window server's list took, and each closed window with what said it was gone. |
| `BETTERLINK_SHEET` | `rules` or `profiles` opens that editor sheet. |
| `BETTERLINK_TOUR` | What the window does the next time it opens: `welcome` shows the first-run tour, `new` shows What's New if anything is new (nothing is before the first run is over), `off` shows neither. `welcome` and `new` act once. |
| `BETTERLINK_TEST_LINK` | Pre-fills the link tester. |

`Tests/BetterlinkCoreTests/Fixtures/url-vectors.json` comes from `node scripts/gen-url-vectors.mjs`. Node's `URL` follows the same standard as Brave.
