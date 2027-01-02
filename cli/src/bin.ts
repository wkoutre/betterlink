// The betterlink command, for people and coding agents.
//
// Every command is a thin layer over `Betterlink agent <command> '<json>'`,
// the app's own binary: all checks and every write happen in the same Swift
// code the app routes links with, so the CLI can never disagree with the
// window. This file only describes the commands (for --help, --llms, skills
// and MCP) and passes inputs through.
//
// No network: incur's update check is off (`update: false`).

import { execFileSync } from 'node:child_process'
import { existsSync, realpathSync } from 'node:fs'
import { dirname, join } from 'node:path'
import { Cli, Errors, z } from 'incur'

/** What to do when the command runs outside betterlink.app. The app may live
 *  anywhere, and ~/.local/bin may not exist or be on PATH. */
export const appNotFoundHint =
  'Open betterlink and use Agents › Install Command. Or link the command inside the app into a folder on your PATH, ' +
  'using wherever betterlink.app is (usually /Applications): ' +
  'mkdir -p ~/.local/bin && ln -s /Applications/betterlink.app/Contents/Helpers/betterlink ~/.local/bin/betterlink ' +
  '(then add ~/.local/bin to PATH if your shell can\'t find betterlink).'

/** The app binary: BETTERLINK_APP_BINARY (tests), else ../MacOS/Betterlink
 *  next to this executable inside betterlink.app (after following links,
 *  such as ~/.local/bin/betterlink). */
export function appBinary(): string {
  const fromEnv = process.env.BETTERLINK_APP_BINARY
  if (fromEnv) return fromEnv
  const here = realpathSync(process.execPath)
  const candidate = join(dirname(here), '..', 'MacOS', 'Betterlink')
  if (existsSync(candidate)) return candidate
  throw new Errors.IncurError({
    code: 'APP_NOT_FOUND',
    message: `Couldn't find betterlink.app next to ${here}.`,
    hint: appNotFoundHint,
  })
}

type Envelope = { version: number; ok: boolean; data?: unknown; error?: string }

/** Why this command line can't run as typed (`readWords`), told by `core`, so
 *  it reads like every other refusal and nothing was changed. */
let misread: string | undefined

/** Runs one agent command in the app binary and returns its data. */
export function core(command: string, input: Record<string, unknown> = {}): unknown {
  if (misread) throw new Errors.IncurError({ code: 'REFUSED', message: misread })
  const clean = Object.fromEntries(Object.entries(input).filter(([, v]) => v !== undefined))
  // Outside the try, so APP_NOT_FOUND and its hint reach the caller unchanged.
  const app = appBinary()
  let out: string
  try {
    out = execFileSync(app, ['agent', command, JSON.stringify(clean)], { encoding: 'utf8', maxBuffer: Infinity })
  } catch (e) {
    // Non-zero exit: the envelope is still on stdout. (An answer is never cut
    // short: with a maxBuffer, a change that was saved read as a failure.)
    out = (e as { stdout?: string }).stdout ?? ''
    if (!out) throw new Errors.IncurError({ code: 'APP_FAILED', message: `betterlink didn't answer: ${String(e)}` })
  }
  let env: Envelope
  try {
    env = JSON.parse(out) as Envelope
  } catch {
    throw new Errors.IncurError({ code: 'BAD_ANSWER', message: `betterlink gave an answer that isn't JSON: ${out.slice(0, 200)}` })
  }
  if (!env.ok) throw new Errors.IncurError({ code: 'REFUSED', message: env.error ?? 'betterlink refused the change.' })
  return env.data ?? { ok: true }
}

const profileOptions = {
  profile: z.string().describe('Profile name ("Work") or folder ("Profile 1")'),
  browser: z.string().optional().describe('Browser name ("Google Chrome") or bundle id; needed when two browsers have the profile'),
}

/** An on/off switch: something that is one or the other until changed. A
 *  z.boolean() option is for asking a command to do more, off when left out. */
const onOff = (what: string) => z.enum(['on', 'off']).describe(`on or off: ${what}`)
const isOn = (v: 'on' | 'off') => v === 'on'

/** A rule's other profiles, in order. Repeat the option for each one. */
const then = z.array(z.string()).optional()
  .describe('Another profile for the rule, used on a Mac that doesn\'t have the ones before it: "Primary", or "Brave:Primary" to name the browser. Repeat for more, in order')

/** `--then none` removes a rule's other profiles. */
const thenInput = (v: string[] | undefined) => v === undefined ? undefined : v.length === 1 && v[0] === 'none' ? [] : v

const kind = z.enum(['domain', 'startsWith', 'contains'])
  .describe('domain: the site and its subdomains; startsWith: a link prefix; contains: text anywhere in the link')

/** `--all`: also what this Mac passes over, for profiles it doesn't have (synced from another Mac). */
const all = z.boolean().optional()
  .describe('Also list what this Mac passes over: rules synced from another Mac for a browser or profile this Mac doesn\'t have (appliesHere: false)')

const rules = Cli.create('rules', { description: 'Link Rules: the first rule that matches a link decides where it opens' })
  .command('list', {
    description: 'List the rules this Mac uses in the order they are checked, each with the rules for other profiles that can take the same links',
    options: z.object({
      profile: z.string().optional().describe('Only this profile\'s rules, still numbered by their place in the full list'),
      browser: z.string().optional().describe('Browser name or bundle id, with --profile, when two browsers have the profile'),
      all,
    }),
    run: (c) => core('rules.list', c.options),
  })
  .command('profiles', {
    description: 'List the profiles that have rules, as the Link Rules page does: rule count, positions, and how many another profile\'s rule hides',
    options: z.object({ all }),
    run: (c) => core('rules.profiles', c.options),
  })
  .command('add', {
    description: 'Add a rule',
    options: z.object({
      kind,
      pattern: z.string().describe('example.com, https://app.example.com/billing, or text'),
      ...profileOptions,
      then,
      position: z.number().int().positive().optional().describe('1 puts it first; default is last'),
    }),
    run: (c) => core('rules.add', { ...c.options, then: thenInput(c.options.then) }),
  })
  .command('update', {
    description: 'Change a rule',
    args: z.object({ id: z.string().describe('Rule id from rules list') }),
    options: z.object({
      kind: kind.optional(),
      pattern: z.string().optional(),
      profile: z.string().optional().describe('The first choice: profile name or folder'),
      browser: z.string().optional(),
      then: then.describe('Replaces the rule\'s other profiles, in order: "Primary" or "Brave:Primary", repeated. --then none removes them'),
    }),
    run: (c) => core('rules.update', { id: c.args.id, ...c.options, then: thenInput(c.options.then) }),
  })
  .command('remove', {
    description: 'Remove a rule',
    args: z.object({ id: z.string().describe('Rule id from rules list') }),
    run: (c) => core('rules.remove', { id: c.args.id }),
  })
  .command('move', {
    description: 'Move a rule to a new position',
    args: z.object({ id: z.string().describe('Rule id from rules list') }),
    options: z.object({ to: z.number().int().positive().describe('New position, starting at 1') }),
    run: (c) => core('rules.move', { id: c.args.id, to: c.options.to }),
  })

const keyNames = z.string()
  .describe('Modifier keys, comma separated: control, option, shift, command (or ctrl, alt, cmd). Example: option,command. Leave out control: in most apps a Control-click opens a menu instead of the link')

const keys = Cli.create('keys', {
  description: 'Modifier keys: hold them while clicking a link to open it in a profile. Checked before config.ts and Link Rules; the keys must match exactly',
})
  .command('list', {
    description: 'List the modifier key rules this Mac uses',
    options: z.object({ all }),
    run: (c) => core('keys.list', c.options),
  })
  .command('add', {
    description: 'Open links clicked while holding these keys in a profile',
    options: z.object({ keys: keyNames, ...profileOptions }),
    run: (c) => core('keys.add', c.options),
  })
  .command('update', {
    description: 'Change the keys or the profile of a modifier key rule',
    args: z.object({ id: z.string().describe('Id from keys list') }),
    options: z.object({
      keys: keyNames.optional(),
      profile: z.string().optional(),
      browser: z.string().optional(),
    }),
    run: (c) => core('keys.update', { id: c.args.id, ...c.options }),
  })
  .command('remove', {
    description: 'Remove a modifier key rule',
    args: z.object({ id: z.string().describe('Id from keys list') }),
    run: (c) => core('keys.remove', { id: c.args.id }),
  })

