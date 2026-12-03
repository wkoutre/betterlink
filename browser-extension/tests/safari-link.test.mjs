// Safari's link to betterlink (safari/link.js). Run: node --test browser-extension/tests
import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { createLink, makeHello, SAFARI_OPS, safariApi } from "../safari/link.js";
import { OPS } from "../bridge.js";

const here = dirname(fileURLToPath(import.meta.url));
const tick = () => new Promise((r) => setImmediate(r));

// A native side whose answers the test hands out one at a time.
function native() {
  const requests = [];
  return {
    requests,
    send: (body) => new Promise((resolve, reject) => requests.push({ body, resolve, reject })),
    answer(i, value = { ok: true }) { requests[i].resolve(value); },
    fail(i) { requests[i].reject(new Error("no app")); },
  };
}

function fakeClock() {
  const timers = new Map();
  let next = 1;
  let t = 0;
  return {
    opts: { setTimer: (fn, ms) => { const id = next++; timers.set(id, fn); return id; }, clearTimer: (id) => timers.delete(id), now: () => t },
    pending: () => timers.size,
    fire() { const all = [...timers.values()]; timers.clear(); for (const f of all) f(); },
    advance(ms) { t += ms; },
  };
}

function setup(id = "betterlink-instance-me") {
  const n = native();
  const clock = fakeClock();
  const link = createLink({
    sendNative: n.send,
    instance: Promise.resolve(id),
    hello: () => ({ type: "hello", instance: id }),
    reconnectOptions: clock.opts,
  });
  const handled = [];
  let snapshots = 0;
  link.attach({
    snapshot: async () => { snapshots++; link.send({ type: "snapshot", n: snapshots }); },
    handle: (cmd) => handled.push(cmd),
  });
  return { n, clock, link, handled, snaps: () => snapshots };
}

test("one request at a time, and what comes meanwhile goes next, in order", async () => {
  const { n, link } = setup();
  link.connect();
  await tick();
  assert.equal(n.requests.length, 1);
  assert.deepEqual(n.requests[0].body, { instance: "betterlink-instance-me", messages: [{ type: "hello", instance: "betterlink-instance-me" }] });
  // The snapshot and two events wait behind the hello.
  link.send({ type: "event", seq: 2 });
  link.send({ type: "event", seq: 3 });
  await tick();
  assert.equal(n.requests.length, 1, "nothing overtakes the request in flight");
  n.answer(0);
  await tick(); await tick();
  assert.equal(n.requests.length, 2);
  assert.deepEqual(n.requests[1].body.messages, [{ type: "snapshot", n: 1 }, { type: "event", seq: 2 }, { type: "event", seq: 3 }]);
  n.answer(1);
  await tick(); await tick();
  assert.equal(n.requests.length, 2, "nothing more to send");
  assert.equal(link.waiting, 0);
});

test("no answer drops what waited and tries again later with hello and a snapshot", async () => {
  const { n, clock, link, snaps } = setup();
  link.connect();
  await tick();
  link.send({ type: "event", seq: 2 });
  n.answer(0, { ok: false, error: "betterlink isn't running" });
  await tick(); await tick();
  assert.equal(link.connected, false);
  assert.equal(link.waiting, 0, "dropped: the next snapshot covers it");
  assert.equal(n.requests.length, 1);
  assert.equal(clock.pending(), 1, "a try is waiting (backoff)");
  // An event while down is not queued; it may try at once (nudge).
  clock.advance(5000);
  link.send({ type: "event", seq: 3 });
  await tick();
  assert.equal(n.requests.length, 2);
  assert.deepEqual(n.requests[1].body.messages, [{ type: "hello", instance: "betterlink-instance-me" }]);
  assert.equal(snaps(), 2);
});

test("a rejected request counts as no answer", async () => {
  const { n, link } = setup();
  link.connect();
  await tick();
  n.fail(0);
  await tick(); await tick();
  assert.equal(link.connected, false);
});

test("betterlink saying it started connects at once", async () => {
  const { n, clock, link, snaps } = setup();
  link.connect();
  await tick();
  n.answer(0, { ok: false });
  await tick(); await tick();
  assert.equal(clock.pending(), 1);
  await link.fromApp({ name: "host", userInfo: {} });
  await tick();
  assert.equal(link.connected, true);
  assert.deepEqual(n.requests[1].body.messages[0], { type: "hello", instance: "betterlink-instance-me" });
  n.answer(1);
  await tick(); await tick();
  assert.equal(clock.pending(), 0, "the backoff's try is no longer needed");
  assert.equal(snaps(), 2);
});

test("a command runs only in the copy it is for", async () => {
  const { n, link, handled } = setup();
  link.connect();
  await tick();
  n.answer(0);
  await link.fromApp({ name: "cmd", userInfo: { instance: "betterlink-instance-other", cmd: '{"type":"cmd","id":"a","op":"close","tabId":1}' } });
  assert.deepEqual(handled, []);
  await link.fromApp({ name: "cmd", userInfo: { instance: "betterlink-instance-me", cmd: '{"type":"cmd","id":"b","op":"close","tabId":2}' } });
  await link.fromApp({ name: "cmd", userInfo: { instance: "betterlink-instance-me", cmd: { type: "cmd", id: "c", op: "activate", tabId: 3 } } });
  await link.fromApp({ name: "cmd", userInfo: { instance: "betterlink-instance-me", cmd: "not json" } });
  await link.fromApp({ name: "cmd", userInfo: { instance: "betterlink-instance-me", cmd: '{"type":"ack"}' } });
  await link.fromApp({ name: "other", userInfo: { instance: "betterlink-instance-me" } });
  await link.fromApp(null);
  assert.deepEqual(handled.map((c) => c.id), ["b", "c"]);
});

