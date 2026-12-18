// Every supported browser gets every feature of the Tabs extension that its
// browser can run (docs/acceptance.md, "Same features in every browser").
// Each browser's API is built from MDN's data for its current release
// (browser-apis.json, scripts/gen-browser-apis.mjs), and its features are
// worked out exactly as its hello does: the commands (`ops`) and the Command
// Bar actions (`acts`). Whatever Chrome gets and another browser doesn't must
// be listed in browser-extension/parity.json with the API that browser lacks.
// Run: node --test browser-extension/tests
import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { opsFor } from "../bridge.js";
import { actsFor } from "../acts.js";
import { makeHello, safariApi } from "../safari/link.js";

const here = dirname(fileURLToPath(import.meta.url));
const read = (...p) => readFileSync(join(here, "..", ...p), "utf8");
const surfaces = JSON.parse(read("tests", "browser-apis.json"));
const parity = JSON.parse(read("parity.json"));

const fn = () => async () => {};
// A browser API object that has exactly the listed paths, plus the tab and
// window calls every supported browser has (the bridge's core commands).
function apiWith(paths) {
  const api = {
    runtime: { id: "x", getURL: (p) => p },
    tabs: { query: fn(), get: fn(), create: fn(), remove: fn(), move: fn(), onActivated: {}, onUpdated: {} },
    windows: { getAll: fn(), get: fn(), getLastFocused: fn(), onCreated: {}, onRemoved: {}, onFocusChanged: {}, onBoundsChanged: {} },
  };
  for (const path of paths) {
    const parts = path.split(".");
    let at = api;
    for (const part of parts.slice(0, -1)) at = at[part] = at[part] || {};
    const last = parts[parts.length - 1];
    at[last] = parts.length === 1 ? {} : fn();
  }
  return api;
}

const features = (ops, acts) => new Set([...ops, ...acts.map((a) => "act:" + a)]);

// Each browser as its own background builds its hello.
function chromeFeatures() {
  const api = apiWith(surfaces.apis.chrome);
  return features(opsFor(api), actsFor(api));
}
function firefoxFeatures() {
  const api = apiWith(surfaces.apis.firefox);
  return features(opsFor(api), actsFor(api));
}
function safariFeatures() {
  const hello = makeHello({ version: "0", userAgent: "", instance: "i", api: safariApi(apiWith(surfaces.apis.safari), "p.html") });
  return features(hello.ops, hello.acts);
}

for (const [browser, got] of [["Firefox", firefoxFeatures], ["Safari", safariFeatures]]) {
  test(`${browser} gets every feature Chrome gets, but for what its API can't do (parity.json)`, () => {
    const chrome = chromeFeatures();
    const mine = got();
    const missing = [...chrome].filter((f) => !mine.has(f)).sort();
    const listed = Object.keys(parity[browser] || {}).sort();
    const unlisted = missing.filter((f) => !listed.includes(f));
    assert.deepEqual(unlisted, [], `${browser} lacks ${unlisted.join(", ")}: make it work there, or list it in parity.json with the ${browser} API it lacks`);
    const stale = listed.filter((f) => !missing.includes(f));
    assert.deepEqual(stale, [], `${browser} now has ${stale.join(", ")}: take it out of parity.json`);
  });
}

test("every reason in parity.json names what the browser lacks", () => {
  for (const browser of ["Firefox", "Safari"]) {
    for (const [feature, why] of Object.entries(parity[browser])) {
      assert.match(why, new RegExp(`^${browser}('s)? `), `${browser} ${feature}: say what ${browser} lacks`);
      assert.doesNotMatch(why, /\b(yet|later|todo|not built|not done)\b/i, `${browser} ${feature}: a missing build is not a reason`);
    }
  }
});

test("Safari pictures tabs for the tab switcher and runs the Command Bar's actions its API has", () => {
  const f = safariFeatures();
  for (const want of ["capture", "act:pin", "act:zoom", "act:back", "act:forward", "act:windowState", "act:closeWindow"]) {
    assert.ok(f.has(want), want);
  }
});

test("no browser's background turns a feature off that its API has", () => {
  for (const file of ["background.js", "firefox/firefox-background.js", "safari/safari-background.js"]) {
    assert.doesNotMatch(read(file), /pictures\s*:\s*false/, file);
  }
});
