---
# Generated from Design/tokens.json by scripts/gen-tokens.py. Do not edit
# this block: change the tokens there and run `make tokens`.
version: alpha
name: "betterlink"
colors:
  # The format's name for the accent. In code it is always `accent`.
  primary: "{colors.light.accent}"
  light:
    canvas: "#f5f7fb" # The window background. Everything else sits on it.
    sidebar: "#eceff6" # The sidebar column: one step darker than canvas, so content sits forward.
    panel: "#ffffff" # Section cards and sheets: the surface content lives on.
    raised: "#ffffff" # Menus, popovers and anything that floats; always with border-subtle and shadow-raised.
    hover: "#eef3fb" # Fill of a row, menu item or plain button under the pointer.
    selected: "#e4edfd" # Fill of the chosen row or option. Pair with text for its label.
    border-subtle: "#e4e9f2" # Hairlines between rows and around cards. Divides; never the only sign of a control.
    border: "#cfd8e6" # Text field and control outlines, where a visible edge is needed.
    text: "#141c33" # Titles, rule patterns, profile names: what the eye lands on.
    text-secondary: "#434e68" # Body copy, the words around a value ("Open", "in"), menu text.
    text-tertiary: "#5c6781" # Meta: folder names, timestamps, file paths, captions.
    text-placeholder: "#8b95ab" # Placeholders and disabled labels only. Below 4.5:1; never for content.
    accent: "#2563eb" # The one primary action in a view (Done, Make Default Browser) and the switch tint.
    accent-hover: "#1d4fcb" # Primary button under the pointer or pressed.
    on-accent: "#ffffff" # Text and glyphs on accent and accent-hover.
    accent-text: "#1f55d0" # Links and text buttons.
    accent-tint: "#e6eefd" # Quiet wash behind a selected chip or an info banner, with accent-text on it.
    coral: "#f0735a" # Second brand hue, from the icon's second path. Illustration and profile colour only; never a state.
    coral-text: "#b5432b" # Coral as text, for example a highlighted word in docs.
    coral-tint: "#fdece7" # Coral wash for illustration backgrounds.
    success: "#16754a" # Granted, loaded, routed: text and glyphs, always beside a word.
    success-tint: "#e4f5ec" # Background of a success badge, with success on it.
    warning: "#8f5b00" # Needs attention but still works: text and glyphs, always beside a word.
    warning-tint: "#fbf1dc" # Background of a warning banner, with warning or text on it.
    danger: "#be3128" # Failed or refused: text and glyphs, always beside a word.
    danger-tint: "#fce8e6" # Background of an error banner, with danger or text on it.
    focus-ring: "#2563eb" # Keyboard focus outline, 2px, on every focusable control.
    tile-blue: "#2563eb" # Page and tour tile behind a white symbol, for Link Rules, Sync and About. The same in both themes.
    tile-coral: "#c4482f" # Page and tour tile behind a white symbol, for Profiles: coral, deep enough for white. The same in both themes.
    tile-green: "#16754a" # Page and tour tile behind a white symbol, for Permissions. The same in both themes.
    tile-ink: "#2c3650" # Sidebar icon tile behind a white symbol, for code and advanced pages. The same in both themes, like System Settings' tiles.
    tile-neutral: "#64708a" # Sidebar icon tile behind a white symbol, for general settings. The same in both themes.
    tile-violet: "#6f4fd8" # Sidebar icon tile behind a white symbol, for the Agents page. The same in both themes.
    tile-teal: "#0f7c8a" # Sidebar icon tile behind a white symbol, for the Sidebar page. The same in both themes.
  dark:
    canvas: "#0e1320"
    sidebar: "#0a0e18"
    panel: "#151b2a"
    raised: "#1b2233"
    hover: "#212a3d"
    selected: "#1e2c4a"
    border-subtle: "#242e43"
    border: "#323e57"
    text: "#eef2fa"
    text-secondary: "#bac3d6"
    text-tertiary: "#959fb6"
    text-placeholder: "#6c7790"
    accent: "#5b8def"
    accent-hover: "#7aa3f3"
    on-accent: "#0b1222"
    accent-text: "#8cb0f6"
    accent-tint: "#1a2848"
    coral: "#f2846d"
    coral-text: "#f6a592"
    coral-tint: "#3a2420"
    success: "#4dc28a"
    success-tint: "#15302a"
    warning: "#e5b14c"
    warning-tint: "#33291a"
    danger: "#f38176"
    danger-tint: "#3a1f21"
    focus-ring: "#7aa3f3"
    tile-blue: "#2563eb"
    tile-coral: "#c4482f"
    tile-green: "#16754a"
    tile-ink: "#2c3650"
    tile-neutral: "#64708a"
    tile-violet: "#6f4fd8"
    tile-teal: "#0f7c8a"