const fallback = Cli.create('fallback', { description: 'Where links that match no rule open' })
  .command('get', { description: 'Show the fallback profile', run: () => core('fallback.get') })
  .command('set', {
    description: 'Set the fallback profile',
    options: z.object(profileOptions),
    run: (c) => core('fallback.set', c.options),
  })

const profiles = Cli.create('profiles', { description: 'Browser profiles that rules can open links in' })
  .command('list', { description: 'List profiles, grouped by browser', run: () => core('profiles.list') })
  .command('add', {
    description: 'Add a profile by hand',
    options: z.object({
      browser: z.string().describe('Browser name or bundle id (see browsers list)'),
      directory: z.string().describe('Chromium folder ("Default", "Profile 1"; see chrome://version) or Firefox profile name'),
      name: z.string().describe('Name shown in betterlink'),
      color: z.string().optional().describe('Colour like #5B8DEF'),
    }),
    run: (c) => core('profiles.add', c.options),
  })
  .command('update', {
    description: 'Rename or recolour a profile. The name and color stay when the browser is read again (not a Dia name: Dia finds a profile by it)',
    options: z.object({
      browser: z.string(),
      directory: z.string(),
      name: z.string().optional(),
      color: z.string().optional(),
    }),
    run: (c) => core('profiles.update', c.options),
  })
  .command('remove', {
    description: 'Remove a profile (refused while a rule or the fallback uses it)',
    options: z.object({ browser: z.string(), directory: z.string() }),
    run: (c) => core('profiles.remove', c.options),
  })
  .command('import', {
    description: "Read every installed browser's profile list, keeping names and colors chosen in betterlink, and profiles links are sent to (needs access to other apps' data; a terminal usually has it)",
    run: () => core('profiles.import'),
  })

const browsers = Cli.create('browsers', { description: 'Browsers betterlink supports that are installed' })
  .command('list', { description: 'List installed browsers', run: () => core('browsers.list') })

const settings = Cli.create('settings', { description: "betterlink's own settings" })
  .command('get', { description: 'Show settings', run: () => core('settings.get') })
  .command('set', {
    description: 'Show or hide the Log page',
    options: z.object({ showLog: onOff('show the Log page in the sidebar') }),
    run: (c) => core('settings.set', { showLog: isOn(c.options.showLog) }),
  })

const config = Cli.create('config', { description: 'config.ts: optional TypeScript rules that run before Link Rules' })
  .command('path', { description: "Show config.ts's path", run: () => core('config.path') })
  .command('init', { description: 'Create a starter config.ts (never overwrites)', run: () => core('config.init') })
  .command('check', {
    description: 'Type-check config.ts exactly as betterlink does and list the errors; exits with 1 when there are any. Warnings name returns that may not be a profile on this Mac',
    run: () => {
      const found = core('config.check')
      if ((found as { errors?: unknown[] }).errors?.length) process.exitCode = 1
      return found
    },
  })

const defaultBrowser = Cli.create('default-browser', { description: 'Whether betterlink is the default browser' })
  .command('get', { description: 'Show whether betterlink is the default browser', run: () => core('default-browser.get') })
  .command('set', {
    description: 'Ask macOS to make betterlink the default browser (the user must confirm)',
    run: () => core('default-browser.set'),
  })

// Which app opens each file type or link scheme. The choices are in
// rules.json (so Sync carries them); the app puts each one in place with
// Launch Services, and macOS asks the person to confirm every change on
// macOS 26.4 and later (Use or Keep). The commands wait for the answer.
const appTarget = {
  extension: z.string().optional().describe('A file extension, such as md or csv'),
  type: z.string().optional().describe('A file type identifier, such as public.plain-text'),
  scheme: z.string().optional().describe('A link scheme other than http and https, such as mailto or tel'),
}
const defaultApps = Cli.create('default-apps', {
  description:
    'Which app opens each file type (.md in Zed) or link scheme (mailto in Mail). Saved choices sync to your other Macs, ' +
    'where they are applied from the Default Apps page or default-apps apply. macOS asks you to confirm each change',
})
  .command('list', {
    description: 'The saved choices, and whether this Mac follows each one (applied, notApplied, appMissing)',
    run: () => core('default-apps.list'),
  })
  .command('show', {
    description: 'The app a file type or scheme opens in now, and the apps that can open it',
    options: z.object(appTarget),
    run: (c) => core('default-apps.show', c.options),
  })
  .command('set', {
    description: 'Open a file type or scheme in an app on this Mac, and save the choice. Give one of --extension, --type, --scheme',
    options: z.object({ ...appTarget, app: z.string().describe('The app: its name (Zed), bundle id (dev.zed.Zed) or path') }),
    run: (c) => core('default-apps.set', c.options),
  })
  .command('remove', {
    description: 'Stop keeping an app for a file type or scheme; --restore also puts back the app it opened in before betterlink changed it',
    options: z.object({ ...appTarget, restore: z.boolean().optional().describe('Put back the app it opened in before (macOS asks)') }),
    run: (c) => core('default-apps.remove', c.options),
  })
  .command('apply', {
    description: 'Make this Mac follow the saved choices (all, or one with --extension, --type or --scheme), such as ones synced from another Mac',
    options: z.object(appTarget),
    run: (c) => core('default-apps.apply', c.options),
  })

const login = Cli.create('login', { description: 'Open betterlink when you log in' })
  .command('get', { description: 'Show whether betterlink opens at login', run: () => core('login.get') })
  .command('set', {
    description: 'Turn Open at login on or off',
    options: z.object({ enabled: onOff('open betterlink when you log in') }),
    run: (c) => core('login.set', { enabled: isOn(c.options.enabled) }),
  })

const menuBar = Cli.create('menu-bar', { description: "betterlink's menu bar icon (this Mac only)" })
  .command('get', { description: 'Show whether the menu bar icon is shown', run: () => core('menu-bar.get') })
  .command('set', {
    description: 'Show or hide the menu bar icon (when hidden, open betterlink from Spotlight to see its window)',
    options: z.object({ shown: onOff('show betterlink in the menu bar') }),
    run: (c) => core('menu-bar.set', { shown: isOn(c.options.shown) }),
  })

const toast = Cli.create('toast', {
  description: 'The small toast saying which profile a rule chose (this Mac only; on by default)',
})
  .command('get', { description: 'Show whether the toast is on, and where it appears', run: () => core('toast.get') })
  .command('set', {
    description: 'Turn the toast on or off, or move it to the top or bottom of the screen',
    options: z.object({
      shown: onOff('show a toast when a rule picks the profile').optional(),
      position: z.enum(['top', 'bottom']).optional().describe('top or bottom middle of the screen'),
    }),
    run: (c) => core('toast.set', {
      shown: c.options.shown === undefined ? undefined : isOn(c.options.shown),
      position: c.options.position,
    }),
  })

const ask = Cli.create('ask', {
  description:
    'Ask where: hold these keys while clicking a link in another app to choose where it opens or which folder saves it (this Mac only; off by default)',
})
  .command('get', { description: 'Show the keys that ask, or that it is off', run: () => core('ask.get') })
  .command('set', {
    description: 'Set the keys that ask (two or more, exactly as held), or turn it off',
    options: z.object({
      keys: z
        .string()
        .describe('Comma-separated control, option, shift, command ("option,shift"), or "off"'),
    }),
    run: (c) =>
      core('ask.set', {
        keys: c.options.keys.trim().toLowerCase() === 'off' ? [] : c.options.keys.split(',').map((k) => k.trim()).filter(Boolean),
      }),
  })

