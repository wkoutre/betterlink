// The acceptance flows (docs/acceptance.md) that a real Chromium can run:
// the real Tabs extension, the real betterlink-tabhost started by the
// browser over native messaging, the real SyncHub (betterlink-tabs --json)
// and the real ProfileLocator (betterlink-tabs --locate). Each flow is one a
// person goes through on a new Mac or a new profile:
//
//   A  first run: betterlink is running, the extension goes into a profile
//   B  a second profile gets the extension while the browser and betterlink run
//   C  betterlink starts after the browser
//   D2 the browser never answers tabGroups.query: the tabs still arrive
//   D  the browser never answers the extension's request for its tabs
//   L  a page changes its icon and keeps its address (an unread badge)
//   N  several apps connect at once while tabs open and close
//   O  one window's tabs are merged into another
//
// D is how Nick's Dia "UTILITY" profile left its sidebar blank (Dec 17):
// the copy said hello and nothing else. It must say which call the browser
// hasn't answered, and answer a ping, so the sidebar and `tabs helpers` can.
// D2 is what that call was, read off MAC-MINI-24's Dia "Uniswap" profile with
// extension 0.7.0 (Dec 18): tabGroups.query, which the snapshot no longer waits for.
//
//   make test-browser    (CI: test.yml's browser-e2e, on Linux)
import { test } from "node:test";
import assert from "node:assert/strict";
import { mkdirSync, mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { launchProfile, locate, missing, pages, poll, startApp, teardown, version } from "./harness.mjs";

test("acceptance: first run, a second profile, a late start and a browser that never answers", { skip: missing, timeout: 180000 }, async (t) => {
  const later = teardown(t);
  const work = mkdtempSync(join(tmpdir(), "bl-accept-"));
  later(() => rmSync(work, { recursive: true, force: true }));
  const sockets = join(work, "sockets");
  mkdirSync(sockets);
  const { server, url } = await pages();
  later(() => server.close());

  const app = startApp(sockets);
  later(() => app.app.kill());
  const withTabs = (s) => s.sessions.filter((x) => x.hasSnapshot && x.windows.length > 0);
  // Every state in which the app held a profile's tabs under no id.
  const untagged = (app) => app.states.flatMap((st) => st.sessions.filter((x) => x.hasSnapshot && !x.instance));

  // A: first run.
  const first = await launchProfile(join(work, "first"), sockets);
  later(() => first.context.close());
  let s = await app.until((s) => withTabs(s).length === 1, "A: the first profile's tabs", 30000);
  const a = await first.instance();
  assert.ok(a?.startsWith("betterlink-instance-"), "A: the copy keeps an id in its profile's storage");
  assert.equal(withTabs(s)[0].instance, a, "A: the session is that copy");
  assert.equal(withTabs(s)[0].extension, version);
  // The app names the profile from its folder: the id must reach the disk.
  assert.equal(await poll(() => locate(a, join(work, "first")), "A: the app finds the copy's profile folder"), "Default");

  // B: a second profile gets the extension while everything runs.
  const second = await launchProfile(join(work, "second"), sockets);
  later(() => second.context.close());
  await second.context.newPage().then((p) => p.goto(url("/second")));
  s = await app.until((s) => withTabs(s).length === 2, "B: the second profile's tabs", 30000);
  // Read once its tabs came: the copy writes its id before its hello.
  const b = await second.instance();
  assert.notEqual(a, b, "B: each profile's copy has its own id");
  // The page's address can come in an event after the copy's first snapshot.
  const hasSecond = (x) => x.windows.flatMap((w) => w.tabs).some((t) => t.url === url("/second"));
  s = await app.until((s) => withTabs(s).some((x) => x.instance === b && hasSecond(x)), "B: the second profile's own tabs", 15000);
  assert.deepEqual(new Set(withTabs(s).map((x) => x.instance)), new Set([a, b]));
  // A copy's hello, with its id, comes before its tabs: the app never held a
  // profile's tabs under no id, not even for one state (CI runs 50369811102
  // and 50162612846 caught the snapshot answered ahead of the hello).
  assert.deepEqual(untagged(app), [], "A, B: no session ever had tabs before its id");
  assert.equal(await poll(() => locate(b, join(work, "second")), "B: the app finds the second copy's folder"), "Default");
  assert.equal(locate(b, join(work, "first")), "", "B: and not in the first profile's folder");

  // L: a page swaps its icon at the same address: the app gets the new
  // picture, and never holds the bare address in between (a letter in the sidebar).
  const mail = await second.context.newPage();
  await mail.goto(url("/icon/mail"));
  const iconOf = (s) => s.sessions.flatMap((x) => x.windows).flatMap((w) => w.tabs).find((t) => t.url === url("/icon/mail"))?.favIconUrl ?? "";
  // The color the app would draw now: "red" (/read.png), "blue" (/unread.png), or neither.
  const color = () => mail.evaluate(async (src) => {
    if (!src.startsWith("data:image/")) return "no picture";
    const img = new Image();
    img.src = src;
    await img.decode();
    const c = document.createElement("canvas").getContext("2d");
    c.drawImage(img, 0, 0);
    const [r, , b] = c.getImageData(img.width >> 1, img.height >> 1, 1, 1).data;
    return r > 150 && b < 100 ? "red" : b > 150 && r < 100 ? "blue" : "other";
  }, iconOf(app.states.at(-1)));
  await poll(async () => (await color()) === "red", "L: the page's own icon");
  const from = app.states.length;
  // There and back a few times: always the newest, never the one before.
  for (const [href, want] of [["/unread.png", "blue"], ["/read.png", "red"], ["/unread.png", "blue"], ["/read.png", "red"]]) {
    await mail.evaluate((h) => { document.querySelector("link[rel=icon]").href = h; }, href);
    await poll(async () => (await color()) === want, `L: the icon it changed to, ${href}`);
  }
  assert.deepEqual(app.states.slice(from).map(iconOf).filter((i) => !i.startsWith("data:image/")), [], "L: a picture the whole way");
  // A badge the page draws itself.
  const drawn = await mail.evaluate(() => {
    const c = document.createElement("canvas");
    c.width = c.height = 16;
    c.getContext("2d").fillRect(0, 0, 8, 8);
    return (document.querySelector("link[rel=icon]").href = c.toDataURL());
  });
  await app.until((s) => iconOf(s) === drawn, "L: a badge the page drew", 15000);
  await new Promise((r) => setTimeout(r, 500));
  assert.equal(iconOf(app.states.at(-1)), drawn, "L: the browser's saved icon never replaces it");
  await mail.close();

  // O: every tab of one window goes into another (the Command Bar's Merge
  // Windows): each window still shows one tab in front, the browser's.
  await second.worker.evaluate(async () => {
    const [into] = await chrome.windows.getAll({ populate: true });
    const from = await chrome.windows.create({ url: ["about:blank?1", "about:blank?2"] });
    await new Promise((r) => setTimeout(r, 300));
    await chrome.tabs.move(from.tabs.map((t) => t.id), { windowId: into.id, index: -1 });
  });
  const shown = (windows) => JSON.stringify(windows.toSorted((x, y) => x.id - y.id).map((w) => [w.id, w.tabs.map((t) => [t.id, t.active])]));
  const inApp = (app) => shown(app.states.at(-1)?.sessions.find((x) => x.instance === b)?.windows ?? []);
  const inBrowser = async () => shown(await second.worker.evaluate(() => chrome.windows.getAll({ populate: true })));
  await poll(async () => inApp(app) === await inBrowser(),
    "O: after a merge the app's tabs, and the one in front, are the browser's", 10000);

  // N: several apps connect at once while tabs open and close: each asks for
  // the list, and none of them misses a tab.
  const crowd = [1, 2, 3].map(() => startApp(sockets));
  later(() => crowd.forEach((c) => c.app.kill()));
  await second.worker.evaluate(async () => {
    for (let i = 0; i < 12; i++) {
      const t = await chrome.tabs.create({ url: "about:blank?n" + i, active: i % 3 === 0, index: 0 });
      if (i % 2) await chrome.tabs.remove(t.id);
    }
  });
  const now = await inBrowser();
  for (const c of crowd) {
    await poll(() => inApp(c) === now, "N: every app has the browser's tabs, in its order", 10000);
    c.app.kill();
  }

  // C: betterlink starts after the browser: every copy's hello and tabs.
  const late = startApp(sockets);
  later(() => late.app.kill());
  s = await late.until((s) => withTabs(s).length === 2, "C: a late start sees both profiles' tabs", 15000);
  assert.deepEqual(untagged(late), [], "C: each copy's id came before its tabs");

  // D2: the browser never answers tabGroups.query (Dia 1.61's "Uniswap"
  // profile on MAC-MINI-24). The tabs still arrive: the snapshot doesn't
  // wait for the groups.
  await first.worker.evaluate(() => { chrome.tabGroups.query = () => new Promise(() => {}); });
  const noGroups = startApp(sockets);
  later(() => noGroups.app.kill());
  s = await noGroups.until((s) => s.sessions.some((x) => x.instance === a && x.hasSnapshot && x.windows.length > 0),
    "D2: tabs arrive although tabGroups.query never answers", 15000);
  noGroups.app.kill();

  // D: the browser never answers windows.getAll. A new connection asks for
  // a snapshot; the copy says which call is stuck within STALL_MS and
  // answers a ping at once, while everything else waits behind the snapshot.
  await second.worker.evaluate(() => { chrome.windows.getAll = () => new Promise(() => {}); });
  const stuck = startApp(sockets);
  later(() => stuck.app.kill());
  s = await stuck.until((s) => s.sessions.some((x) => x.instance === b && !x.hasSnapshot && x.waitingOn?.step === "windows.getAll"),
    "D: the stuck copy says the browser hasn't answered windows.getAll", 15000);
  assert.ok(s.sessions.some((x) => x.instance === a && x.hasSnapshot), "D: the other profile is unaffected");
  stuck.cmd("ping");
  await poll(() => stuck.until((s) => s.sessions.find((x) => x.instance === b)?.waitingOn?.step === "windows.getAll", "D: ping", 3000), "D: ping answered");
});
