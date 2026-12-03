// Safari's link to betterlink (safari/link.js). Run: node --test browser-extension/tests
import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { createLink, makeHello, SAFARI_OPS } from "../safari/link.js";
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
  assert.ok(!SAFARI_OPS.includes("move"));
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