const textSize = Cli.create('text-size', {
  description: "How large betterlink draws its text, in its window and in the sidebar (this Mac only; 13 pt by default)",
})
  .command('get', { description: 'Show the text size, in words and in points, and the sizes there are', run: () => core('text-size.get') })
  .command('set', {
    description: 'Choose the text size. An open betterlink window and its sidebars change at once, with rows, buttons and icons to match',
    options: z.object({
      size: z.enum(['small', 'default', 'large', 'larger', 'largest'])
        .describe('small (12 pt), default (13 pt), large (14 pt), larger (16 pt) or largest (18 pt)'),
    }),
    run: (c) => core('text-size.set', { size: c.options.size }),
  })

const updates = Cli.create('updates', { description: 'Automatic updates (this Mac only)' })
  .command('get', {
    description: 'Show the version, whether betterlink checks for updates by itself, and whether it installs them',
    run: () => core('updates.get'),
  })
  .command('set', {
    description: 'Turn the hourly update check, or installing updates without asking, on or off',
    options: z.object({
      automatic: onOff('check GitHub for a newer betterlink once an hour').optional(),
      install: onOff('download updates in the background and install them while the Mac is idle, instead of asking first').optional(),
    }),
    run: (c) => core('updates.set', {
      automatic: c.options.automatic === undefined ? undefined : isOn(c.options.automatic),
      install: c.options.install === undefined ? undefined : isOn(c.options.install),
    }),
  })

const analytics = Cli.create('analytics', {
  description: 'Anonymous usage stats: one note a day with the version, macOS and which features are on (this Mac only; on by default)',
})
  .command('get', {
    description: 'Show whether usage stats are on, whether this build sends them, and every field the note carries',
    run: () => core('analytics.get'),
  })
  .command('set', {
    description: 'Turn anonymous usage stats on or off. Off stops them at once and forgets this Mac\'s random id',
    options: z.object({ enabled: onOff('send one anonymous note a day') }),
    run: (c) => core('analytics.set', { enabled: isOn(c.options.enabled) }),
  })

// The sidebar's saved things (sidebar.json): Sidebar Profiles, Favorites,
// folders, saved links, which browser profile shows which, imports. Ids come
// from `sidebar list`; the first 4+ characters of an id are enough.
const sidebarProfileOption = {
  profile: z.string().optional().describe('Sidebar Profile name or id; needed when there is more than one'),
}
const whereOptions = {
  to: z.string().optional().describe('"favorites", "top", or a folder id'),
  position: z.number().int().positive().optional().describe('1 puts it first; default is last'),
}
// One id, or several with commas between them: what the sidebar does for
// several picked rows (Command-click, Shift-click).
const idList = (text: string) => text.split(',').map((t) => t.trim()).filter(Boolean)
const oneOrSeveral = (text: string) => {
  const ids = idList(text)
  return ids.length > 1 ? { ids } : { id: ids[0] ?? text }
}
const tabList = (text: string) => {
  const ids = idList(text).map(Number)
  if (ids.length === 0 || ids.some((n) => !Number.isInteger(n))) {
    throw new Errors.IncurError({ code: 'REFUSED', message: 'Give tab ids from tabs list, comma separated, such as 12,34.' })
  }
  return ids
}
const browserProfileOptions = {
  browser: z.string().describe('Browser name ("Google Chrome") or bundle id'),
  browserProfile: z.string().describe('The browser profile\'s folder: "Default", "Profile 1" (profiles list)'),
  space: z
    .string()
    .optional()
    .describe('Dia only: a Space that runs on that profile\'s data, by the name its window title starts with ("Montclair Pod"). A target of its own'),
}

const sidebarProfiles = Cli.create('profiles', {
  description: 'Sidebar Profiles: each holds its own Favorites and folders, and shows for the browser profiles assigned to it',
})
  .command('add', {
    description: 'Make a Sidebar Profile',
    options: z.object({ name: z.string() }),
    run: (c) => core('sidebar.profiles.add', c.options),
  })
  .command('rename', {
    description: 'Rename a Sidebar Profile',
    options: z.object({ profile: z.string().describe('Its current name or id'), name: z.string().describe('The new name') }),
    run: (c) => core('sidebar.profiles.rename', c.options),
  })
  .command('remove', {
    description: 'Delete a Sidebar Profile and everything saved in it (the last one stays)',
    options: z.object({
      profile: z.string().describe('Name or id'),
      withContents: z.boolean().optional().describe('Needed to delete one that has things in it'),
    }),
    run: (c) => core('sidebar.profiles.remove', c.options),
  })
  .command('assign', {
    description: 'Show this Sidebar Profile for a browser profile or Dia Space (this Mac only; never synced). Nothing shows a Sidebar Profile until it is assigned',
    options: z.object({ profile: z.string().describe('Sidebar Profile name or id'), ...browserProfileOptions }),
    run: (c) => core('sidebar.profiles.assign', c.options),
  })
  .command('theme', {
    description: "How a Sidebar Profile's sidebar is drawn: its color, opacity and blur. By default it takes the browser profile's own color, solid; give only what to change",
    options: z.object({
      ...sidebarProfileOption,
      color: z.string().optional().describe('"browser" (the browser profile\'s color), "none" (the standard look), a swatch (grey, blue, red, yellow, green, pink, purple, cyan, orange) or a color such as #3366CC'),
      opacity: z.number().min(0).max(100).optional().describe('Percent, 0 to 100. Below 100 what is behind the sidebar shows through; raised to what keeps the text readable'),
      blur: onOff('blur what shows through, or show it as it is').optional(),
      reset: z.boolean().optional().describe('Back to the standard theme'),
    }),
    run: (c) => {
      const o = c.options
      return core('sidebar.profiles.theme', {
        profile: o.profile,
        color: o.color,
        opacity: o.opacity,
        blur: o.blur && isOn(o.blur),
        reset: o.reset,
      })
    },
  })
  .command('unassign', {
    description: 'Show no Sidebar Profile for a browser profile or Dia Space, only its tabs',
    options: z.object(browserProfileOptions),
    run: (c) => core('sidebar.profiles.unassign', c.options),
  })

