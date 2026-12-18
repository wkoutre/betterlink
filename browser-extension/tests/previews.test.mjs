// Node tests for previews.js (the tab switcher's page pictures) and the
// bridge's `capture` command, against a fake browser API.
import { test } from "node:test";
import assert from "node:assert/strict";
import { createBridge, opsFor } from "../bridge.js";
import { canPreview, createPreviews, GAP_MS, KEEP, SETTLE_MS } from "../previews.js";

// Timers run only when the test says, and the clock is the test's.
function clock() {
  let t = 1_000_000;
  let next = 1;
  const timers = new Map();
  return {
    now: () => t,
    setTimer: (fn, ms) => { const id = next++; timers.set(id, { fn, at: t + ms }); return id; },
    clearTimer: (id) => { timers.delete(id); },
    // Moves the clock on and runs every timer due by then, in order.
    async advance(ms) {
      t += ms;
      for (;;) {
        const due = [...timers].filter(([, x]) => x.at <= t).sort((a, b) => a[1].at - b[1].at)[0];
        if (!due) break;
        timers.delete(due[0]);
        due[1].fn();
        await flush();
      }
      await flush();
    },
    pending: () => timers.size,
  };
}
const flush = async () => { for (let i = 0; i < 20; i++) await Promise.resolve(); };

function fakeApi({ active = { 1: { id: 10, windowId: 1 } }, refuse = false } = {}) {
  const shots = [];
  return {
    shots,
    active,
    tabs: {
      query: async ({ windowId }) => (active[windowId] ? [active[windowId]] : []),
      captureVisibleTab: async (windowId, opts) => {
        shots.push([windowId, opts]);
        if (refuse) throw new Error("Cannot access contents of the page");
        return `data:image/jpeg;base64,shot-${windowId}-${active[windowId] && active[windowId].id}`;
      },
    },
  };
}

function setup(opts) {
  const c = clock();
  const api = fakeApi(opts);
  const out = [];
  const p = createPreviews(api, (m) => out.push(m), { small: async (u) => u + "-small", setTimer: c.setTimer, clearTimer: c.clearTimer, now: c.now });
  return { c, api, out, p };
}

test("a tab coming to the front is pictured once its page is drawn, card sized", async () => {
  const { c, api, out, p } = setup();
  p.activated({ tabId: 10, windowId: 1 });
  await c.advance(SETTLE_MS - 1);
  assert.equal(api.shots.length, 0, "not before the page is drawn");
  await c.advance(1);
  assert.deepEqual(api.shots, [[1, { format: "jpeg", quality: 80 }]]);
  assert.deepEqual(out, [{ type: "preview", tabId: 10, windowId: 1, image: "data:image/jpeg;base64,shot-1-10-small" }]);
});

test("switching on before the picture is taken pictures only the tab you stopped on", async () => {
  const { c, api, out, p } = setup();
  p.activated({ tabId: 10, windowId: 1 });
  await c.advance(100);
  api.active[1] = { id: 11, windowId: 1 };
  p.activated({ tabId: 11, windowId: 1 });
  await c.advance(SETTLE_MS);
  assert.equal(api.shots.length, 1);
  assert.equal(out.length, 1);
  assert.equal(out[0].tabId, 11);
});

test("a picture whose tab went away from the front while it was taken is not sent", async () => {
  const c = clock();
  const api = fakeApi();
  const capture = api.tabs.captureVisibleTab;
  api.tabs.captureVisibleTab = async (w, o) => {
    const shot = await capture(w, o);
    api.active[1] = { id: 12, windowId: 1 }; // the person switched meanwhile
    return shot;
  };
  const out = [];
  const p = createPreviews(api, (m) => out.push(m), { small: async (u) => u, setTimer: c.setTimer, clearTimer: c.clearTimer, now: c.now });
  assert.equal(await p.captureNow(1), false);
  assert.deepEqual(out, []);
});

test("pictures are taken at most one per GAP_MS, under Chrome's two a second", async () => {
  const { c, api, p } = setup({ active: { 1: { id: 10, windowId: 1 }, 2: { id: 20, windowId: 2 } } });
  const a = p.captureNow(1);
  await flush();
  const b = p.captureNow(2);
  await flush();
  assert.equal(api.shots.length, 1, "the second waits");
  await c.advance(GAP_MS - 1);
  assert.equal(api.shots.length, 1);
  await c.advance(1);
  assert.equal(api.shots.length, 2);
  assert.equal(await a, true);
  assert.equal(await b, true);
});

test("private windows, pages the browser won't picture and empty windows send nothing", async () => {
  const priv = setup({ active: { 1: { id: 10, windowId: 1, incognito: true } } });
  assert.equal(await priv.p.captureNow(1), false);
  assert.equal(priv.api.shots.length, 0, "a private tab is never pictured");
  const refused = setup({ refuse: true });
  assert.equal(await refused.p.captureNow(1), false);
  assert.deepEqual(refused.out, []);
  const empty = setup({ active: {} });
  assert.equal(await empty.p.captureNow(1), false);
});

