// Node tests for background.js, the Chrome service worker, against a fake
// chrome API: what it sends on a native port, and in which order.
import { test } from "node:test";
import assert from "node:assert/strict";

// A chrome API where every event takes listeners and every other call
// answers with nothing, except what `over` sets.
function fakeChrome(over) {
  const listeners = [];
  const node = (path) => new Proxy(function () {}, {
    get(_, k) {
      const p = path ? `${path}.${k}` : String(k);
      if (p in over) return over[p];
      if (k === "then") return undefined;
      if (k === "addListener") return (f) => listeners.push([path, f]);
      if (k === "removeListener" || k === "hasListener") return () => false;
      return node(p);
    },
    apply: () => Promise.resolve(undefined),
  });
  return node("");
}

function fakePort() {
  const sent = [];
  const fns = [];
  return {
    sent,
    postMessage: (m) => sent.push(m),
    onMessage: { addListener: (f) => fns.push(f) },
    onDisconnect: { addListener: () => {} },
    deliver: (m) => fns.forEach((f) => f(m)),
  };
}

let loads = 0;
async function load(over) {
  globalThis.chrome = fakeChrome(over);
  await import(`../background.js?load=${++loads}`);
}

const tick = () => new Promise((r) => setTimeout(r, 0));

// Flow B in docs/acceptance.md (a second profile): the first time a copy
// runs, its id is still being written to storage when the host starts, and
// a running betterlink connects to the host at once and asks for a
// snapshot. The copy answered that snapshot before its hello, so the app
// held the profile's tabs under no id (CI run 50369811102).
test("the hello, with the copy's id, is the first message on a port, even when the host asks for a snapshot first", async () => {
  const port = fakePort();
  let stored;
  const storage = new Promise((r) => { stored = r; });
  await load({
    "storage.local.get": () => storage,
    "storage.local.set": async () => {},
    "runtime.connectNative": () => port,
    "runtime.getManifest": () => ({ version: "9.9.9" }),
    "runtime.getURL": (p) => "chrome-extension://x/" + p,
    "windows.getAll": async () => [{ id: 1, focused: true, incognito: false, type: "normal", tabs: [{ id: 10, windowId: 1, index: 0, url: "https://a.test/", title: "A" }] }],
  });
  // The host asks for a snapshot before the id is read.
  port.deliver({ type: "cmd", id: "host-4", op: "snapshot", t: 0 });
  for (let i = 0; i < 5; i++) await tick();
  stored({ betterlinkInstance: "betterlink-instance-abc" });
  for (let i = 0; i < 20; i++) await tick();
  port.deliver({ type: "cmd", id: "host-5", op: "snapshot", t: 0 });
  for (let i = 0; i < 20; i++) await tick();
  assert.ok(port.sent.length > 1, "it sent its hello and tabs: " + JSON.stringify(port.sent.map((m) => m.type)));
  assert.equal(port.sent[0].type, "hello", "first message: " + JSON.stringify(port.sent.map((m) => m.type)));
  assert.equal(port.sent[0].instance, "betterlink-instance-abc");
  assert.ok(port.sent.some((m) => m.type === "snapshot"), "and its tabs");
});

// Flow R in docs/acceptance.md (no helper to connect to): each try to connect
// read every window and icon first, for a host that wasn't there.
test("the windows are read once the host answers, not for a host that isn't there", async () => {
  const port = fakePort();
  let reads = 0;
  await load({
    "storage.local.get": async () => ({ betterlinkInstance: "betterlink-instance-abc" }),
    "runtime.connectNative": () => port,
    "runtime.getManifest": () => ({ version: "9.9.9" }),
    "runtime.getURL": (p) => "chrome-extension://x/" + p,
    "windows.getAll": async () => { reads++; return [{ id: 1, focused: true, incognito: false, type: "normal", tabs: [] }]; },
  });
  for (let i = 0; i < 20; i++) await tick();
  assert.deepEqual(port.sent.map((m) => m.type), ["hello"]);
  assert.equal(reads, 0, "no one is there to read them for");
  port.deliver({ type: "host", browser: "Google Chrome" });
  for (let i = 0; i < 20; i++) await tick();
  assert.deepEqual(port.sent.map((m) => m.type), ["hello", "snapshot"]);
  port.deliver({ type: "cmd", id: "x", op: "nothing", t: 0 });
  for (let i = 0; i < 20; i++) await tick();
  assert.equal(port.sent.filter((m) => m.type === "snapshot").length, 1, "only its first message asks");
});