const sidebarSettings = Cli.create('settings', { description: 'The sidebar on this Mac: on or off, shown or hidden, side, width, browsers' })
  .command('get', { description: 'Show the sidebar settings. shown and width are what a window gets when nothing was chosen for it; a window hidden with the shortcut, or with its edge dragged, has its own', run: () => core('sidebar.settings.get') })
  .command('set', {
    description: 'Change the sidebar settings; the running app applies them at once',
    options: z.object({
      enabled: onOff('the sidebar').optional(),
      shown: onOff('show it in every window, or hide it and give the windows their space back (the shortcut does one window)').optional(),
      side: z.enum(['left', 'right']).optional(),
      width: z
        .number()
        .refine((w) => w === 56 || (w >= 200 && w <= 440), { message: 'width is 56 (icons only) or 200 to 440' })
        .optional()
        .describe("Points for every window's sidebar: 56 for icons only, or 200 to 440 (dragging an edge sets one window's)"),
      takeOverTabs: onOff("switch the browser's own tab strip to its collapsed vertical tabs").optional(),
      peekOnEdge: onOff("bring a hidden or full-screen window's sidebar over the page while the pointer rests against the screen's edge on its side").optional(),
      newTabsFirst: onOff(
        'a tab you open as a new tab (⌘T, the browser\'s +, the sidebar\'s New Tab field) moves to the top of the list, under the pinned tabs, in the browser\'s order too (off by default)',
      ).optional(),
      switchToOpenTab: onOff(
        'a link from another app whose page is already open in the profile it goes to switches to that tab (needs the Tabs extension there; off by default)',
      ).optional(),
      browsers: z.string().optional().describe('Browsers it attaches to, comma separated names or bundle ids'),
      shortcut: z.string().optional().describe('The show/hide shortcut, Command, Control or Option with a key: "ctrl+opt+s", "cmd+shift+s" or "⌃⌥S"'),
      findShortcut: z.string().optional().describe('The Command Bar shortcut, Command, Control or Option with a key: "ctrl+opt+f", "cmd+k" or "⌃⌥F"'),
      favoriteShortcuts: z
        .string()
        .optional()
        .describe(
          'Shortcuts that visit the first nine Favorites while a browser window with a sidebar is in front: "cmd" (⌘1 to ⌘9, the default), other keys to hold with the digits ("ctrl+opt"), "off", or up to nine comma-separated shortcuts ("cmd+1,none,ctrl+opt+k")',
        ),
      saveTabShortcut: z
        .string()
        .optional()
        .describe(
          'Adds the tab you are on to the Favorites while a browser window with a sidebar is in front: Command, Control or Option with a key ("cmd+d"), or "none" (the default)',
        ),
      recentBackShortcut: z
        .string()
        .optional()
        .describe(
          'Previous Tab. With tabPreviews on: moves the tab switcher\'s choice back one card while its keys are held ("ctrl+shift+tab"). Off: back to the tab the browser profile in front had before. Command, Control or Option with a key, or "none" (the default)',
        ),
      recentForwardShortcut: z
        .string()
        .optional()
        .describe(
          'Next Tab. With tabPreviews on: the tab you were on before, and while its keys are held each press moves the tab switcher one card on ("ctrl+tab"). Off: forward again after Previous Tab. Command, Control or Option with a key, or "none" (the default)',
        ),
      tabPreviews: onOff(
        "while Next Tab's or Previous Tab's keys are held, show the window's tabs as cards with a picture of each page, most recent first, and switch to the chosen one when the keys are let go (on by default)",
      ).optional(),
      tabAboveShortcut: z
        .string()
        .optional()
        .describe(
          'Tab Above: the open tab above the one you are on, in the order the sidebar shows them, wrapping at the top. Command, Control or Option with a key ("cmd+up"), or "none" (the default)',
        ),
      tabBelowShortcut: z
        .string()
        .optional()
        .describe(
          'Tab Below: the open tab below, in the sidebar\'s order, wrapping at the bottom. Command, Control or Option with a key ("cmd+down"), or "none" (the default)',
        ),
      undoShortcut: z
        .string()
        .optional()
        .describe(
          'Undo in the sidebar while a browser window with a sidebar is in front (⌘Z works while the sidebar has the keyboard). Command, Control or Option with a key ("ctrl+opt+z", the default), or "none"',
        ),
      redoShortcut: z
        .string()
        .optional()
        .describe('Redo in the sidebar, as undoShortcut. Command, Control or Option with a key ("ctrl+opt+shift+z", the default), or "none"'),
      copyCleanLinkShortcut: z
        .string()
        .optional()
        .describe(
          'Copy Clean Link: copies the address of the tab you are on without trackers (utm_source, fbclid and the like). Command, Control or Option with a key ("cmd+shift+c"), or "none" (the default)',
        ),
      shortcutToasts: onOff('show a small note in the sidebar when one of its shortcuts works (on by default)').optional(),
      shortcutToastsPosition: z.enum(['top', 'bottom']).optional().describe('Where that note sits in the sidebar (top by default)'),
      shortcutToastsOff: z
        .string()
        .optional()
        .describe(
          'Shortcuts whose note is off, comma-separated (favoriteShortcuts, saveTabShortcut, recentBackShortcut, recentForwardShortcut, tabAboveShortcut, tabBelowShortcut, undoShortcut, redoShortcut, copyCleanLinkShortcut), or "none"',
        ),
    }),
    run: (c) => {
      const o = c.options
      return core('sidebar.settings.set', {
        enabled: o.enabled && isOn(o.enabled),
        shown: o.shown && isOn(o.shown),
        side: o.side,
        width: o.width,
        takeOverTabs: o.takeOverTabs && isOn(o.takeOverTabs),
        peekOnEdge: o.peekOnEdge && isOn(o.peekOnEdge),
        newTabsFirst: o.newTabsFirst && isOn(o.newTabsFirst),
        switchToOpenTab: o.switchToOpenTab && isOn(o.switchToOpenTab),
        browsers: o.browsers?.split(',').map((b) => b.trim()).filter(Boolean),
        shortcut: o.shortcut,
        findShortcut: o.findShortcut,
        favoriteShortcuts: o.favoriteShortcuts,
        saveTabShortcut: o.saveTabShortcut,
        recentBackShortcut: o.recentBackShortcut,
        recentForwardShortcut: o.recentForwardShortcut,
        tabPreviews: o.tabPreviews && isOn(o.tabPreviews),
        tabAboveShortcut: o.tabAboveShortcut,
        tabBelowShortcut: o.tabBelowShortcut,
        undoShortcut: o.undoShortcut,
        redoShortcut: o.redoShortcut,
        copyCleanLinkShortcut: o.copyCleanLinkShortcut,
        shortcutToasts: o.shortcutToasts && isOn(o.shortcutToasts),
        shortcutToastsPosition: o.shortcutToastsPosition,
        shortcutToastsOff: o.shortcutToastsOff,
      })
    },
  })

const sidebarIcon = Cli.create('icon', {
  description:
    "An icon of your choosing for a folder (in place of the folder glyph) or a Favorite or saved link (in place of its site's icon): an emoji, or a built-in symbol (synced with it)",
})
  .command('set', {
    description: 'Give a folder, Favorite or saved link an emoji or a built-in symbol (give one of --emoji and --symbol)',
    args: z.object({ id: z.string().describe('Folder, Favorite or saved link id from sidebar list') }),
    options: z.object({
      emoji: z.string().optional().describe('One emoji, such as 📚'),
      symbol: z.string().optional().describe('A built-in symbol\'s name, such as star.fill or folder.badge.person.crop (the SF Symbols app lists them)'),
      ...sidebarProfileOption,
    }),
    run: (c) => core('sidebar.folders.icon', { id: c.args.id, ...c.options }),
  })
  .command('clear', {
    description: "Take the icon away: a folder shows the folder glyph again, a link its site's icon",
    args: z.object({ id: z.string().describe('Folder, Favorite or saved link id from sidebar list') }),
    options: z.object(sidebarProfileOption),
    run: (c) => core('sidebar.folders.icon', { id: c.args.id, profile: c.options.profile, clear: true }),
  })

// Chrome's tab group colors: a tab group's, and a sidebar folder's.
const groupColor = z.enum(['grey', 'blue', 'red', 'yellow', 'green', 'pink', 'purple', 'cyan', 'orange'])

const sidebarColor = Cli.create('color', {
  description: "A folder's color, one of Chrome's tab group colors, on its glyph (synced with the folder)",
})
  .command('set', {
    description: "Color a folder's glyph; it is drawn as dark or light as reads on the sidebar",
    args: z.object({ id: z.string().describe('Folder id from sidebar list') }),
    options: z.object({ color: groupColor, ...sidebarProfileOption }),
    run: (c) => core('sidebar.folders.color', { id: c.args.id, ...c.options }),
  })
  .command('clear', {
    description: "Take a folder's color away",
    args: z.object({ id: z.string().describe('Folder id from sidebar list') }),
    options: z.object(sidebarProfileOption),
    run: (c) => core('sidebar.folders.color', { id: c.args.id, profile: c.options.profile, clear: true }),
  })

