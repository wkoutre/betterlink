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
import { launchProfile, locate, missing, pages, poll, startApp, version } from "./harness.mjs";

test("acceptance: first run, a second profile, a late start and a browser that never answers", { skip: missing, timeout: 180000 }, async (t) => {
  const work = mkdtempSync(join(tmpdir(), "bl-accept-"));
  t.after(() => rmSync(work, { recursive: true, force: true }));
  const sockets = join(work, "sockets");
  mkdirSync(sockets);
  const { server, url } = await pages();
  t.after(() => server.close());

  const app = startApp(sockets);
  t.after(() => app.app.kill());
  const withTabs = (s) => s.sessions.filter((x) => x.hasSnapshot && x.windows.length > 0);
  // Every state in which the app held a profile's tabs under no id.
  const untagged = (app) => app.states.flatMap((st) => st.sessions.filter((x) => x.hasSnapshot && !x.instance));

  // A: first run.
  const first = await launchProfile(join(work, "first"), sockets);
  t.after(() => first.context.close());
  let s = await app.until((s) => withTabs(s).length === 1, "A: the first profile's tabs", 30000);
  const a = await first.instance();
  assert.ok(a?.startsWith("betterlink-instance-"), "A: the copy keeps an id in its profile's storage");
  assert.equal(withTabs(s)[0].instance, a, "A: the session is that copy");
  assert.equal(withTabs(s)[0].extension, version);
  // The app names the profile from its folder: the id must reach the disk.
  assert.equal(await poll(() => locate(a, join(work, "first")), "A: the app finds the copy's profile folder"), "Default");

  // B: a second profile gets the extension while everything runs.
  const second = await launchProfile(join(work, "second"), sockets);
  t.after(() => second.context.close());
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
  s = await app.until((s) => iconOf(s).startsWith("data:image/"), "L: the page's own icon", 15000);
  const read = iconOf(s);
  const from = app.states.length;
  await mail.evaluate(() => { document.querySelector("link[rel=icon]").href = "/unread.png"; });
  await app.until((s) => iconOf(s).startsWith("data:image/") && iconOf(s) !== read, "L: the icon it changed to", 15000);
  assert.deepEqual(app.states.slice(from).map(iconOf).filter((i) => !i.startsWith("data:image/")), [], "L: a picture the whole way");
  await mail.close();

  // C: betterlink starts after the browser: every copy's hello and tabs.
  const late = startApp(sockets);
  t.after(() => late.app.kill());
  s = await late.until((s) => withTabs(s).length === 2, "C: a late start sees both profiles' tabs", 15000);
  assert.deepEqual(untagged(late), [], "C: each copy's id came before its tabs");

  // D2: the browser never answers tabGroups.query (Dia 1.61's "Uniswap"
  // profile on MAC-MINI-24). The tabs still arrive: the snapshot doesn't
  // wait for the groups.
  await first.worker.evaluate(() => { chrome.tabGroups.query = () => new Promise(() => {}); });
  const noGroups = startApp(sockets);
  t.after(() => noGroups.app.kill());
  s = await noGroups.until((s) => s.sessions.some((x) => x.instance === a && x.hasSnapshot && x.windows.length > 0),
    "D2: tabs arrive although tabGroups.query never answers", 15000);
  noGroups.app.kill();

  // D: the browser never answers windows.getAll. A new connection asks for
  // a snapshot; the copy says which call is stuck within STALL_MS and
  // answers a ping at once, while everything else waits behind the snapshot.
  await second.worker.evaluate(() => { chrome.windows.getAll = () => new Promise(() => {}); });
  const stuck = startApp(sockets);
  t.after(() => stuck.app.kill());
  s = await stuck.until((s) => s.sessions.some((x) => x.instance === b && !x.hasSnapshot && x.waitingOn?.step === "windows.getAll"),
    "D: the stuck copy says the browser hasn't answered windows.getAll", 15000);
  assert.ok(s.sessions.some((x) => x.instance === a && x.hasSnapshot), "D: the other profile is unaffected");
  stuck.cmd("ping");
  await poll(() => stuck.until((s) => s.sessions.find((x) => x.instance === b)?.waitingOn?.step === "windows.getAll", "D: ping", 3000), "D: ping answered");
});