test("a command while down connects first, so its ack has somewhere to go", async () => {
  const { n, link, handled } = setup();
  link.connect();
  await tick();
  n.answer(0, { ok: false });
  await tick(); await tick();
  assert.equal(link.connected, false);
  await link.fromApp({ name: "cmd", userInfo: { instance: "betterlink-instance-me", cmd: '{"type":"cmd","id":"b","op":"snapshot"}' } });
  assert.equal(link.connected, true);
  assert.deepEqual(handled.map((c) => c.id), ["b"]);
});

test("Safari's hello lists only what Safari runs", () => {
  assert.ok(!SAFARI_OPS.includes("reloadSelf"));
  // Run live on Safari 27: within a window and into another.
  assert.ok(SAFARI_OPS.includes("move"));
  assert.ok(SAFARI_OPS.includes("newWindow"));
  for (const op of SAFARI_OPS) assert.ok(OPS.includes(op));
  const h = makeHello({ version: "1.2.3", userAgent: "UA", instance: "i" });
  assert.equal(h.type, "hello");
  assert.deepEqual(h.ops, SAFARI_OPS);
  assert.equal(h.instance, "i");
  assert.equal(h.extension, "1.2.3");
});

test("Safari's manifest keeps the Chromium extension's version and icons", () => {
  const chromium = JSON.parse(readFileSync(join(here, "..", "manifest.json"), "utf8"));
  const safari = JSON.parse(readFileSync(join(here, "..", "safari", "manifest.json"), "utf8"));
  assert.equal(safari.version, chromium.version);
  assert.deepEqual(safari.icons, chromium.icons);
  assert.equal(safari.manifest_version, 2);
  assert.equal(safari.background.persistent, true);
  for (const p of ["tabs", "nativeMessaging", "storage"]) assert.ok(safari.permissions.includes(p), p);
});

// A fake of the browser API that records what is called, in order.
function fakeApi() {
  const calls = [];
  let next = 100;
  const ev = () => ({ addListener() {}, removeListener() {} });
  const api = {
    tabs: {
      query: async (q) => { calls.push(["tabs.query", q]); return [{ id: 901 }]; },
      move: async (id, to) => { calls.push(["tabs.move", id, to]); return { id }; },
      remove: async (ids) => { calls.push(["tabs.remove", ids]); },
      update: async (id, p) => { calls.push(["tabs.update", id, p]); return { id, windowId: 50 }; },
      get: async (id) => ({ id, windowId: 50, active: true }),
    },
    runtime: { getManifest: () => ({ version: "1" }) },
    windows: {
      create: async (opts) => { calls.push(["windows.create", opts]); const id = next++; return { id, tabs: [{ id: 900 }] }; },
      getAll: async (o) => { calls.push(["windows.getAll", o]); return []; },
      get: async () => ({}), getLastFocused: async () => ({}), update: async () => ({}),
      onCreated: ev(), onRemoved: ev(), onFocusChanged: ev(), onBoundsChanged: ev(),
    },
  };
  return { api, calls };
}

test("a tab goes to a new window by moving it into one made empty, never by windows.create with its id", async () => {
  const { api, calls } = fakeApi();
  const safari = safariApi(api, "safari-web-extension://x/safari/placeholder.html");
  const w = await safari.windows.create({ tabId: 7, focused: true });
  assert.deepEqual(calls, [
    ["windows.create", { url: "safari-web-extension://x/safari/placeholder.html", focused: true }],
    ["tabs.move", 7, { windowId: 100, index: 1 }],
    ["tabs.remove", [900]],
    ["tabs.update", 7, { active: true }],
  ]);
  assert.ok(!calls.some(([name, opts]) => name === "windows.create" && opts && "tabId" in opts), "Safari 27 aborts on that");
  assert.equal(w.id, 100);
  assert.deepEqual(w.tabs.map((t) => t.id), [7]);
});

test("a window made with no tabs listed is asked for its placeholder", async () => {
  const { api, calls } = fakeApi();
  api.windows.create = async (opts) => { calls.push(["windows.create", opts]); return { id: 200 }; };
  await safariApi(api, "p").windows.create({ tabId: 7 });
  assert.deepEqual(calls.slice(1, 4), [["tabs.query", { windowId: 200 }], ["tabs.move", 7, { windowId: 200, index: 1 }], ["tabs.remove", [901]]]);
});

test("everything else reaches Safari's own API unchanged, and there are no tab groups", async () => {
  const { api, calls } = fakeApi();
  const safari = safariApi(api, "p");
  await safari.windows.create({ url: "https://example.com", focused: true });
  await safari.windows.getAll({ populate: true });
  assert.deepEqual(calls, [["windows.create", { url: "https://example.com", focused: true }], ["windows.getAll", { populate: true }]]);
  assert.equal(safari.tabs, api.tabs);
  assert.equal(safari.windows.onCreated, api.windows.onCreated);
  assert.equal(safari.tabGroups, undefined);
});
