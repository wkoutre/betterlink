# Anonymous usage stats

betterlink sends one short, anonymous note a day so we can see which versions and features are in use and what to fix next. It is on by default, and it is easy to turn off:

- in the first run, on the **Anonymous usage stats, your choice** step,
- any time on the **General** page, under **Privacy**,
- or with `betterlink analytics set --enabled off`.

`betterlink analytics get` shows whether it is on, whether this copy sends at all (and why not), the fields below, and the day the last note went out.

## What the note says

One signal, of type `betterlink.daily`, at most once per day (UTC), with these fields and nothing else:

| Field | Example | Meaning |
|---|---|---|
| `app.version` | `0.3.70` | betterlink's version (digits and dots only). |
| `os.macOS` | `26.5` | macOS major and minor version. |
| `os.appleSilicon` | `yes` | Apple silicon or Intel. |
| `setup.defaultBrowser` | `yes` | Whether betterlink is the default browser. |
| `setup.browsers` | `2-5` | How many browsers betterlink knows are installed, as a range. |
| `setup.profiles` | `2-5` | How many browser profiles it found, as a range. |
| `setup.rules` | `6-20` | How many Link Rules, as a range. |
| `setup.keyRules` | `0` | How many modifier key rules, as a range. |
| `setup.configTs` | `no` | Whether a config.ts is in use. |
| `feature.sidebar` | `yes` | Whether the sidebar is on. |
| `feature.sync` | `no` | Whether Sync is on. |

Ranges are `0`, `1`, `2-5`, `6-20`, `21-100` and `100+`, so no exact count leaves the Mac.

The note never contains a link, a domain, a page or tab title, a browser profile or Sidebar Profile name, a folder name, a rule, a file path, anything you typed, your Mac's name or serial number, or your account name.

## How Macs are counted

To count Macs rather than launches, betterlink makes a random id on this Mac the first time it sends. Only its SHA-256 hash is sent, as TelemetryDeck's `clientUser`, and TelemetryDeck salts and hashes it again before storing it. The id is not tied to anything else. Turning usage stats off deletes it, so turning them on again counts as a new Mac.

## Where it goes

To [TelemetryDeck](https://telemetrydeck.com), a privacy-focused analytics service hosted in the EU, at `https://nom.telemetrydeck.com/v2/`. TelemetryDeck does not store IP addresses. The request carries no cookies and uses an ephemeral connection. Its headers are the same on every Mac: `User-Agent` is always `betterlink` and `Accept-Language` always `en`, in place of the ones macOS would add, which name the macOS build and your languages.

## When nothing is sent

- When usage stats are off.
- Before the tour's usage stats step has been seen: on a new Mac, until the first run is finished or skipped; on a Mac that had betterlink before stats existed, until What's New is shown or dismissed.
- When `BETTERLINK_HOME` is set (tests and development).
- In a build without a TelemetryDeck app ID (`BetterlinkTelemetryDeckAppID` in Info.plist). `make build` and `make install` blank it, as they blank the update key, so only release builds send.

A copy running from outside `/Applications` (a development build, or one still in Downloads) marks its notes as test data, so they are kept out of the real numbers.

The code is `Sources/BetterlinkCore/UsageStats.swift` (what is sent) and `Sources/Betterlink/UsageStatsSender.swift` (when). A test pins the note's fields to this page.