const sidebar = Cli.create('sidebar', {
  description: "The sidebar's saved things: Sidebar Profiles, Favorites, folders and saved links, imports, and its settings",
})
  .command('list', { description: 'Every Sidebar Profile with its Favorites and folders (and their icons), with ids', run: () => core('sidebar.list') })
  .command(sidebarProfiles)
  .command('add-folder', {
    description: 'Make a folder, empty or holding things you already saved (--with, the sidebar\'s New Folder with Selection)',
    options: z.object({
      name: z.string(),
      ...sidebarProfileOption,
      to: z.string().optional().describe('"top" or a folder id to put it in'),
      position: whereOptions.position,
      with: z.string().optional().describe('Ids to move into the new folder, comma separated; it then stands where the first of them stood unless --to or --position says otherwise'),
    }),
    run: (c) => {
      const { with: holding, ...rest } = c.options
      return core('sidebar.folders.add', holding === undefined ? rest : { ...rest, with: idList(holding) })
    },
  })
  .command('open-folder', {
    description: "Open every saved link in a folder (and the folders inside it) that isn't open yet, in the focused browser window (the folder's Open All)",
    args: z.object({ id: z.string().describe('Folder id from sidebar list') }),
    options: z.object(sidebarProfileOption),
    run: (c) => core('sidebar.folders.open', { id: c.args.id, profile: c.options.profile }),
  })
  .command('undo', {
    description:
      "Undo the last thing done in the sidebar or by these commands (a move, a removal, a rename, tabs the sidebar closed), as ⌘Z in the sidebar does",
    options: z.object({ skip: z.boolean().optional().describe('Pass over closed tabs whose browser is gone, without opening them') }),
    run: (c) => core('sidebar.undo', c.options),
  })
  .command('redo', {
    description: 'Do again what undo took back, as ⇧⌘Z in the sidebar does',
    options: z.object({ skip: z.boolean().optional().describe('Pass over closed tabs whose browser is gone, without closing them') }),
    run: (c) => core('sidebar.redo', c.options),
  })
  .command('history', {
    description: 'What undo and redo would do, the next one first',
    run: () => core('sidebar.history', {}),
  })
  .command('close-folder-tabs', {
    description: "Close the open tabs of a folder's saved links; the links stay saved (the folder's Close All Tabs)",
    args: z.object({ id: z.string().describe('Folder id from sidebar list') }),
    options: z.object(sidebarProfileOption),
    run: (c) => core('sidebar.folders.close-tabs', { id: c.args.id, profile: c.options.profile }),
  })
  .command('add-link', {
    description: 'Save a link in a folder, at the top level, or as a Favorite',
    options: z.object({ url: z.string(), title: z.string().optional(), ...sidebarProfileOption, ...whereOptions }),
    run: (c) => core('sidebar.links.add', c.options),
  })
  .command('update', {
    description: 'Rename a Favorite, folder or saved link, or point a link at another page',
    args: z.object({ id: z.string().describe('Id from sidebar list') }),
    options: z.object({ name: z.string().optional().describe('New name or title'), url: z.string().optional(), ...sidebarProfileOption }),
    run: (c) => core('sidebar.items.update', { id: c.args.id, ...c.options }),
  })
  .command('move', {
    description: 'Move or reorder a Favorite, folder or saved link (into Favorites, a folder, or the top level), or several together with --to',
    args: z.object({ id: z.string().describe('Id from sidebar list, or several with commas between them') }),
    options: z.object({ ...sidebarProfileOption, ...whereOptions }),
    run: (c) => core('sidebar.items.move', { ...oneOrSeveral(c.args.id), ...c.options }),
  })
  .command('remove', {
    description: 'Delete a Favorite, folder or saved link, or several at once',
    args: z.object({ id: z.string().describe('Id from sidebar list, or several with commas between them') }),
    options: z.object({ ...sidebarProfileOption, withContents: z.boolean().optional().describe('Needed to delete a folder that has things in it') }),
    run: (c) => core('sidebar.items.remove', { ...oneOrSeveral(c.args.id), ...c.options }),
  })
  .command('expand', {
    description: 'Open or close a folder, or every folder with --all (as Option-click on a folder does)',
    args: z.object({ id: z.string().optional().describe('Folder id from sidebar list; leave out with --all') }),
    options: z.object({
      ...sidebarProfileOption,
      open: onOff('the folder'),
      all: z.boolean().optional().describe('Every folder in the Sidebar Profile, at every depth'),
    }),
    run: (c) => core('sidebar.items.expand', { id: c.args.id, all: c.options.all, profile: c.options.profile, expanded: isOn(c.options.open) }),
  })
  .command(sidebarIcon)
  .command(sidebarColor)
  .command('import', {
    description: 'Import bookmarks (into one closed folder) or Arc\'s sidebar (each Space becomes a Sidebar Profile)',
    options: z.object({
      from: z.enum(['browser', 'file', 'arc']).describe('browser: a Chromium profile\'s bookmarks; file: bookmarks.html, a Bookmarks file or StorableSidebar.json; arc: Arc on this Mac'),
      path: z.string().optional().describe('With from file'),
      browser: z.string().optional().describe('With from browser'),
      browserProfile: z.string().optional().describe('With from browser: "Default", "Profile 1"'),
      replace: z.boolean().optional().describe('Arc: refill the Sidebar Profiles an earlier import of the same Spaces made, instead of adding copies'),
      link: z.boolean().optional().describe('Arc: show each new Sidebar Profile for the browser profile with its name (see suggested)'),
      ...sidebarProfileOption,
    }),
    run: (c) => core('sidebar.import', c.options),
  })
  .command(sidebarSettings)