typography:
  title-1: # The window title. Once per window.
    fontFamily: "-apple-system, BlinkMacSystemFont, \"SF Pro Text\", Inter, system-ui, sans-serif"
    fontSize: "28px"
    fontWeight: 600
    lineHeight: "34px"
    letterSpacing: "-0.4px"
  title-2: # Sheet titles.
    fontFamily: "-apple-system, BlinkMacSystemFont, \"SF Pro Text\", Inter, system-ui, sans-serif"
    fontSize: "20px"
    fontWeight: 600
    lineHeight: "26px"
    letterSpacing: "-0.2px"
  headline: # Section titles above cards.
    fontFamily: "-apple-system, BlinkMacSystemFont, \"SF Pro Text\", Inter, system-ui, sans-serif"
    fontSize: "13px"
    fontWeight: 600
    lineHeight: "18px"
  body: # Everything you read: rows, descriptions, menus. The macOS standard size.
    fontFamily: "-apple-system, BlinkMacSystemFont, \"SF Pro Text\", Inter, system-ui, sans-serif"
    fontSize: "13px"
    fontWeight: 400
    lineHeight: "19px"
  body-strong: # The value in a sentence: a rule's pattern, a profile name.
    fontFamily: "-apple-system, BlinkMacSystemFont, \"SF Pro Text\", Inter, system-ui, sans-serif"
    fontSize: "13px"
    fontWeight: 500
    lineHeight: "19px"
  caption: # Meta under or beside a value. The smallest readable size.
    fontFamily: "-apple-system, BlinkMacSystemFont, \"SF Pro Text\", Inter, system-ui, sans-serif"
    fontSize: "11px"
    fontWeight: 500
    lineHeight: "14px"
    letterSpacing: "0.1px"
  code: # Links, paths, config.ts errors.
    fontFamily: "\"SF Mono\", ui-monospace, Menlo, monospace"
    fontSize: "12px"
    fontWeight: 400
    lineHeight: "17px"
  web-display: # betterlink.dev only: the one page title.
    fontFamily: "-apple-system, BlinkMacSystemFont, \"SF Pro Text\", Inter, system-ui, sans-serif"
    fontSize: "clamp(42px, 1.9rem + 4.6vw, 88px)"
    fontWeight: 650
    lineHeight: "1.02"
    letterSpacing: "-0.042em"
  web-title: # betterlink.dev only: section and chapter titles.
    fontFamily: "-apple-system, BlinkMacSystemFont, \"SF Pro Text\", Inter, system-ui, sans-serif"
    fontSize: "clamp(32px, 1.6rem + 2.2vw, 52px)"
    fontWeight: 650
    lineHeight: "1.06"
    letterSpacing: "-0.034em"
  web-h3: # betterlink.dev only: titles inside a section, such as a plan's name.
    fontFamily: "-apple-system, BlinkMacSystemFont, \"SF Pro Text\", Inter, system-ui, sans-serif"
    fontSize: "20px"
    fontWeight: 600
    lineHeight: "1.3"
    letterSpacing: "-0.012em"
  web-lead: # betterlink.dev only: the line under a title, in text-secondary.
    fontFamily: "-apple-system, BlinkMacSystemFont, \"SF Pro Text\", Inter, system-ui, sans-serif"
    fontSize: "clamp(18px, 1rem + 0.5vw, 21px)"
    fontWeight: 400
    lineHeight: "1.5"
    letterSpacing: "-0.006em"
  web-body: # betterlink.dev only: running text.
    fontFamily: "-apple-system, BlinkMacSystemFont, \"SF Pro Text\", Inter, system-ui, sans-serif"
    fontSize: "17px"
    fontWeight: 400
    lineHeight: "1.6"
  web-small: # betterlink.dev only: captions, footer and fine print, in text-tertiary.
    fontFamily: "-apple-system, BlinkMacSystemFont, \"SF Pro Text\", Inter, system-ui, sans-serif"
    fontSize: "14px"
    fontWeight: 400
    lineHeight: "1.5"
  web-micro: # betterlink.dev only: the tag inside a pill.
    fontFamily: "-apple-system, BlinkMacSystemFont, \"SF Pro Text\", Inter, system-ui, sans-serif"
    fontSize: "13px"
    fontWeight: 600
    lineHeight: "1.2"
