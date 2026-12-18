#!/usr/bin/env node
// Writes browser-extension/tests/browser-apis.json: which of the APIs the
// Tabs extension looks for (each Command Bar action's, tab groups, page
// pictures) each supported browser engine has in its current release, read
// from MDN's browser-compat-data. tests/parity.test.mjs builds each
// browser's API from it and checks that every feature Chrome gets, Firefox
// and Safari get too, or are listed in browser-extension/parity.json with
// the reason they can't.
//
//   npm pack @mdn/browser-compat-data && tar xzf mdn-browser-compat-data-*.tgz
//   node scripts/gen-browser-apis.mjs package/data.json
//
// Run it again when a browser ships an API the extension uses (MDN's data
// moves with each release) and commit the result.
import { readFileSync, writeFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { NEEDS } from "../browser-extension/acts.js";

const root = join(dirname(fileURLToPath(import.meta.url)), "..");
const src = process.argv[2];
if (!src) {
  console.error("usage: gen-browser-apis.mjs <browser-compat-data data.json>");
  process.exit(2);
}
const bcd = JSON.parse(readFileSync(src, "utf8"));
// The engines: Brave and Dia are Chrome's, Zen is Firefox's.
const ENGINES = ["chrome", "firefox", "safari"];
// What the extension asks for besides the actions' APIs: tab groups
// (bridge.js GROUP_OPS) and page pictures (previews.js canPreview).
const PATHS = [...new Set([...Object.values(NEEDS), "tabGroups", "tabs.captureVisibleTab"])].sort();
// APIs only Chrome has, which MDN doesn't list.
const CHROME_ONLY = new Set(["readingList.addEntry", "contentSettings"]);

const num = (v) => v.split(".").map(Number);
function atOrBefore(a, b) {
  const x = num(a), y = num(b);
  for (let i = 0; i < Math.max(x.length, y.length); i++) {
    if ((x[i] || 0) !== (y[i] || 0)) return (x[i] || 0) < (y[i] || 0);
  }
  return true;
}

const current = Object.fromEntries(ENGINES.map((b) => [b,
  Object.entries(bcd.browsers[b].releases).find(([, r]) => r.status === "current")[0]]));

function has(path, browser) {
  if (CHROME_ONLY.has(path)) return browser === "chrome";
  let node = bcd.webextensions.api;
  for (const part of path.split(".")) {
    node = node && node[part];
  }
  const support = node && node.__compat && node.__compat.support[browser];
  if (!support) throw new Error(`MDN has no ${browser} entry for ${path}`);
  const entries = Array.isArray(support) ? support : [support];
  return entries.some((e) => typeof e.version_added === "string" && !e.flags && !e.partial_implementation && !e.version_removed
    && atOrBefore(e.version_added.replace(/^≤/, ""), current[browser]));
}

const out = {
  source: `@mdn/browser-compat-data ${bcd.__meta.version}`,
  current,
  apis: Object.fromEntries(ENGINES.map((b) => [b, PATHS.filter((p) => has(p, b))])),
};
const file = join(root, "browser-extension", "tests", "browser-apis.json");
writeFileSync(file, JSON.stringify(out, null, 2) + "\n");
console.log("wrote", file);