// Live tabs, through the browser's Tabs extension. Tab and window ids come from `tabs list`.
const tabId = z.object({
  tab: z.number().int().describe('Tab id from tabs list'),
  browser: z.string().optional().describe('Only when two browsers have a tab with this id'),
})
// One tab (--tab) or several (--tabs 12,34), for what the sidebar does to
// several picked tabs.
const tabIds = z.object({
  tab: z.number().int().optional().describe('Tab id from tabs list'),
  tabs: z.string().optional().describe('Several tab ids, comma separated'),
  browser: z.string().optional().describe('Only when two browsers have a tab with one of these ids'),
})
const severalTabs = (o: { tab?: number; tabs?: string; browser?: string }) => ({
  tab: o.tab,
  tabs: o.tabs === undefined ? undefined : tabList(o.tabs),
  browser: o.browser,
})
// Chrome's tab groups (Tabs extension 0.4 and later).
const groupId = z.object({
  group: z.number().int().describe('Group id from tabs list'),
  browser: z.string().optional().describe('Only when two browsers have a group with this id'),
})
const tabs = Cli.create('tabs', { description: 'Open tabs in browsers with the betterlink Tabs extension: list, open, close, move and more' })
  .command('list', { description: 'Every connected browser window and its tabs', run: () => core('tabs.list') })
  .command('extension', {
    description: "Where to get the Tabs extension: its Chrome Web Store page, and the folder on this Mac for Load unpacked",
    options: z.object({
      open: z
        .string()
        .optional()
        .describe('A browser ("Google Chrome"): also open the extension\'s Chrome Web Store page there, or the add-on in Firefox and Zen (the setup guide\'s Open Chrome Web Store)'),
    }),
    run: (c) => core('tabs.extension', c.options.open === undefined ? {} : { open: c.options.open }),
  })
  .command('helpers', {
    description: "Each installed browser the sidebar can attach to, whether its tab helper is set up (for Safari, whether its extension is on), and which of its profiles have the Tabs extension connected, and whether each sent its tabs (tabs: false names what it still waits for: waitingOn, the browser call that hasn't answered, or answers: false when the copy doesn't answer at all). For Safari, otherCopies lists other copies of betterlink's extension registered on this Mac, which Safari may reach instead; the running betterlink takes the extension back",
    run: () => core('tabs.helper.list'),
  })
  .command('setup', {
    description:
      "Set up a browser's tab helper: writes one file into the browser's NativeMessagingHosts folder (for Brave and Dia, into Chrome's too, which they read) so it can start betterlink's helper (the Sidebar page's Set Up). For Safari it opens Safari Settings at the betterlink Tabs extension, which only you can turn on",
    options: z.object({
      browser: z.string().describe('Browser name ("Google Chrome") or bundle id, from tabs helpers'),
      remove: onOff('remove the file instead (the Sidebar page\'s Uninstall)').optional(),
    }),
    run: (c) => core('tabs.helper.set', { browser: c.options.browser, remove: c.options.remove && isOn(c.options.remove) }),
  })
  .command('open', {
    description: 'Open a page in a new tab',
    args: z.object({ url: z.string().describe('An http, https or file address, or a browser page such as chrome://settings') }),
    options: z.object({
      window: z.number().int().optional().describe('Window id; default is the window you used last'),
      browser: z.string().optional().describe('Browser name or bundle id, from tabs list; default is the browser you used last'),
      background: z.boolean().optional().describe('Open it behind the tab you are on (a middle-click on a saved link in the sidebar)'),
    }),
    run: (c) => core('tabs.open', { url: c.args.url, window: c.options.window, browser: c.options.browser, background: c.options.background }),
  })
  .command('close', {
    description: 'Close tabs',
    args: z.object({ tabs: z.string().describe('Tab ids, comma separated') }),
    options: z.object({ browser: z.string().optional().describe('Only when two browsers have a tab with one of these ids') }),
    run: (c) => core('tabs.close', { tabs: tabList(c.args.tabs), browser: c.options.browser }),
  })
  .command('save', {
    description:
      "Save open tabs' pages in the sidebar: as Favorites, in a folder, or in a new folder (the sidebar's Add to Favorites, Save to Folder and New Folder with Selection). The tabs stay open",
    args: z.object({ tabs: z.string().describe('Tab ids, comma separated') }),
    options: z.object({
      ...whereOptions,
      folder: z.string().optional().describe('Name for a new folder to save them in (made at --to, which is then "top" or a folder id)'),
      ...sidebarProfileOption,
      browser: z.string().optional().describe('Only when two browsers have a tab with one of these ids'),
    }),
    run: (c) => core('tabs.save', { tabs: tabList(c.args.tabs), ...c.options }),
  })
  .command('find', {
    description: 'Find open tabs in every connected browser and profile by words from their title or address; then tabs activate (bar search also finds saved links and pages)',
    args: z.object({ query: z.string().describe('Words from the title or address, in any order') }),
    run: (c) => core('tabs.find', { query: c.args.query }),
  })
  .command('copy-link', {
    description:
      "Copy a tab's address without trackers such as utm_source, fbclid and a YouTube si (the tab menu's Copy Clean Link). With no --tab, the tab in front of the focused window",
    options: z.object({
      tab: z.number().int().optional().describe('Tab id from tabs list; default is the tab in front'),
      browser: z.string().optional().describe('Only when two browsers have a tab with this id'),
      print: z.boolean().optional().describe('Only return the clean address; leave the clipboard alone'),
    }),
    run: (c) => core('tabs.copy-link', c.options),
  })
  .command('activate', { description: 'Switch to a tab', options: tabId, run: (c) => core('tabs.activate', c.options) })
  .command('move', {
    description: 'Move a tab within its window, or into another window',
    options: tabId.extend({ position: z.number().int().positive().describe('1 is first'), window: z.number().int().optional() }),
    run: (c) => core('tabs.move', c.options),
  })
  .command('mute', { description: 'Mute a tab, or several with --tabs', options: tabIds, run: (c) => core('tabs.mute', { ...severalTabs(c.options), muted: true }) })
  .command('unmute', { description: 'Unmute a tab, or several with --tabs', options: tabIds, run: (c) => core('tabs.mute', { ...severalTabs(c.options), muted: false }) })
  .command('rename', {
    description:
      "Give a tab a name the sidebar shows in place of the page's title, until the tab closes (the tab menu's Rename Tab). The browser never hears of it; tabs list shows it as name",
    options: tabId.extend({ name: z.string().describe('The name; "" shows the page\'s title again') }),
    run: (c) => core('tabs.rename', c.options),
  })
  .command('duplicate', { description: 'Open the same page in a second tab', options: tabId, run: (c) => core('tabs.duplicate', c.options) })
  .command('reload', { description: 'Reload a tab, or several with --tabs', options: tabIds, run: (c) => core('tabs.reload', severalTabs(c.options)) })
  .command('navigate', {
    description: 'Send a tab to another page',
    options: tabId.extend({ url: z.string() }),
    run: (c) => core('tabs.navigate', c.options),
  })
  .command('new-window', { description: 'Move a tab to a new window', options: tabId, run: (c) => core('tabs.new-window', c.options) })
  .command('send', {
    description: 'Send a tab to another browser profile or browser: it opens there, then closes here (the sidebar\'s Send to Another Profile)',
    options: z.object({
      tab: z.number().int().describe('Tab id from tabs list'),
      browser: z.string().optional().describe('Only when two browsers have a tab with this id'),
      to: z.string().describe('The profile as tabs list names it ("Work (Google Chrome)"), or a profile or browser name'),
    }),
    run: (c) => core('tabs.send', c.options),
  })
  .command('group', {
    description: "Put tabs in a tab group: one that exists (--group), or a new one, named and colored when given (the tab menu's Add to Group)",
    options: tabIds.extend({
      group: z.number().int().optional().describe('Group id from tabs list; leave out for a new group'),
      title: z.string().optional().describe("A new group's name"),
      color: groupColor.optional().describe("A new group's color"),
    }),
    run: (c) => core('tabs.group', { ...severalTabs(c.options), group: c.options.group, title: c.options.title, color: c.options.color }),
  })
  .command('ungroup', {
    description: "Take tabs out of their tab groups (the tab menu's Remove from Group; a group's Ungroup with all its tabs)",
    options: tabIds,
    run: (c) => core('tabs.ungroup', severalTabs(c.options)),
  })
  .command('group-set', {
    description: "Rename, recolor, collapse or expand a tab group, in the browser too (the group's Rename Group, Color and Collapse Group)",
    options: groupId.extend({
      title: z.string().optional(),
      color: groupColor.optional(),
      collapsed: onOff('collapse the group, or expand it').optional(),
    }),
    run: (c) => core('tabs.group-set', {
      group: c.options.group,
      browser: c.options.browser,
      title: c.options.title,
      color: c.options.color,
      collapsed: c.options.collapsed === undefined ? undefined : isOn(c.options.collapsed),
    }),
  })
  .command('group-close', { description: "Close a tab group's tabs (the group's Close Group)", options: groupId, run: (c) => core('tabs.group-close', c.options) })
  .command('group-save', {
    description: "Save a tab group's pages in a new folder named after it (the group's Save Group as Folder). The tabs stay open, as the folder's links' tabs",
    options: groupId.extend({ ...whereOptions, ...sidebarProfileOption }),
    run: (c) => core('tabs.group-save', c.options),
  })
  .command('close-others', {
    description: "Close the window's other tabs (saved links' tabs stay open)",
    options: tabId,
    run: (c) => core('tabs.close-others', c.options),
  })
  .command('close-below', {
    description: 'Close the tabs below this one (saved links\' tabs stay open)',
    options: tabId,
    run: (c) => core('tabs.close-below', c.options),
  })
  .command('clear', {
    description:
      "Close the tab's window's tabs, as the sidebar's Clear does: the tab you are on, pinned tabs and saved links' tabs stay open",
    options: tabId,
    run: (c) => core('tabs.clear', c.options),
  })