rounded:
  radius-sm: "6px" # Text fields, small buttons, key hints.
  radius-md: "10px" # Rows, banners, menu items.
  radius-lg: "14px" # Section cards and sheets.
  radius-pill: "999px" # Profile chips and status badges.
spacing:
  space-1: "4px" # Between a dot and its label; icon to text.
  space-2: "8px" # Between words and controls in a rule row; list item gaps.
  space-3: "12px" # Between rows in a card; banner padding.
  space-4: "16px" # Card padding and the gap between a section title and its card.
  space-6: "24px" # Window padding and the gap between sections.
  space-8: "32px" # Sheet padding.
  size-button: "26px" # Height of a button.
  size-button-lg: "30px" # Height of the buttons that finish a sheet (Cancel, Done, Add).
  size-control: "28px" # Height of every field and select.
  size-control-lg: "32px" # Height of a search field.
  size-row: "30px" # Height of a sidebar row.
  size-tile: "20px" # Sidebar icon tile: a white symbol on a coloured rounded square.
  size-sidebar: "224px" # Width of the sidebar column.
shadow:
  light:
    shadow-card: "0 1px 2px rgba(20,28,51,0.05), 0 6px 20px rgba(20,28,51,0.05)" # Section cards: barely there, so the page stays airy.
    shadow-raised: "0 8px 28px rgba(20,28,51,0.14)" # Menus, popovers and sheets.
  dark:
    shadow-card: "0 1px 2px rgba(0,0,0,0.35)"
    shadow-raised: "0 8px 28px rgba(0,0,0,0.5)"
---

# betterlink design

How betterlink looks, sounds and moves, and why. Read this before you add or change anything a person sees. The block above holds the exact values and is generated; everything below is written by hand.

Where things live:

- `@Design/tokens.json` is the source of every color, size, radius, shadow and text style. `make tokens` writes them to `Sources/Betterlink/DesignTokens.swift` and to the block above, and `make test` fails when either is out of date.
- `@Sources/Betterlink/Controls.swift` and `@Sources/Betterlink/Components.swift` draw the controls. Use those before you make a new one.
- In Swift a token's name loses its dashes: `text-secondary` is `DS.Palette.textSecondary`, `space-4` is `DS.Space.space4`, `title-2` is `DS.TextStyle.title2`.

## Overview

betterlink opens every link in the right browser and profile, and puts a sidebar beside the browser. People set it up once and then live next to it all day, so it should feel like a part of the Mac they already know. The reference is **System Settings**: a column of pages, a title with one line under it, and rows on quiet cards.

The surfaces are cool and airy, one clear blue marks the main action, and nothing competes with the web page beside it. The one memorable thing is the icon: one link splitting into two paths, blue and coral. Everything else stays quiet so that mark keeps its meaning.

It should not feel like a web dashboard, a marketing page or a browser theme.

## Colors

Light is the first theme and dark follows the system. Every color token has both values.