test("a page that finishes loading in front is pictured again; one behind is not", async () => {
  const { c, api, p } = setup();
  p.updated({ id: 10, windowId: 1, active: false }, { status: "complete" });
  p.updated({ id: 10, windowId: 1, active: true }, { title: "x" });
  await c.advance(SETTLE_MS);
  assert.equal(api.shots.length, 0);
  p.updated({ id: 10, windowId: 1, active: true }, { status: "complete" });
  await c.advance(SETTLE_MS);
  assert.equal(api.shots.length, 1);
});

test("a window coming to the front is pictured; no window (-1) is not", async () => {
  const { c, api, p } = setup();
  p.focused(-1);
  await c.advance(SETTLE_MS);
  assert.equal(api.shots.length, 0);
  p.focused(1);
  await c.advance(SETTLE_MS);
  assert.equal(api.shots.length, 1);
});

test("pictures are kept for an app that connects anew, newest KEEP, closed tabs dropped", async () => {
  const { c, api, out, p } = setup();
  for (let id = 1; id <= KEEP + 2; id++) {
    api.active[1] = { id, windowId: 1 };
    await p.captureNow(1);
    await c.advance(GAP_MS);
  }
  p.removed(KEEP + 2);
  out.length = 0;
  p.resend();
  assert.equal(out.length, KEEP - 1);
  assert.equal(out[0].tabId, 3, "the two oldest went");
  assert.ok(!out.some((m) => m.tabId === KEEP + 2), "a closed tab's picture is not sent again");
});

test("stop forgets the pictures it was about to take", async () => {
  const { c, api, p } = setup();
  p.activated({ tabId: 10, windowId: 1 });
  p.stop();
  await c.advance(SETTLE_MS);
  assert.equal(api.shots.length, 0);
  assert.equal(c.pending(), 0);
});

test("only a browser that can picture a tab lists `capture`", () => {
  const base = { tabs: { query() {} }, windows: {}, runtime: {} };
  assert.equal(canPreview(base), false);
  assert.ok(!opsFor(base).includes("capture"));
  const can = { ...base, tabs: { ...base.tabs, captureVisibleTab() {} } };
  assert.equal(canPreview(can), true);
  assert.ok(opsFor(can).includes("capture"));
});

function ev() {
  const fns = new Set();
  return { addListener: (f) => fns.add(f), removeListener: (f) => fns.delete(f), fire: (...a) => [...fns].map((f) => f(...a)) };
}

function bridgeApi() {
  const api = fakeApi();
  api.tabs = { ...api.tabs, onCreated: ev(), onUpdated: ev(), onRemoved: ev(), onMoved: ev(), onActivated: ev(), onDetached: ev(), onAttached: ev(), onReplaced: ev() };
  api.windows = { onCreated: ev(), onRemoved: ev(), onFocusChanged: ev(), getAll: async () => [{ id: 1, focused: true, tabs: [{ id: 10, windowId: 1, active: true }] }] };
  api.runtime = { getManifest: () => ({ version: "0.8.0" }) };
  return api;
}

test("the bridge pictures a tab as it comes to the front and answers `capture`", async () => {
  const c = clock();
  const api = bridgeApi();
  const out = [];
  const b = createBridge(api, (m) => out.push(m), c.now, async () => "", async () => "", { setTimer: c.setTimer, clearTimer: c.clearTimer, small: async (u) => u });
  b.attach();
  api.tabs.onActivated.fire({ tabId: 10, windowId: 1 });
  await c.advance(SETTLE_MS);
  assert.ok(out.some((m) => m.type === "preview" && m.tabId === 10), "a picture went out");
  out.length = 0;
  await c.advance(GAP_MS);
  await b.handle({ type: "cmd", id: "c1", op: "capture", windowId: 1 });
  assert.equal(out.filter((m) => m.type === "preview").length, 1);
  assert.deepEqual(out.find((m) => m.type === "ack"), { type: "ack", id: "c1", ok: true, t: c.now(), pictured: true });
  await b.handle({ type: "cmd", id: "c2", op: "capture" });
  assert.equal(out.find((m) => m.id === "c2").ok, false, "no window, no picture");
  // A new app asks for a snapshot with icons: the pictures kept go to it.
  out.length = 0;
  await b.snapshot();
  assert.ok(out.some((m) => m.type === "preview" && m.tabId === 10));
  b.detach();
});

test("a bridge told not to picture (Safari) takes no pictures and refuses `capture`", async () => {
  const c = clock();
  const api = bridgeApi();
  const out = [];
  const b = createBridge(api, (m) => out.push(m), c.now, async () => "", async () => "", { setTimer: c.setTimer, clearTimer: c.clearTimer, pictures: false });
  b.attach();
  api.tabs.onActivated.fire({ tabId: 10, windowId: 1 });
  await c.advance(SETTLE_MS);
  assert.equal(api.shots.length, 0);
  await b.handle({ type: "cmd", id: "c1", op: "capture", windowId: 1 });
  assert.equal(out.find((m) => m.id === "c1").ok, false);
});