const bar = Cli.create('bar', {
  description: 'The Command Bar: one place to find open tabs, saved links, browser pages and betterlink settings, or act on the tab in front',
})
  .command('search', {
    description: 'What the Command Bar finds for these words: open tabs, saved links, browser pages, betterlink pages and actions on the tab in front, each with the command that does the same and, where one is set, the sidebar shortcut that does it too',
    args: z.object({ query: z.string().describe('Words to look for, or an address') }),
    options: z.object({
      limit: z.number().int().min(1).max(100).optional().describe('Most results to list (20 when left out)'),
      browser: z.string().optional().describe('Whose actions to list when several browsers are open: a name or bundle id (tabs list)'),
    }),
    run: (c) => core('bar.search', { query: c.args.query, ...c.options }),
  })
  .command('run', {
    description:
      "Do a Command Bar action on the tab in front (or --tab), by the id bar search lists. One that opens a page of choices (Clear Browsing Data, Manage Extensions, Site Permissions) lists them with their ids; a choice that deletes or changes a setting needs --confirm",
    args: z.object({ id: z.string().describe('An action or choice id, such as tab.pin, tabs.closeDuplicates or data.clear') }),
    options: z.object({
      tab: z.number().int().optional().describe('Tab id (tabs list); the tab in front of the focused window when left out'),
      browser: z.string().optional().describe('Browser name or bundle id, when more than one is open'),
      confirm: z.boolean().optional().describe('Do a choice that deletes something or changes a setting'),
    }),
    run: (c) => core('bar.run', { id: c.args.id, ...c.options }),
  })
  .command('show', {
    description: 'Open the Command Bar over the browser window in front, as its shortcut does',
    run: () => core('bar.show', {}),
  })

const sync = Cli.create('sync', {
  description: 'Sync between Macs through a folder your cloud drive keeps in sync (this Mac only: each Mac picks its own folder)',
})
  .command('get', { description: 'Show the sync folder, what this Mac syncs, and the other Macs with when each last synced', run: () => core('sync.get') })
  .command('set', {
    description: 'Choose the sync folder, turn Sync off, or choose what syncs; a running betterlink starts at once',
    options: z.object({
      folder: z.string().optional().describe('A folder that exists, inside Dropbox, Google Drive or iCloud Drive'),
      off: onOff('turn Sync off on this Mac (its file stays in the folder)').optional(),
      global: onOff('sync Link Rules, modifier keys, the fallback, Show log and config.ts').optional(),
      profile: z.string().optional().describe('A Sidebar Profile, by name or id (sidebar list); give parts with it'),
      parts: z.string().optional().describe('What of that Sidebar Profile syncs, comma separated: favorites, folders, name (its name and theme). "none" keeps it on this Mac'),
    }),
    run: (c) => {
      const o = c.options
      const parts = o.parts === undefined ? undefined : o.parts === 'none' ? [] : o.parts.split(',').map((p) => p.trim()).filter(Boolean)
      if (parts !== undefined && o.parts !== 'none' && parts.length === 0) {
        throw new Errors.IncurError({ code: 'REFUSED', message: 'Give parts as favorites, folders, name (comma separated), or none.' })
      }
      return core('sync.set', {
        folder: o.folder,
        off: o.off && isOn(o.off),
        global: o.global && isOn(o.global),
        profile: o.profile,
        parts,
      })
    },
  })
  .command('add', {
    description: 'Add a Sidebar Profile another Mac shares (sync get lists them under offered); the next sync copies it in',
    options: z.object({ profile: z.string().describe('The shared Sidebar Profile, by name or id (sync get, offered)') }),
    run: (c) => core('sync.add', { profile: c.options.profile }),
  })
  .command('merge', {
    description: "Make a shared Sidebar Profile and this Mac's one with the same name one profile on every Mac, keeping everything in both",
    options: z.object({ profile: z.string().describe('The name both have, such as Primary, or the shared one\'s id (sync get, offered)') }),
    run: (c) => core('sync.merge', { profile: c.options.profile }),
  })
  .command('paused', {
    description: 'Show whether Sync is paused because this Mac would delete many synced items at once, and which',
    run: () => core('sync.paused'),
  })
  .command('resolve', {
    description: 'Answer a pause: delete those items on every Mac once, or keep them and take them back on this Mac',
    options: z.object({
      choice: z.enum(['delete', 'keep']).describe('delete: delete them everywhere; keep: bring the shared ones back here'),
    }),
    run: (c) => core('sync.resolve', { choice: c.options.choice }),
  })
  .command('history', {
    description: 'What sync deleted on this Mac or replaced with another Mac\'s edit, newest first (the last 50, up to 30 days)',
    run: () => core('sync.history'),
  })
  .command('restore', {
    description: 'Put back what a sync history entry deleted or replaced, as a new edit on this Mac, so it wins everywhere',
    args: z.object({ id: z.string().describe('An entry id from sync history, or its start') }),
    run: (c) => core('sync.restore', { id: c.args.id }),
  })

// The tour: the first-run flow and What's New (docs/tour.md). Step and topic
// ids come from `tour status`.
const tourTarget = {
  step: z.string().optional().describe('One step, by id (tour status)'),
  topic: z.string().optional().describe("One topic's steps, by id (tour status)"),
}
// A bare word after the command would be dropped and the command would act on
// the whole tour (`tour reset link-rules` forgetting everything), so it is
// refused.
const tour = Cli.create('tour', {
  description: "betterlink's tour: the first-run flow and What's New. See what has been seen, show it, or put it back (this Mac only)",
})
  .command('status', {
    description: 'Every topic and step, which were seen, what is new, and the command that does what each step does',
    run: () => core('tour.status'),
  })
  .command('show', {
    description: "Open betterlink's window on the whole tour, or on one topic",
    options: z.object({ topic: z.string().optional().describe('Only this topic, by id (tour status)') }),
    run: (c) => core('tour.show', { topic: c.options.topic }),
  })
  .command('new', {
    description: "Open betterlink's window on What's New: only the steps added or changed since the tour was last seen",
    run: () => core('tour.show', { only: 'new' }),
  })
  .command('done', {
    description: 'Mark the tour seen without showing it: all of it, one topic or one step',
    options: z.object(tourTarget),
    run: (c) => core('tour.done', c.options),
  })
  .command('reset', {
    description: 'Forget what was seen, so it shows again: all of it (the first run comes back), one topic or one step',
    options: z.object(tourTarget),
    run: (c) => core('tour.reset', c.options),
  })

// The betterlink skill (skills/betterlink/SKILL.md, bundled in the app) in
// the folders coding agents read skills from, as Agents › Install Skill does.
// Only files in your home folder; nothing is downloaded.
const agentIds = z.string().describe('Agents, comma-separated: claude-code, codex, cursor, gemini-cli, github-copilot, opencode, windsurf, amp, goose, cline')
const agentSkill = Cli.create('agent-skill', {
  description: 'The betterlink skill for your coding agents (Claude Code, Codex, Cursor and others): see where it is, install it, remove it',
})
  .command('status', {
    description: 'The coding agents found in your home folder (and any other that has the skill), where each reads skills, and whether the skill is installed, outdated, missing or another skill. known lists every agent id betterlink can install for',
    run: () => core('agent-skill.status'),
  })
  .command('install', {
    description: "Install this copy's skill for the coding agents found in your home folder, or the ones named. Replaces an older betterlink skill, never another skill",
    options: z.object({ agents: agentIds.optional() }),
    run: (c) => core('agent-skill.install', { agents: c.options.agents }),
  })
  .command('remove', {
    description: 'Remove the betterlink skill from every agent that has it, or from the ones named',
    options: z.object({ agents: agentIds.optional() }),
    run: (c) => core('agent-skill.remove', { agents: c.options.agents }),
  })

// The changelog this copy of betterlink was built with (the Changelog page
// shows the same). Read-only: it comes from git history at build time.
const changelog = Cli.create('changelog', {
  description: 'What changed in each release of betterlink, newest first, as built into this copy',
})
  .command('list', {
    description: 'Releases with their date and changes, newest first',
    options: z.object({
      since: z.string().optional().describe('Only releases newer than this version, e.g. 0.3.20'),
      limit: z.number().int().positive().optional().describe('At most this many releases'),
    }),
    run: (c) => core('changelog.list', c.options),
  })