- **Surfaces** step forward from `sidebar` (the page list) to `canvas` (the page) to `panel` (cards) to `raised` (what floats). The steps are small on purpose: the order tells you what is on top, not the contrast.
- **Text** has three reading levels: `text` for what the eye should land on, `text-secondary` for the words around it, `text-tertiary` for meta such as paths and times. All three pass 4.5:1 on every surface. `text-placeholder` does not, so it is only for placeholders and disabled labels.
- **Accent** is the one primary action in a view and a switch that is on. `accent-text` is for links and text buttons, and `accent-tint` is a wash behind an info banner or a ghost button under the pointer.
- **Coral** is the second path in the icon. It is for illustration and a profile's own color.
- **Tiles** (`tile-*`) sit behind the white symbol of a page or a tour topic. They are the same in light and dark, and deep enough that white keeps 3:1 on them with their gradient drawn. No other color goes behind a white symbol: most get lighter in dark mode.
- **States** are `success`, `warning` and `danger`, each on its own tint and always beside a word.
- **Edges**: `border-subtle` divides rows and frames cards. `border` outlines fields and secondary buttons. Both are under 2:1, so they support a fill or a label and never carry meaning alone.

**The sidebar beside the browser is different.** It can be painted in the browser profile's color or a theme the person picked. There, read colors from `sidebarColors` in the environment, not from `DS.Palette`. `SidebarPalette` works out text and row fills that keep 4.5:1 on that color, and falls back to the standard tokens when there is no color.

Profile colors come from the browser. When a person picks one by hand, the choices are `profileSwatches` in `Controls.swift`.

## Typography

The app uses the system face, SF Pro, with SF Mono for rule patterns, links, paths and commands. The sizes are the Mac's own, so betterlink sits beside other apps without looking larger or smaller than them.

- `title-2` is a page's title, `headline` a section's title above its card, `body` everything you read, `body-strong` the value in a sentence and a button's label, `caption` the meta under or beside a value.
- `title-1` appears once per window at most.
- Weights are 400, 500 and 600. At 13 pt, weight and color carry the hierarchy, not size.
- The `web-*` styles are for betterlink.dev and never for the app: a page read in a browser needs larger text than a Mac window. `web-display` and `web-title` grow with the window and are 650, because a large title at 600 looks thin.

People choose a text size in General, from 12 to 18 pt. Text styles and `size-*` tokens follow it by themselves. Any other length that holds text goes through `DS.scaled`, and any other font size through `DS.text`. Spacing, radii and hairlines stay fixed.

## Layout

- The window opens at 880 × 640 pt and goes down to 780 × 540. The page column is `size-sidebar` wide, and a page's content is at most 760 pt.
- A page is a `PageHeader` (title and one line saying what the page is for), then `DSSection` cards `space-6` apart.
- A section's title sits above its card, `space-2` away. Rows have `space-4` at the sides and `space-3` above and below, with a hairline between them. The label is on the left and the control on the right.
- Spacing is a 4 pt grid: `space-1` inside a label, `space-2` between controls in a row, `space-3` inside a card, `space-6` between sections.

## Elevation & Depth

Flat first. A card gets `border-subtle` and `shadow-card`, which is barely visible in light and almost nothing in dark. Only what floats over the page gets `raised` with `shadow-raised`. The primary button has a small accent shadow, and it is the only thing that glows.

## Shapes

Corners are continuous, never circular arcs. `radius-sm` is for fields and rows inside a list, `radius-md` for banners and tiles of content, `radius-lg` for cards and sheets, `radius-pill` for badges and switches. Buttons and page rows use `radius-sm` plus 1. An inner corner is never rounder than the one around it.

Icons are SF Symbols at text size, in the color of the words beside them. In the page list each sits white on a `size-tile` square. The app icon is drawn by `@scripts/make-icon.swift`.

## Motion

Motion confirms what the person did. It is short, eases out, and stops.

