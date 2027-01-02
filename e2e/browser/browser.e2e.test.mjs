// The real Tabs extension in a real Chromium (#37): background.js and bridge.js
// running on the browser's own chrome.tabs and chrome.tabGroups, launched by the
// browser over native messaging into the real betterlink-tabhost, read by the
// real SyncHub (betterlink-tabs --json). Pages come from a local server: no
// network.
//
//   make test-browser   (or by hand:)
//   swift build --product betterlink-tabhost && swift build --product betterlink-tabs
//   cd e2e/browser && npm ci && npx playwright install chromium && cd ../..
//   node --test e2e/browser/browser.e2e.test.mjs
//
// CI runs it on Linux (test.yml's browser-e2e): the host and SyncHub are
// Foundation only, and Chromium's native messaging is the same there. Skipped
// when Playwright or the built binaries are missing, unless
// BETTERLINK_BROWSER_E2E=required (CI), when that fails instead.
// DEBUG_E2E=1 prints every state the app sees; HEADED=1 shows the browser.
import { test } from "node:test";
import assert from "node:assert/strict";
import { spawn } from "node:child_process";
import { createHash } from "node:crypto";
import { existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { createServer } from "node:http";
import { createRequire } from "node:module";
import { tmpdir } from "node:os";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { teardown } from "./harness.mjs";

const root = resolve(dirname(fileURLToPath(import.meta.url)), "../..");
const BIN = process.env.BETTERLINK_TABS_BIN || join(root, ".build/debug");
const HOST = join(BIN, "betterlink-tabhost");
const APP = join(BIN, "betterlink-tabs");
const EXTENSION = join(root, "browser-extension");

let chromium = null;
try { ({ chromium } = createRequire(import.meta.url)("playwright")); } catch {}
const absent = !chromium ? "Playwright isn't installed (cd e2e/browser && npm ci)"
  : !existsSync(HOST) || !existsSync(APP) ? "build betterlink-tabhost and betterlink-tabs first" : false;
if (absent && process.env.BETTERLINK_BROWSER_E2E === "required") throw new Error(absent);
const missing = absent;

// The id Chrome gives the unpacked extension: from the manifest's key.
function extensionId() {
  const { key } = JSON.parse(readFileSync(join(EXTENSION, "manifest.json"), "utf8"));
  const hex = createHash("sha256").update(Buffer.from(key, "base64")).digest("hex").slice(0, 32);
  return [...hex].map((c) => String.fromCharCode(97 + parseInt(c, 16))).join("");
}

// Pages with titles, from 127.0.0.1.
async function pages() {
  const server = createServer((req, res) => {
    res.writeHead(200, { "content-type": "text/html" });
    res.end(`<!doctype html><title>page ${req.url}</title><p>${req.url}`);
  });
  await new Promise((r) => server.listen(0, "127.0.0.1", r));
  return { server, url: (p) => `http://127.0.0.1:${server.address().port}${p}` };
}

// betterlink-tabs --json: the app's SyncHub, one JSON state per change.
function startApp(dir) {
  const app = spawn(APP, ["--json"], { env: { ...process.env, BETTERLINK_TABS_SOCKET_DIR: dir }, stdio: ["pipe", "pipe", "inherit"] });
  const states = [];
  const waiters = [];
  let rest = "";
  app.stdout.on("data", (c) => {
    rest += c;
    let i;
    while ((i = rest.indexOf("\n")) >= 0) {
      const s = JSON.parse(rest.slice(0, i));
      rest = rest.slice(i + 1);
      if (!s.sessions) continue; // an answer or a picture, not a state
      states.push(s);
      if (process.env.DEBUG_E2E) console.error("state", s.lastEvent, JSON.stringify((s.sessions[0]?.windows ?? []).map((w) => [w.groups, w.tabs.map((x) => [x.id, x.url.slice(-4), x.muted, x.groupId])])));
      for (const w of [...waiters]) if (w.pred(s)) { waiters.splice(waiters.indexOf(w), 1); w.resolve(s); }
    }
  });
  const until = (pred, label, ms = 10000) => new Promise((resolve, reject) => {
    if (states.length && pred(states.at(-1))) return resolve(states.at(-1));
    waiters.push({ pred, resolve });
    setTimeout(() => reject(new Error(`timed out waiting for: ${label}\nlast state: ${JSON.stringify(states.at(-1))}`)), ms).unref();
  });
  return { app, until, cmd: (line) => app.stdin.write(line + "\n") };
}

test("the real extension in a real Chromium: both directions through the real host", { skip: missing, timeout: 120000 }, async (t) => {
  const work = mkdtempSync(join(tmpdir(), "bl-browser-"));
  const later = teardown(t);
  later(() => rmSync(work, { recursive: true, force: true }));
  const sockets = join(work, "sockets");
  const profile = join(work, "profile");
  mkdirSync(sockets);
  // A temporary profile's own NativeMessagingHosts folder: nothing outside it is touched.
  mkdirSync(join(profile, "NativeMessagingHosts"), { recursive: true });
  writeFileSync(join(profile, "NativeMessagingHosts", "com.wkoutre.betterlink.tabs.json"), JSON.stringify({
    name: "com.wkoutre.betterlink.tabs",
    description: "betterlink tabs (test)",
    path: HOST,
    type: "stdio",
    allowed_origins: [`chrome-extension://${extensionId()}/`],
  }));

  const { server, url } = await pages();
  later(() => server.close());
  const { app, until, cmd } = startApp(sockets);
  later(() => app.kill());

  const context = await chromium.launchPersistentContext(profile, {
    channel: "chromium", // the new headless mode, which runs extensions
    headless: process.env.HEADED !== "1",
    args: [`--disable-extensions-except=${EXTENSION}`, `--load-extension=${EXTENSION}`],
    env: { ...process.env, BETTERLINK_TABS_SOCKET_DIR: sockets, BETTERLINK_TABS_BROWSER_NAME: "Chromium (test)" },
  });
  later(() => context.close());
  const worker = context.serviceWorkers()[0] ?? await context.waitForEvent("serviceworker");
  // The browser's own word, from inside the extension.
  const browserTabs = () => worker.evaluate(async () =>
    // A page still on its way is in pendingUrl, and the app is told that
    // address (bridge.js): read the same one, or a slow load looks missing.
    (await chrome.tabs.query({})).map((t) => ({ id: t.id, url: t.url || t.pendingUrl, muted: t.mutedInfo.muted, groupId: t.groupId })));
  const version = JSON.parse(readFileSync(join(EXTENSION, "manifest.json"), "utf8")).version;

  const session = (s) => s.sessions[0];
  const tabs = (s) => session(s)?.windows.flatMap((w) => w.tabs) ?? [];
  const urls = (s) => tabs(s).map((x) => x.url);
  const tabAt = (s, u) => tabs(s).find((x) => x.url === u);

  let s = await until((s) => session(s)?.extension === version && session(s).windows.length > 0, "the extension's hello and snapshot", 30000);
  assert.equal(session(s).browser, "Chromium (test)");
  assert.ok(session(s).ops.includes("group"), "a browser with tab groups is offered the group commands");

  // App -> browser -> app.
  for (const p of ["/a", "/b", "/c"]) {
    cmd(`open ${url(p)}`);
    s = await until((s) => urls(s).includes(url(p)), `opened ${p}`);
  }
  const [a, b, c] = ["/a", "/b", "/c"].map((p) => tabAt(s, url(p)).id);
  for (const p of ["/a", "/b", "/c"]) assert.ok((await browserTabs()).some((x) => x.url === url(p)), `the browser has ${p}`);

  const win = (s) => session(s).windows.find((w) => w.tabs.some((x) => x.id === c));
  cmd(`move ${c} 0`);
  s = await until((s) => tabs(s)[0]?.id === c, "moved to the front");

  cmd(`mute ${b}`);
  s = await until((s) => tabs(s).find((x) => x.id === b)?.muted === true, "muted");
  assert.equal((await browserTabs()).find((x) => x.id === b).muted, true, "the browser really muted it");

  cmd(`navigate ${a} ${url("/a2")}`);
  s = await until((s) => tabs(s).find((x) => x.id === a)?.url === url("/a2"), "navigated, same tab");

  cmd(`duplicate ${a}`);
  s = await until((s) => urls(s).filter((u) => u === url("/a2")).length === 2, "duplicated");
  const copy = tabs(s).find((x) => x.url === url("/a2") && x.id !== a).id;

  // Chrome's tab groups (#34).
  cmd(`group ${b} ${c}`);
  // The tabs' new groupId and the group itself come in separate events, in
  // either order (tabs.onUpdated, tabGroups.onCreated): wait for both.
  s = await until((s) => {
    const g = tabs(s).find((x) => x.id === b)?.groupId;
    return g > 0 && tabs(s).find((x) => x.id === c)?.groupId === g && win(s).groups.some((w) => w.id === g);
  }, "grouped, and the window lists the group");
  const group = tabs(s).find((x) => x.id === b).groupId;
  cmd(`collapse ${group}`);
  s = await until((s) => win(s).groups.find((g) => g.id === group)?.collapsed === true, "collapsed");
  assert.equal(await worker.evaluate((id) => chrome.tabGroups.get(id).then((g) => g.collapsed), group), true, "the browser really collapsed it");
  cmd(`expand ${group}`);
  s = await until((s) => win(s).groups.find((g) => g.id === group)?.collapsed === false, "expanded");
  // The browser renames it: the app hears of it.
  await worker.evaluate((id) => chrome.tabGroups.update(id, { title: "Trip", color: "green" }), group);
  s = await until((s) => win(s).groups.find((g) => g.id === group)?.title === "Trip", "renamed in the browser");
  cmd(`ungroup ${b} ${c}`);
  s = await until((s) => tabs(s).every((x) => x.groupId === -1) && win(s).groups.length === 0, "ungrouped, group gone");

  // Browser -> app: a tab the browser opens by itself.
  await worker.evaluate((u) => chrome.tabs.create({ url: u }), url("/from-browser"));
  s = await until((s) => urls(s).includes(url("/from-browser")), "a tab the browser opened");

  // Close Other Tabs: several in one command.
  cmd(`close ${copy} ${c}`);
  s = await until((s) => !tabs(s).some((x) => x.id === copy || x.id === c), "closed several");
  const left = await browserTabs();
  assert.ok(!left.some((x) => x.id === copy || x.id === c), "the browser really closed them");
  assert.deepEqual(new Set(left.map((x) => x.id)), new Set(tabs(s).map((x) => x.id)), "app and browser agree on every tab");
});