// betterlink Pro on this Mac. Only activate and deactivate talk to Polar
// (which sells Pro), and the app does: this file still makes no request.
const license = Cli.create('license', {
  description: 'betterlink Pro on this Mac: included (Homebrew, GitHub or built from source), or the trial and license key of the betterlink.dev download (this Mac only)',
})
  .command('status', {
    description: 'Whether this Mac has Pro and why (included, built from source, trial and days left, license, founding user), and what Pro adds',
    run: () => core('license.status'),
  })
  .command('activate', {
    description: 'Activate a license key on this Mac (only the download from betterlink.dev needs one). Sends the key and the kind of Mac (such as Mac15,3) to Polar, nothing else',
    args: z.object({ key: z.string().describe('The license key from the purchase email') }),
    run: (c) => core('license.activate', { key: c.args.key }),
  })
  .command('deactivate', {
    description: "Remove the license from this Mac and free its slot, so the key can be used on another Mac",
    run: () => core('license.deactivate'),
  })

export const cli = Cli.create('betterlink', {
  description:
    'Route every link to the right browser and profile. Change everything the betterlink window can: ' +
    'Link Rules, modifier keys, the fallback, profiles, config.ts and settings, the text size among them; the app each file type or link scheme opens in; the sidebar\'s Sidebar Profiles, Favorites, folders and their icons, saved links, imports and settings; ' +
    "and open tabs in browsers with the Tabs extension; Sync between Macs; the tour (the first-run flow and What's New); the betterlink skill for coding agents; and read the changelog. " +
    '(The app keeps its log in memory only, so it is not here.)',
  // Set at build time from Info.plist (the Makefile's cli target).
  version: process.env.BETTERLINK_VERSION ?? 'dev',
  update: false,
})
  .command('status', { description: 'Settings folder, rule and profile counts, fallback, installed browsers', run: () => core('status') })
  .command('test', {
    description: 'Show where a link would open, and why, without opening it (asks: true when the held keys would show Ask Where instead)',
    args: z.object({ link: z.string().describe('The link to test') }),
    options: z.object({ keys: keyNames.optional().describe('Pretend these modifier keys are held, e.g. option,command') }),
    run: (c) => core('test', { link: c.args.link, keys: c.options.keys }),
  })
  .command(rules)
  .command(keys)
  .command(fallback)
  .command(profiles)
  .command(browsers)
  .command(settings)
  .command(config)
  .command(defaultBrowser)
  .command(defaultApps)
  .command(login)
  .command(menuBar)
  .command(toast)
  .command(ask)
  .command(textSize)
  .command(updates)
  .command(analytics)
  .command(sidebar)
  .command(tabs)
  .command(bar)
  .command(sync)
  .command(tour)
  .command(changelog)
  .command(license)
  .command(agentSkill)

type Issue = { code?: string; path?: PropertyKey[]; expected?: string; values?: unknown[]; message?: string }

/** What is wrong with one value, in words. */
function inWords(issue: Issue, data: Record<string, unknown>, label: (key: string) => string): string {
  const key = String(issue.path?.[0] ?? '')
  const name = label(key)
  if (!(key in data)) return `${name} is missing`
  if (issue.values) return `${name} must be ${issue.values.join(', ').replace(/, (?=[^,]*$)/, ' or ')}, not "${String(data[key])}"`
  if (issue.code === 'invalid_type' && issue.expected === 'int') return `${name} must be a whole number`
  if (issue.code === 'invalid_type') return `${name} must be ${issue.expected === 'number' ? 'a number' : issue.expected}`
  return `${name}: ${issue.message}`
}

/** Has every command say what is wrong with its words and options
 *  (`inWords`). Incur puts the checker's message, a JSON list of its issues,
 *  into its own. */
function sayProblemsInWords(commands: Map<string, Leaf>) {
  for (const at of commands.values()) {
    if (at.commands) sayProblemsInWords(at.commands)
    for (const [schema, label] of [[at.args, (k: string) => `<${k}>`], [at.options, (k: string) => `--${k}`]] as const) {
      if (!schema) continue
      const parse = schema.parse.bind(schema)
      schema.parse = (data: unknown) => {
        try {
          return parse(data)
        } catch (e) {
          const issues = (e as { issues?: Issue[] }).issues
          if (!issues) throw e
          const given = (data ?? {}) as Record<string, unknown>
          throw Object.assign(new Error(''), { issues: issues.map((i) => ({ ...i, message: inWords(i, given, label) })) })
        }
      }
    }
  }
}
sayProblemsInWords(Cli.toCommands.get(cli) as unknown as Map<string, Leaf>)

type Leaf = { args?: z.ZodObject<any>; options?: z.ZodObject<any>; commands?: Map<string, Leaf> }

const typeOf = (field: unknown): string => {
  let f = field as { def?: { innerType?: unknown }; constructor: { name: string } }
  while (f.def?.innerType) f = f.def.innerType as typeof f
  return f.constructor.name
}

/** Incur's own options that take a value. Every other one of its options stands alone. */
const valued = new Set(['format', 'filter-output', 'token-limit', 'token-offset'])

/** The command line as incur should read it, and what is wrong with it.
 *  Incur's parser takes a boolean option as true whatever follows, so
 *  `--confirm false` confirmed, and drops words a command has no place for,
 *  so `agent-skill remove claude-code` removed the skill from every agent.
 *  Here `--confirm false` becomes `--confirm=false`, and any other word left
 *  over is refused. */
export function readWords(argv: string[], commands = Cli.toCommands.get(cli) as unknown as Map<string, Leaf>): { argv: string[]; problem?: string } {
  const out: string[] = []
  const path: string[] = []
  let at: Leaf = { commands }
  let words = 0
  let problem: string | undefined
  for (let i = 0; i < argv.length; i++) {
    const token = argv[i]!
    if (!token.startsWith('-')) {
      out.push(token)
      if (at.commands) {
        const next = at.commands.get(token)
        if (!next) return { argv } // incur's own commands, or none: it says so
        at = next
        path.push(token)
        continue
      }
      words += 1
      const places = Object.values(at.args?.shape ?? {})
      if (words > places.length && (places.length === 0 || typeOf(places.at(-1)) !== 'ZodArray')) problem ??= leftOver(token, path, at)
      continue
    }
    const [flag, given] = token.split(/=(.*)/s) as [string, string | undefined]
    const name = flag.replace(/^--/, '')
    const key = Object.keys(at.options?.shape ?? {}).find((k) => k === name || kebab(k) === name)
    if (key && typeOf(at.options!.shape[key]) === 'ZodBoolean') {
      const value = given ?? (['true', 'false'].includes(argv[i + 1] ?? '') ? argv[++i] : undefined)
      if (value !== undefined && value !== 'true' && value !== 'false') problem ??= `${flag} takes true or false, not "${value}".`
      out.push(value === undefined ? flag : `${flag}=${value}`)
      continue
    }
    out.push(token)
    if (given === undefined && (key || valued.has(name)) && i + 1 < argv.length) out.push(argv[++i]!)
  }
  return problem ? { argv: out, problem } : { argv: out }
}

const kebab = (s: string) => s.replace(/[A-Z]/g, (c) => `-${c.toLowerCase()}`)

function leftOver(word: string, path: string[], at: Leaf): string {
  const options = Object.keys(at.options?.shape ?? {}).map((k) => `--${k}`)
  const args = Object.keys(at.args?.shape ?? {}).map((k) => `<${k}>`)
  const commas = Object.values(at.args?.shape ?? {}).some((f) => /\bcomma/.test((f as z.ZodType).description ?? ''))
  const takes = args.length === 0 ? 'no words of its own'
    : `only ${args.join(' ')}; ${commas ? 'separate several with commas' : 'put quotes around one with spaces'}`
  return `betterlink ${path.join(' ')} has no place for "${word}", so nothing was done. It takes ${takes}` +
    (options.length > 0 ? `. Its options: ${options.join(', ')}.` : '.')
}

if (import.meta.main) {
  const read = readWords(process.argv.slice(2))
  misread = read.problem
  cli.serve(read.argv)
}