```yaml
motion:
  state-change: # hover and focus fills
    duration: 120ms
    delay: 0ms
    timingFunction: ease-out
  press: # buttons, with a scale of 0.98
    duration: 80ms
    delay: 0ms
    timingFunction: ease-out
  surface-enter: # sidebar rows and notes: fade, 4 pt slide
    duration: 180ms
    delay: 0ms
    timingFunction: ease-out
```

Switches spring (response 0.25 s, damping 0.85). The sidebar slides in 132 ms.

Take every animation from `Motion` (`@Sources/Betterlink/Motion.swift`): `quick`, `hover`, `press`, `toggle`, `reveal` and `pop`. Each is given the view's `accessibilityReduceMotion` and does nothing when it is on. A test fails when a view writes its own. The notes that float over other windows still fade under Reduce Motion, but don't slide.

## Voice & Content Strategy

- **Tone:** plain and brief. Say what a thing is for, then what happens when it is used. Two or three sentences at most.
- **Capitalization:** page titles, buttons and menu items use macOS title case ("Set Up Tabs…"). Descriptions are sentences.
- **Actions** name what happens ("Make Default Browser"), and end in … when they ask for more first.
- **Permissions:** say what macOS will show before the button that makes it show. Call one required only if betterlink can't route a link without it.
- **Errors** say what went wrong and what to do about it, in the same place.
- **The name** is always lowercase: betterlink.
- Leave out exclamation marks, "simply", "just", emoji and dashes used as punctuation.
- Every control has a `betterlink` command that does the same thing. `@AGENTS.md` has the tour's writing rules.

## Components

```yaml
components:
  button-primary: { backgroundColor: "{colors.light.accent}", textColor: "{colors.light.on-accent}", typography: "{typography.body-strong}", rounded: 7px, height: "{spacing.size-button}", padding: 0 10px }
  button-primary-hover: { backgroundColor: "{colors.light.accent-hover}", textColor: "{colors.light.on-accent}" }
  button-primary-dark: { backgroundColor: "{colors.dark.accent}", textColor: "{colors.dark.on-accent}" }
  button-primary-dark-hover: { backgroundColor: "{colors.dark.accent-hover}", textColor: "{colors.dark.on-accent}" }
  button-large: { height: "{spacing.size-button-lg}", padding: 0 14px }
  button-secondary: { backgroundColor: "{colors.light.panel}", textColor: "{colors.light.text}" }
  button-secondary-hover: { backgroundColor: "{colors.light.hover}", textColor: "{colors.light.text}" }
  button-ghost-hover: { backgroundColor: "{colors.light.accent-tint}", textColor: "{colors.light.accent-text}" }
  button-destructive-hover: { backgroundColor: "{colors.light.danger-tint}", textColor: "{colors.light.danger}" }
  field: { backgroundColor: "{colors.light.canvas}", textColor: "{colors.light.text}", typography: "{typography.body}", rounded: "{rounded.radius-sm}", height: "{spacing.size-control}" }
  nav-row-selected: { backgroundColor: "{colors.light.selected}", textColor: "{colors.light.text}", height: "{spacing.size-row}" }
  badge-success: { backgroundColor: "{colors.light.success-tint}", textColor: "{colors.light.success}", typography: "{typography.caption}", rounded: "{rounded.radius-pill}" }
  badge-warning: { backgroundColor: "{colors.light.warning-tint}", textColor: "{colors.light.warning}" }
  badge-danger: { backgroundColor: "{colors.light.danger-tint}", textColor: "{colors.light.danger}" }
  command-bar: { backgroundColor: "{colors.light.panel}", rounded: "{rounded.radius-lg}", width: 600px }
  command-bar-row: { textColor: "{colors.light.text}", typography: "{typography.body}", rounded: "{rounded.radius-sm}", height: 44px, padding: "0 {spacing.space-3}" }
  command-bar-row-chosen: { backgroundColor: "{colors.light.selected}" }
  tab-switcher-card: { textColor: "{colors.light.text}", typography: "{typography.body}", rounded: "{rounded.radius-lg}", width: 220px, padding: 6px }
  tab-switcher-card-chosen: { backgroundColor: "{colors.light.selected}", typography: "{typography.body-strong}" }
  link-toast: { backgroundColor: "{colors.light.raised}", textColor: "{colors.light.text}", typography: "{typography.body-strong}", rounded: "{rounded.radius-pill}", padding: "6px {spacing.space-3}" }
```

- **Buttons** (`.dsPrimary`, `.dsSecondary`, `.dsGhost`, `.dsDestructive`): `size-button` tall, or `size-button-lg` for the large size that finishes a sheet. A button in a row with a field is 2 pt shorter than it, centered on the same line. Secondary is the default. Pressed scales to 0.98, disabled is 45% opacity.
- **Icon button** (`DSIconButton`): a 22 pt circle, always with a label for VoiceOver and the tooltip. Red on hover when it removes something.
- **Fields and selects** (`DSTextField`, `DSSelect`, `DSPicker`): `size-control` tall, a `canvas` fill with a `border` outline. The outline darkens on hover, turns `focus-ring` at 1.5 pt with a soft halo on focus, and `danger` when the value is wrong. The menu a select opens is the system's.
- **Search** (`DSSearchField`): `size-control-lg`, takes the keyboard when it appears, with a clear button once there is text.
- **Switch** (`.toggleStyle(.ds)`): 34 × 20, `accent` when on.
- **Status badge** (`StatusBadge`): a word and a color in a pill.
- **Banner** (`Banner`): an icon, the message and an optional close button on a state's tint. For something to read before anything else on the page.
- **Profile label** (`ProfileLabel`): a 9 pt dot in the profile's color, then the browser and the profile's name.
- **Key hint** (`KeyHint`): one shortcut in a small outline.
- **Page tile** (`NavTile`, `TourTileView`): a white symbol on a `tile-*` color, `size-tile` in the page list and larger in the tour. The page's name is always beside or under it.

### Command Bar

`CommandBarPanel`: one panel to find a tab, a page or an action by typing. It opens centered over the browser window, its top about a fifth of the way down, and that top edge never moves. Only the bottom grows and shrinks with the results.

- **Parts,** top to bottom, with a `border-subtle` hairline above and below the results: a search field, the scopes (or, on a page of choices, the way back and the page's name), the results, and a `canvas` footer with the keys that work now and a word on what just happened.
- **Surface:** `panel` with a `border-subtle` outline and `radius-lg`. The shadow is the system's window shadow.
- **Rows** are 44 pt: an icon, the title over its detail in `caption`, then on the right the shortcut that does the same, and a pill with the browser profile or the kind. Eight rows show before the list scrolls.
- **States:** the row the keys are on has `selected` and a Return mark, and the row under the pointer has `hover`. Letters that match what was typed are stronger. With no results, two short lines say what to try, in the height of one row.
- **Keyboard first:** everything works with arrows, Return, Tab and Escape. A row never shows a shortcut that doesn't work now.
- All its sizes are in `CommandBarPanel.Metrics` and follow the text size.

### Tab switcher

`TabSwitcherPanel`: a row of cards while the Previous Tab or Next Tab keys are held, like the Mac's own ⌘⇥. It is centered over the browser and its sidebar, at most 90% of the screen wide.

- **Surface:** the system's HUD material with an 18 pt corner, not a token fill, because it floats over any web page for a moment and should feel like part of macOS.
- **Card:** a 220 × 138 picture of the page with `radius-md` corners and a `border-subtle` outline, then the site's icon and the tab's title on one line. With no picture yet, `raised` with the site's icon and address.
- **Chosen card:** a `selected` fill, a 2.5 pt `accent` ring and a `body-strong` title. The ring is what people follow, so nothing else in the row uses the accent.
- **Timing:** nothing shows for the first 150 ms, so a quick press switches with no flash. It appears and goes without a fade.
- The pictures keep their size at every text size. The titles grow.

### Toasts

Three small notes say what happened when it isn't on screen already. They never take a click or the keyboard, and never hold the only way to do something.

- **Link toast** (`LinkToastWindow`): which profile a link opened in and why, at the top or bottom middle of the screen. A `raised` capsule with a `border-subtle` outline and a small shadow: the profile's dot, its name in `body-strong`, the reason in `caption`. It stays 1.6 s.
- **Shortcut toast** (`ShortcutToastOverlay`): what a sidebar shortcut did, inside the sidebar at its top or bottom. A capsule on the system's regular material, with words from `sidebarColors`, never `DS.Palette`, because it sits on the profile's color. The keys are on the right. In the icons-only sidebar only the keys show. It stays 1.6 s.
- **Sidebar notice** (`SidebarNoticeWindow`): why the sidebar can't open here, over the browser window near its top. It is a sentence, so it is a `radius-lg` box that wraps at 320 pt, not a capsule. It stays 3 s and is read out by VoiceOver, because nothing else says why nothing happened.

They fade in with a slide of 6 to 8 pt from their edge, and only fade under Reduce Motion. A new one replaces the one showing: they never stack. Use a banner instead for anything the person has to act on.

## Do's and Don'ts

Do:

- Do keep one primary button in a view. The blue is how people find the next step, and two of them make them choose.
- Do say every state in a word beside its color. Some people can't tell the green from the red, and VoiceOver doesn't read color.
- Do build from the shared controls. They carry hover, focus, disabled, dark mode and text size, which a new one has to earn again.
- Do check a change in light and dark, and at the smallest and largest text size. Most layout bugs here only show at 18 pt.

Don't:

- Don't write a raw hex color, font size or radius in a view. A raw value has no dark version and doesn't follow the text size setting.
- Don't use `DS.Palette` for text or fills in the sidebar beside the browser. It is checked on betterlink's own surfaces, and can disappear on a profile's color. Use `sidebarColors`.
- Don't use coral for a button, a link or a state. Next to `danger` it reads as an error, and it is the brand's second path, not an action.
- Don't put words people need in `text-placeholder`. It is between 2.6:1 and 4.3:1.
- Don't let `border` or `border-subtle` be the only sign that something is a control. They are under 2:1, so some people won't see them.
- Don't set text heavier than 600 in the app. At 13 pt a bold line shouts over the title above it. Tiny glyphs, such as a select's chevron, are the exception.
- Don't add gradients or glows. The icon, the page tiles and the primary button's shadow are the only ones, which keeps the mark the brightest thing in the app.
- Don't put a fixed height or width around text. It clips when someone picks a larger size. Use a `size-*` token or `DS.scaled`.
- Don't use a plain `TextField`. In a list row its text runs past the edge and the caret is lost. `DSTextField` fixes that, and a test checks that every field does.
- Don't show a symbol without a label or a tooltip. Most of betterlink's ideas, such as rules and profiles, have no symbol people already know.
- Don't put a card inside a card. The page has one level of cards, and the hairline already separates what is inside.
- Don't animate for decoration, and don't skip Reduce Motion. The sidebar sits beside someone's work all day, and movement at the edge pulls their eye from it.
- Don't redraw or recolor the logo. It is drawn from code, so a copy goes stale.

## Checking your work

This is a Mac app, so phone and tablet widths don't apply. Check these instead, each in light and dark:

- The window at its smallest (780 × 540) and at the size it opens at (880 × 640).
- Text size at Small and at Largest.
- For the sidebar, one standard and one with a strong profile color.

Use a build with its own settings folder, never the installed app:

```sh
make build
export BETTERLINK_HOME="$(mktemp -d)"
open -n --env BETTERLINK_HOME="$BETTERLINK_HOME" --env BETTERLINK_APPEARANCE=dark \
  --env BETTERLINK_PAGE=general --env BETTERLINK_TOUR=off dist/betterlink.app
dist/betterlink.app/Contents/Helpers/betterlink text-size set --size largest
```

## Known gaps

Where the app and this file don't match yet, or nothing is decided. Don't guess past these; say which one you hit.

None right now. Add one here when you find it.
