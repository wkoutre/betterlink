// Node tests for bridge.js against a fake chrome API. Run: node --test extension/tests
import { test } from "node:test";
import assert from "node:assert/strict";
import { createBridge, GROUP_OPS, OPS, opsFor, serializeTab } from "../bridge.js";

function ev() {
  const fns = new Set();
  return { addListener: (f) => fns.add(f), removeListener: (f) => fns.delete(f), fire: (...a) => [...fns].map((f) => f(...a)), size: () => fns.size };
}

// A chrome.windows event as Chrome delivers it: only for the window types the
// listener's filter names, by default ['normal', 'popup'] (an app window's
// events reach no listener added without a filter). `typeOf` tells the type
// from the event's first argument; undefined (no window) always goes through.
function winEv(typeOf) {
  const fns = new Map();
  return {
    addListener: (f, filters) => fns.set(f, (filters && filters.windowTypes) || ["normal", "popup"]),
    removeListener: (f) => fns.delete(f),
    fire: (...a) => {
      const type = typeOf(a[0]);
      return [...fns].filter(([, types]) => type === undefined || types.includes(type)).map(([f]) => f(...a));
    },
    size: () => fns.size,
  };
}

function fakeChrome() {
  const windows = [{ id: 1, focused: true, incognito: false, tabs: [{ id: 10, windowId: 1, index: 0, title: "A", url: "https://a.test/", active: true }] }];
  const calls = [];
  // Every window there is, by id: the ones getAll lists and the ones opened since.
  const open = new Map();
  const find = (id) => open.get(id) || windows.find((w) => w.id === id);
  const typeOfId = (id) => (id === -1 ? undefined : (find(id) || {}).type || "normal");
  const c = {
    calls,
    tabs: {
      onCreated: ev(), onUpdated: ev(), onRemoved: ev(), onMoved: ev(), onActivated: ev(),
      onDetached: ev(), onAttached: ev(), onReplaced: ev(),
      create: async (o) => { calls.push(["tabs.create", o]); return { id: 99, windowId: o.windowId, index: 1 }; },
      remove: async (id) => { calls.push(["tabs.remove", id]); },
      update: async (id, o) => { calls.push(["tabs.update", id, o]); return { id, windowId: 1 }; },
      move: async (id, o) => { calls.push(["tabs.move", id, o]); },
      duplicate: async (id) => { calls.push(["tabs.duplicate", id]); return { id: 77, windowId: 1, index: 1 }; },
      reload: async (id) => { calls.push(["tabs.reload", id]); },
      get: async (id) => ({ id, windowId: 1, index: 0, title: "R", url: "https://r.test/" }),
    },
    windows: {
      onCreated: winEv((w) => { open.set(w.id, w); return w.type || "normal"; }), onRemoved: winEv(typeOfId), onFocusChanged: winEv(typeOfId),
      getAll: async () => windows,
      // As Chrome: a window whose type the options don't name is not found.
      get: async (id, o) => {
        calls.push(["windows.get", id, o]);
        const w = find(id);
        if (!w || !((o && o.windowTypes) || ["normal", "popup"]).includes(w.type || "normal")) throw new Error("No window with id: " + id);
        return w;
      },
      opened: (w) => open.set(w.id, w),
      getLastFocused: async () => windows[0],
      update: async (id, o) => { calls.push(["windows.update", id, o]); },
      create: async (o) => { calls.push(["windows.create", o]); return { id: 5, tabs: [{ id: 55, windowId: 5, index: 0 }] }; },
    },
    runtime: {
      getManifest: () => ({ version: "0.3.0" }),
      reload: () => { calls.push(["runtime.reload"]); },
    },
  };
  return c;
}

function setup() {
  const chrome = fakeChrome();
  const out = [];
  const b = createBridge(chrome, (m) => out.push(m), () => 1234);
  b.attach();
  return { chrome, out, b };
}

test("every tab and window event is pushed the moment it fires, in sequence", () => {
  const { chrome, out } = setup();
  chrome.tabs.onCreated.fire({ id: 11, windowId: 1, index: 1, title: "", pendingUrl: "https://b.test/" });
  chrome.tabs.onMoved.fire(11, { windowId: 1, fromIndex: 1, toIndex: 0 });
  chrome.tabs.onActivated.fire({ tabId: 11, windowId: 1 });
  chrome.tabs.onRemoved.fire(11, { windowId: 1, isWindowClosing: false });
  chrome.windows.onFocusChanged.fire(-1);
  assert.deepEqual(out.map((m) => m.kind), ["tabCreated", "tabMoved", "tabActivated", "tabRemoved", "windowFocused"]);
  assert.deepEqual(out.map((m) => m.seq), [1, 2, 3, 4, 5]);
  assert.equal(out[0].tab.url, "https://b.test/", "pendingUrl is used before the page commits");
  assert.equal(out[0].t, 1234);
  assert.deepEqual(out[1], { type: "event", kind: "tabMoved", seq: 2, t: 1234, tabId: 11, windowId: 1, fromIndex: 1, toIndex: 0 });
});

test("an update that changes nothing the app sees is not sent", async () => {
  const { chrome, out, b } = setup();
  const tab = { id: 10, windowId: 1, index: 0, title: "A", url: "https://a.test/" };
  chrome.tabs.onUpdated.fire(10, { title: "A" }, tab);
  chrome.tabs.onUpdated.fire(10, { frozen: true }, tab);
  chrome.tabs.onUpdated.fire(10, { title: "A" }, tab);
  const updates = () => out.filter((m) => m.kind === "tabUpdated");
  assert.equal(updates().length, 1);
  chrome.tabs.onUpdated.fire(10, { title: "B" }, { ...tab, title: "B" });
  assert.deepEqual(updates().map((m) => m.seq), [1, 2], "no gap in the sequence");
  // A reconnecting app starts from a snapshot: everything may be said again.
  await b.snapshot();
  chrome.tabs.onUpdated.fire(10, { title: "B" }, { ...tab, title: "B" });
  assert.equal(updates().length, 3);
});

test("attach/detach moves tabs between windows with positions", () => {
  const { chrome, out } = setup();
  chrome.tabs.onDetached.fire(10, { oldWindowId: 1, oldPosition: 0 });
  chrome.tabs.onAttached.fire(10, { newWindowId: 2, newPosition: 3 });
  assert.equal(out[0].windowId, 1);
  assert.equal(out[1].windowId, 2);
  assert.equal(out[1].toIndex, 3);
});

test("snapshot carries every window and tab", async () => {
  const { out, b } = setup();
  await b.snapshot();
  assert.equal(out[0].type, "snapshot");
  assert.equal(out[0].windows[0].tabs[0].url, "https://a.test/");
});

test("open command creates a tab in the focused window and acks", async () => {
  const { chrome, out, b } = setup();
  await b.handle({ type: "cmd", id: "c1", op: "open", url: "https://new.test/" });
  assert.deepEqual(chrome.calls[0], ["tabs.create", { url: "https://new.test/", windowId: 1, active: true }]);
  // The ack names the tab it made, so the app can tie it to what asked for it.
  assert.deepEqual(out.at(-1), { type: "ack", id: "c1", ok: true, t: 1234, tabId: 99 });
});

test("open with no browser window makes one and still names the tab", async () => {
  const { chrome, out, b } = setup();
  chrome.windows.getLastFocused = async () => { throw new Error("no window"); };
  await b.handle({ type: "cmd", id: "c1b", op: "open", url: "https://new.test/" });
  assert.deepEqual(chrome.calls[0], ["windows.create", { url: "https://new.test/", focused: true }]);
  assert.equal(out.at(-1).tabId, 55);
});

test("open refuses javascript: and data: URLs", async () => {
  const { chrome, out, b } = setup();
  await b.handle({ type: "cmd", id: "c2", op: "open", url: "javascript:alert(1)" });
  assert.equal(chrome.calls.length, 0);
  assert.equal(out.at(-1).ok, false);
});

test("close and activate drive the real tab API", async () => {
  const { chrome, b } = setup();
  await b.handle({ type: "cmd", id: "c3", op: "close", tabId: 10 });
  await b.handle({ type: "cmd", id: "c4", op: "activate", tabId: 10 });
  assert.deepEqual(chrome.calls.map((c) => c[0]), ["tabs.remove", "tabs.update", "windows.update"]);
});

test("unknown ops ack with an error instead of throwing", async () => {
  const { out, b } = setup();
  await b.handle({ type: "cmd", id: "c5", op: "nuke" });
  assert.match(out.at(-1).error, /unknown op/);
});

test("detach removes every listener", () => {
  const { chrome, b } = setup();
  b.detach();
  assert.equal(chrome.tabs.onCreated.size(), 0);
  assert.equal(chrome.windows.onFocusChanged.size(), 0);
});

test("a loaded page's cached icon follows as its own event, once per page", async () => {
  const chrome = fakeChrome();
  const out = [];
  const asked = [];
  const b = createBridge(chrome, (m) => out.push(m), () => 1, async (page) => { asked.push(page); return "data:image/png;base64,AAAA"; });
  b.attach();
  const tab = { id: 10, windowId: 1, index: 0, url: "https://a.test/", status: "complete" };
  chrome.tabs.onUpdated.fire(10, { status: "complete" }, tab);
  chrome.tabs.onUpdated.fire(10, { title: "A" }, tab); // no icon change: no second lookup
  chrome.tabs.onUpdated.fire(10, { status: "complete" }, tab); // same page and icon: already sent
  await new Promise((r) => setTimeout(r, 0));
  assert.deepEqual(asked, ["https://a.test/"]);
  const icon = out.find((m) => m.kind === "tabFavicon");
  assert.deepEqual([icon.tabId, icon.favicon], [10, "data:image/png;base64,AAAA"]);
});

test("a page that swaps its icon at the same address has the new one looked up, and an older answer never wins", async () => {
  const chrome = fakeChrome();
  const out = [];
  const answers = [];
  const b = createBridge(chrome, (m) => out.push(m), () => 1, () => new Promise((r) => answers.push(r)));
  b.attach();
  const tab = { id: 10, windowId: 1, index: 0, url: "https://a.test/", status: "complete", favIconUrl: "https://a.test/i.png" };
  chrome.tabs.onUpdated.fire(10, { status: "complete" }, tab);
  chrome.tabs.onUpdated.fire(10, { favIconUrl: "https://a.test/unread.png" }, { ...tab, favIconUrl: "https://a.test/unread.png" });
  assert.equal(answers.length, 2);
  answers[1]("data:image/png;base64,NEW=");
  await new Promise((r) => setTimeout(r, 0));
  answers[0]("data:image/png;base64,OLD=");
  await new Promise((r) => setTimeout(r, 0));
  assert.deepEqual(out.filter((m) => m.kind === "tabFavicon").map((m) => m.favicon), ["data:image/png;base64,NEW="]);
});

test("an icon the page drew itself goes with the tab, and the browser's saved one never replaces it", async () => {
  const chrome = fakeChrome();
  const out = [];
  let asked = 0;
  const b = createBridge(chrome, (m) => out.push(m), () => 0, async () => { asked++; return "data:image/png;base64,OLD="; });
  b.attach();
  const tab = { id: 10, windowId: 1, index: 0, url: "https://chat.example/", favIconUrl: "data:image/png;base64,DRAWN" };
  chrome.tabs.onUpdated.fire(10, { favIconUrl: tab.favIconUrl }, tab);
  await new Promise((r) => setTimeout(r, 0));
  assert.equal(asked, 0);
  assert.deepEqual(out.filter((m) => m.kind === "tabFavicon"), []);
  // A drawing the app can't show is still asked for.
  chrome.tabs.onUpdated.fire(10, { favIconUrl: "x" }, { ...tab, favIconUrl: "data:image/svg+xml,%3Csvg/%3E" });
  await new Promise((r) => setTimeout(r, 0));
  assert.equal(asked, 1);
});

test("pages without a web URL never ask for an icon", async () => {
  const chrome = fakeChrome();
  const asked = [];
  const b = createBridge(chrome, () => {}, () => 1, async (p) => { asked.push(p); return "x"; });
  b.attach();
  chrome.tabs.onUpdated.fire(5, { status: "complete" }, { id: 5, windowId: 1, url: "chrome://settings/" });
  await new Promise((r) => setTimeout(r, 0));
  assert.deepEqual(asked, []);
});

test("window frames ride along in the snapshot and on every move, for profile matching", async () => {
  const chrome = fakeChrome();
  chrome.windows.onBoundsChanged = ev();
  const all = await chrome.windows.getAll();
  Object.assign(all[0], { left: 0, top: 31, width: 748, height: 1259 });
  const out = [];
  const b = createBridge(chrome, (m) => out.push(m), () => 1234);
  b.attach();
  await b.snapshot();
  const snap = out.find((m) => m.type === "snapshot");
  assert.deepEqual([snap.windows[0].left, snap.windows[0].top, snap.windows[0].width, snap.windows[0].height], [0, 31, 748, 1259]);
  chrome.windows.onBoundsChanged.fire({ id: 1, left: 1028, top: 31, width: 748, height: 1259 });
  const moved = out.find((m) => m.kind === "windowBounds");
  assert.equal(moved.windowId, 1);
  assert.equal(moved.left, 1028);
});

test("each window's type rides along in the snapshot and when a window opens", async () => {
  const chrome = fakeChrome();
  const all = await chrome.windows.getAll();
  all[0].type = "normal";
  all.push({ id: 2, type: "popup", focused: false, incognito: false, tabs: [] });
  const out = [];
  const b = createBridge(chrome, (m) => out.push(m), () => 1234);
  b.attach();
  await b.snapshot();
  assert.deepEqual(out[0].windows.map((w) => w.windowType), ["normal", "popup"]);
  chrome.windows.onCreated.fire({ id: 3, type: "popup", focused: true, incognito: false });
  const opened = out.find((m) => m.kind === "windowCreated");
  // The message's own `type` is taken: the window's goes as `windowType`.
  assert.equal(opened.type, "event");
  assert.equal(opened.windowType, "popup");
});

test("an app window's opening, focus and closing reach the app, as the snapshot's windows do", async () => {
  const { chrome, out, b } = setup();
  await b.snapshot();
  out.length = 0;
  // Chrome sends these only to a listener whose filter names "app".
  chrome.windows.onCreated.fire({ id: 3, type: "app", focused: true, incognito: false });
  chrome.windows.onFocusChanged.fire(3);
  chrome.windows.onRemoved.fire(3);
  assert.deepEqual(out.map((m) => [m.kind, m.windowId]), [["windowCreated", 3], ["windowFocused", 3], ["windowRemoved", 3]]);
  assert.equal(out[0].windowType, "app");
});

test("a tab of a window the app was never sent brings the window's type right behind it", async () => {
  const { chrome, out, b } = setup();
  // Before the first snapshot nothing is asked: the snapshot will say.
  chrome.tabs.onCreated.fire({ id: 70, windowId: 7, index: 0 });
  await new Promise((r) => setTimeout(r, 0));
  assert.deepEqual(chrome.calls, []);
  await b.snapshot();
  out.length = 0;
  // A window whose own event never came (a DevTools window has none).
  chrome.windows.opened({ id: 7, type: "devtools", focused: false, incognito: false, left: 5, top: 6, width: 700, height: 500 });
  chrome.tabs.onCreated.fire({ id: 71, windowId: 7, index: 1 });
  chrome.tabs.onAttached.fire(72, { newWindowId: 7, newPosition: 2 });
  await new Promise((r) => setTimeout(r, 0));
  assert.deepEqual(out.map((m) => m.kind), ["tabCreated", "tabAttached", "windowCreated"], "the tab goes at once, the window once");
  assert.deepEqual([out[2].windowId, out[2].windowType, out[2].left], [7, "devtools", 5]);
  assert.deepEqual(out.map((m) => m.seq), [3, 4, 5], "no gap in the sequence");
  // A window the snapshot or its own event named is not asked about.
  chrome.tabs.onCreated.fire({ id: 11, windowId: 1, index: 1 });
  chrome.windows.onCreated.fire({ id: 8, type: "popup", focused: true, incognito: false });
  chrome.tabs.onCreated.fire({ id: 80, windowId: 8, index: 0 });
  await new Promise((r) => setTimeout(r, 0));
  assert.deepEqual(chrome.calls.filter((c) => c[0] === "windows.get").map((c) => c[1]), [7]);
  // A window that is gone by the time the tab says so: nothing is sent for it.
  chrome.tabs.onCreated.fire({ id: 90, windowId: 9, index: 0 });
  await new Promise((r) => setTimeout(r, 0));
  assert.equal(out.filter((m) => m.kind === "windowCreated" && m.windowId === 9).length, 0);
});

test("a window sent because a tab named it is reported gone too, whatever its type", async () => {
  const { chrome, out, b } = setup();
  await b.snapshot();
  chrome.windows.opened({ id: 7, type: "devtools", focused: false, incognito: false, left: 5, top: 6, width: 700, height: 500 });
  chrome.tabs.onCreated.fire({ id: 71, windowId: 7, index: 0 });
  await new Promise((r) => setTimeout(r, 0));
  out.length = 0;
  chrome.windows.onRemoved.fire(7);
  assert.deepEqual(out.map((m) => [m.kind, m.windowId]), [["windowRemoved", 7]]);
});

test("move, mute, duplicate, reload and newWindow drive the real tab API", async () => {
  const { chrome, out, b } = setup();
  await b.handle({ type: "cmd", id: "m1", op: "move", tabId: 10, index: 3 });
  await b.handle({ type: "cmd", id: "m2", op: "move", tabId: 10, index: 0, windowId: 2 });
  await b.handle({ type: "cmd", id: "m3", op: "mute", tabId: 10, muted: true });
  await b.handle({ type: "cmd", id: "m4", op: "mute", tabId: 10, muted: false });
  await b.handle({ type: "cmd", id: "m5", op: "duplicate", tabId: 10 });
  await b.handle({ type: "cmd", id: "m6", op: "reload", tabId: 10 });
  await b.handle({ type: "cmd", id: "m7", op: "newWindow", tabId: 10 });
  assert.deepEqual(chrome.calls, [
    ["tabs.move", 10, { index: 3 }],
    ["tabs.move", 10, { index: 0, windowId: 2 }],
    ["tabs.update", 10, { muted: true }],
    ["tabs.update", 10, { muted: false }],
    ["tabs.duplicate", 10],
    ["tabs.reload", 10],
    ["windows.create", { tabId: 10, focused: true }],
  ]);
  assert.ok(out.every((m) => m.type === "ack" && m.ok), "every command acks ok");
  assert.equal(out[4].tabId, 77, "duplicate names the copy");
});

test("closeMany closes the listed tabs in one call, and nothing for an empty list", async () => {
  const { chrome, out, b } = setup();
  await b.handle({ type: "cmd", id: "x1", op: "closeMany", tabIds: [10, 11, "12", null] });
  await b.handle({ type: "cmd", id: "x2", op: "closeMany", tabIds: [] });
  assert.deepEqual(chrome.calls, [["tabs.remove", [10, 11]]]);
  assert.equal(out.at(-1).ok, true);
});

test("navigate sends a tab to a web address and shows it, and refuses javascript:", async () => {
  const { chrome, out, b } = setup();
  await b.handle({ type: "cmd", id: "n1", op: "navigate", tabId: 10, url: "https://home.test/" });
  assert.deepEqual(chrome.calls, [
    ["tabs.update", 10, { url: "https://home.test/", active: true }],
    ["windows.update", 1, { focused: true }],
  ]);
  await b.handle({ type: "cmd", id: "n2", op: "navigate", tabId: 10, url: "javascript:alert(1)" });
  assert.equal(chrome.calls.length, 2);
  assert.match(out.at(-1).error, /refused url/);
  await b.handle({ type: "cmd", id: "n3", op: "navigate", tabId: 10, url: "https://quiet.test/", focus: false });
  assert.deepEqual(chrome.calls.at(-1), ["tabs.update", 10, { url: "https://quiet.test/" }]);
});

test("a tab command without a tab id acks an error and calls nothing", async () => {
  const { chrome, out, b } = setup();
  for (const op of ["close", "activate", "move", "mute", "duplicate", "reload", "navigate", "newWindow"]) {
    await b.handle({ type: "cmd", id: op, op, index: 0, url: "https://a.test/" });
    assert.equal(out.at(-1).ok, false, op);
  }
  assert.equal(chrome.calls.length, 0);
});

test("move without an index is refused", async () => {
  const { chrome, out, b } = setup();
  await b.handle({ type: "cmd", id: "mv", op: "move", tabId: 10 });
  assert.match(out.at(-1).error, /no index/);
  assert.equal(chrome.calls.length, 0);
});

test("a tab says whether it is muted", () => {
  assert.equal(serializeTab({ id: 1, windowId: 1, index: 0, mutedInfo: { muted: true } }).muted, true);
  assert.equal(serializeTab({ id: 1, windowId: 1, index: 0 }).muted, false);
});

test("the hello's op list is exactly what run() handles", async () => {
  const { out, b } = setup();
  for (const op of OPS) {
    await b.handle({ type: "cmd", id: op, op, tabId: 10, index: 0, url: "https://a.test/", tabIds: [10] });
    assert.ok(!/unknown op/.test(out.at(-1).error || ""), op + " is handled");
  }
});

// reloadSelf: the app has put newer files where this copy was loaded from.
function reloadSetup(diskVersion) {
  const chrome = fakeChrome();
  const out = [];
  const b = createBridge(chrome, (m) => out.push(m), () => 1234, async () => "", diskVersion);
  return { chrome, out, b };
}

test("reloadSelf reloads into the files on disk when they are another version, after acking", async () => {
  const { chrome, out, b } = reloadSetup(async () => "0.3.1");
  let ackedFirst = false;
  chrome.runtime.reload = () => { ackedFirst = out.some((m) => m.type === "ack" && m.id === "r1" && m.ok); chrome.calls.push(["runtime.reload"]); };
  await b.handle({ type: "cmd", id: "r1", op: "reloadSelf" });
  assert.deepEqual(chrome.calls, [["runtime.reload"]]);
  assert.ok(ackedFirst, "the ack goes out before the extension restarts");
});

test("reloadSelf does nothing when the files on disk are the version already running", async () => {
  // A copy loaded from somewhere the app doesn't manage, or the store's copy.
  const { chrome, out, b } = reloadSetup(async () => "0.3.0");
  await b.handle({ type: "cmd", id: "r2", op: "reloadSelf" });
  assert.deepEqual(chrome.calls, []);
  assert.equal(out.at(-1).ok, false);
  assert.match(out.at(-1).error, /nothing newer on disk/);
});

test("reloadSelf does nothing when the files on disk can't be read", async () => {
  for (const diskVersion of [async () => { throw new Error("gone"); }, async () => "", async () => null, undefined]) {
    const { chrome, out, b } = reloadSetup(diskVersion);
    await b.handle({ type: "cmd", id: "r3", op: "reloadSelf" });
    assert.deepEqual(chrome.calls, []);
    assert.equal(out.at(-1).ok, false);
  }
});

// getAll answers only when the test says, so events can fire while it reads.
function slowGetAll(chrome) {
  const real = chrome.windows.getAll;
  const reads = [];
  chrome.windows.getAll = () => new Promise((r) => reads.push(() => r(real())));
  const started = async () => { while (!reads.length) await new Promise((r) => setTimeout(r, 0)); };
  return { reads, started, next: async () => { await started(); reads.shift()(); } };
}

test("an event that fires while a snapshot is being read goes out right behind it, numbered after it (#49)", async () => {
  const { chrome, out, b } = setup();
  const slow = slowGetAll(chrome);
  const pending = b.snapshot();
  chrome.tabs.onActivated.fire({ tabId: 10, windowId: 1 });
  chrome.tabs.onUpdated.fire(10, { title: "A2" }, { id: 10, windowId: 1, index: 0, title: "A2", url: "https://a.test/" });
  assert.equal(out.length, 0, "nothing goes out before the snapshot");
  await slow.next();
  await pending;
  assert.equal(slow.reads.length, 0, "read once: nothing put a tab at an index");
  assert.deepEqual(out.slice(0, 3).map((m) => m.type + ":" + (m.kind || "")), ["snapshot:", "event:tabActivated", "event:tabUpdated"]);
  assert.deepEqual(out.slice(0, 3).map((m) => m.seq), [1, 2, 3], "consecutive after the snapshot, so the app applies them");
  chrome.tabs.onRemoved.fire(10, { windowId: 1, isWindowClosing: false });
  assert.equal(out.at(-1).kind, "tabRemoved", "once it is out, events go at once again");
});

test("a tab put at an index during the reading has the snapshot read again, not the event played over it", async () => {
  const { chrome, out, b } = setup();
  const slow = slowGetAll(chrome);
  const pending = b.snapshot();
  chrome.tabs.onCreated.fire({ id: 12, windowId: 1, index: 1, title: "", url: "https://c.test/" });
  chrome.tabs.onActivated.fire({ tabId: 12, windowId: 1 });
  await slow.next(); // the first reading: a tab moved under it
  await slow.next(); // the second shows it
  await pending;
  assert.deepEqual(out.map((m) => m.type + ":" + (m.kind || "")), ["snapshot:", "event:tabActivated"],
    "the creation is in the second reading; the activation still follows");
  assert.deepEqual(out.map((m) => m.seq), [1, 2]);
});

test("tabs that keep moving under the snapshot stop the readings at three, the moves follow it, and another snapshot settles the order", async () => {
  const { chrome, out, b } = setup();
  const slow = slowGetAll(chrome);
  const pending = b.snapshot();
  for (let i = 0; i < 3; i++) {
    await slow.started();
    chrome.tabs.onMoved.fire(10, { windowId: 1, fromIndex: 0, toIndex: i });
    await slow.next();
  }
  await pending;
  assert.deepEqual(out.map((m) => m.type + ":" + (m.kind || "")), ["snapshot:", "event:tabMoved"], "only the move during the last reading");
  assert.equal(out[1].toIndex, 2);
  await slow.next();
  await new Promise((r) => setTimeout(r, 0));
  assert.deepEqual(out.slice(2).map((m) => m.type), ["snapshot"]);
  assert.equal(slow.reads.length, 0, "quiet again: no more readings");
});

// At a connect the copy takes a snapshot and the app, joining, asks for one.
test("two snapshots asked for at once are one reading, and the tab that moved meanwhile is in it", async () => {
  const { chrome, out, b } = setup();
  const slow = slowGetAll(chrome);
  const own = b.snapshot();
  await slow.started();
  const asked = b.handle({ type: "cmd", id: "s1", op: "snapshot" });
  await new Promise((r) => setTimeout(r, 0));
  assert.equal(slow.reads.length, 1, "the second waits for the same reading");
  chrome.tabs.onCreated.fire({ id: 12, windowId: 1, index: 1, title: "", url: "https://c.test/" });
  await slow.next();
  await slow.next();
  await Promise.all([own, asked]);
  assert.deepEqual(out.map((m) => m.type), ["snapshot", "ack"]);
  assert.equal(out[1].ok, true);
});

test("a snapshot asked for with icons gets them from a reading that began without", async () => {
  const chrome = fakeChrome();
  const out = [];
  let icons = 0;
  const b = createBridge(chrome, (m) => out.push(m), () => 1, async () => { icons++; return "data:image/png;base64,AA=="; });
  await b.snapshot();
  await new Promise((r) => setTimeout(r, 0));
  icons = 0;
  await Promise.all([b.snapshot({ icons: false }), b.snapshot()]);
  await new Promise((r) => setTimeout(r, 0));
  assert.ok(icons > 0);
});

test("a snapshot asked for after the browser went quiet asks it again, and the first answer is used", async () => {
  const { out, b, answer, elapse, real } = stuckSetup("windows.getAll");
  const first = b.snapshot();
  await new Promise((r) => setImmediate(r));
  const never = answer["windows.getAll"];
  elapse(5000);
  const second = b.snapshot();
  await new Promise((r) => setImmediate(r));
  assert.notEqual(answer["windows.getAll"], never, "asked again");
  answer["windows.getAll"](await real.getAll());
  await Promise.all([first, second]);
  never(await real.getAll());
  await new Promise((r) => setImmediate(r));
  assert.equal(out.filter((m) => m.type === "snapshot").length, 1, "the late answer changes nothing");
});

test("a highlight of no tab at all (Zen showing another workspace) sends the list again", async () => {
  const chrome = fakeChrome();
  chrome.tabs.onHighlighted = ev();
  const out = [];
  const b = createBridge(chrome, (m) => out.push(m), () => 1);
  b.attach();
  await b.snapshot();
  chrome.tabs.onHighlighted.fire({ windowId: 1, tabIds: [10] });
  await new Promise((r) => setTimeout(r, 0));
  assert.equal(out.length, 1);
  chrome.tabs.onHighlighted.fire({ windowId: 1, tabIds: [] });
  await new Promise((r) => setTimeout(r, 0));
  assert.deepEqual(out.map((m) => m.type), ["snapshot", "snapshot"]);
});

test("a window Zen opens is followed by the list; another browser's isn't", async () => {
  for (const [name, want] of [["Zen", ["event", "snapshot"]], ["Firefox", ["event"]]]) {
    const chrome = fakeChrome();
    chrome.runtime.getBrowserInfo = async () => ({ name });
    const out = [];
    const b = createBridge(chrome, (m) => out.push(m), () => 1);
    b.attach();
    await b.snapshot();
    out.length = 0;
    chrome.windows.onCreated.fire({ id: 2, type: "normal", focused: true });
    await new Promise((r) => setTimeout(r, 0));
    assert.deepEqual(out.map((m) => m.type), want, name);
  }
});

test("an ack that comes while a snapshot is read waits behind it, so the app has the tab it names", async () => {
  const { chrome, out, b } = setup();
  const slow = slowGetAll(chrome);
  const pending = b.snapshot();
  await b.handle({ type: "cmd", id: "c9", op: "close", tabId: 10 });
  assert.equal(out.length, 0);
  await slow.next();
  await pending;
  assert.deepEqual(out.map((m) => m.type), ["snapshot", "ack"]);
});

test("a snapshot that fails still lets the events it held go out", async () => {
  const { chrome, out, b } = setup();
  chrome.windows.getAll = async () => { throw new Error("busy"); };
  const pending = b.snapshot();
  chrome.tabs.onActivated.fire({ tabId: 10, windowId: 1 });
  await assert.rejects(pending);
  assert.deepEqual(out.map((m) => m.kind), ["tabActivated"]);
});

test("a check without icons sends the list and only icons not sent yet", async () => {
  const chrome = fakeChrome();
  const out = [];
  const asked = [];
  const b = createBridge(chrome, (m) => out.push(m), () => 1, async (page) => { asked.push(page); return "data:image/png;base64,AA=="; });
  // The first list brings every icon.
  await b.handle({ type: "cmd", id: "s1", op: "snapshot" });
  await new Promise((r) => setTimeout(r, 0));
  assert.deepEqual(asked, ["https://a.test/"]);
  out.length = 0;
  // A check asks for none it already sent.
  await b.handle({ type: "cmd", id: "r1", op: "snapshot", icons: false });
  await new Promise((r) => setTimeout(r, 0));
  assert.deepEqual(out.map((m) => m.type), ["snapshot", "ack"]);
  assert.deepEqual(asked, ["https://a.test/"]);
  // A plain snapshot (a connect, a gap) brings every icon again.
  await b.handle({ type: "cmd", id: "s2", op: "snapshot" });
  await new Promise((r) => setTimeout(r, 0));
  assert.deepEqual(asked, ["https://a.test/", "https://a.test/"]);
});

// Tab groups (0.4): chrome.tabGroups, where the browser has it.
function groupChrome() {
  const chrome = fakeChrome();
  chrome.windows.getAll = async () => [{ id: 1, focused: true, incognito: false, tabs: [
    { id: 10, windowId: 1, index: 0, title: "A", url: "https://a.test/", active: true, groupId: 7 },
    { id: 11, windowId: 1, index: 1, title: "B", url: "https://b.test/", groupId: -1 },
  ] }];
  chrome.tabs.group = async (o) => { chrome.calls.push(["tabs.group", o]); return o.groupId ?? 8; };
  chrome.tabs.ungroup = async (ids) => { chrome.calls.push(["tabs.ungroup", ids]); };
  chrome.tabGroups = {
    onCreated: ev(), onUpdated: ev(), onRemoved: ev(), onMoved: ev(),
    query: async () => [{ id: 7, windowId: 1, title: "Work", color: "blue", collapsed: false }],
    update: async (id, o) => { chrome.calls.push(["tabGroups.update", id, o]); },
  };
  return chrome;
}

function groupSetup() {
  const chrome = groupChrome();
  const out = [];
  const b = createBridge(chrome, (m) => out.push(m), () => 1234);
  b.attach();
  return { chrome, out, b };
}

test("the snapshot carries each tab's group and the windows' groups", async () => {
  const { out, b } = groupSetup();
  await b.snapshot();
  assert.deepEqual(out[0].windows[0].tabs.map((t) => t.groupId), [7, -1]);
  assert.deepEqual(out[0].groups, [{ id: 7, windowId: 1, title: "Work", color: "blue", collapsed: false }]);
});

test("a browser without tab groups sends none and offers no group commands", async () => {
  const { out, b } = setup();
  await b.snapshot();
  assert.deepEqual(out[0].groups, []);
  assert.equal(serializeTab({ id: 1, windowId: 1, index: 0 }).groupId, -1);
  assert.deepEqual(opsFor(fakeChrome()), [...OPS, "act"]);
  assert.deepEqual(opsFor(groupChrome()), [...OPS, ...GROUP_OPS, "act"]);
  assert.deepEqual(opsFor({ tabs: {}, windows: {} }), OPS);
});

test("a group made, changed or gone is an event; a tab joining one is a tab update", () => {
  const { chrome, out } = groupSetup();
  chrome.tabGroups.onCreated.fire({ id: 9, windowId: 1, color: "red", collapsed: false });
  chrome.tabGroups.onUpdated.fire({ id: 9, windowId: 1, title: "Read", color: "red", collapsed: true });
  chrome.tabGroups.onRemoved.fire({ id: 9, windowId: 1 });
  chrome.tabs.onUpdated.fire(11, { groupId: 9 }, { id: 11, windowId: 1, index: 1, title: "B", url: "https://b.test/", groupId: 9 });
  assert.deepEqual(out.map((m) => m.kind), ["groupUpdated", "groupUpdated", "groupRemoved", "tabUpdated"]);
  assert.deepEqual(out[0].group, { id: 9, windowId: 1, title: "", color: "red", collapsed: false });
  assert.equal(out[1].group.collapsed, true);
  assert.equal(out[2].groupId, 9);
  assert.equal(out[3].tab.groupId, 9);
});

test("group puts tabs in a new group with a title and color, and names it in the ack", async () => {
  const { chrome, out, b } = groupSetup();
  await b.handle({ type: "cmd", id: "g1", op: "group", tabIds: [10, 11], title: "Trip", color: "green" });
  assert.deepEqual(chrome.calls, [["tabs.group", { tabIds: [10, 11] }], ["tabGroups.update", 8, { title: "Trip", color: "green" }]]);
  assert.deepEqual(out.at(-1), { type: "ack", id: "g1", ok: true, t: 1234, groupId: 8 });
});

test("group adds tabs to a group that exists, leaving its name alone", async () => {
  const { chrome, out, b } = groupSetup();
  await b.handle({ type: "cmd", id: "g2", op: "group", tabIds: [11], groupId: 7 });
  assert.deepEqual(chrome.calls, [["tabs.group", { tabIds: [11], groupId: 7 }]]);
  assert.equal(out.at(-1).groupId, 7);
});

test("ungroup and updateGroup run the browser's calls; bad ones are refused", async () => {
  const { chrome, out, b } = groupSetup();
  await b.handle({ type: "cmd", id: "u", op: "ungroup", tabIds: [10] });
  await b.handle({ type: "cmd", id: "c", op: "updateGroup", groupId: 7, collapsed: true });
  await b.handle({ type: "cmd", id: "r", op: "updateGroup", groupId: 7, title: "Renamed" });
  assert.deepEqual(chrome.calls, [["tabs.ungroup", [10]], ["tabGroups.update", 7, { collapsed: true }], ["tabGroups.update", 7, { title: "Renamed" }]]);
  await b.handle({ type: "cmd", id: "x", op: "updateGroup", groupId: 7, color: "magenta" });
  assert.match(out.at(-1).error, /unknown color/);
  await b.handle({ type: "cmd", id: "y", op: "updateGroup", groupId: 7 });
  assert.match(out.at(-1).error, /nothing to change/);
  await b.handle({ type: "cmd", id: "z", op: "group", tabIds: [] });
  assert.match(out.at(-1).error, /no tab ids/);
  assert.equal(chrome.calls.length, 3);
});

test("every group command is handled", async () => {
  const { out, b } = groupSetup();
  for (const op of GROUP_OPS) {
    await b.handle({ type: "cmd", id: op, op, tabIds: [10], groupId: 7, collapsed: false });
    assert.equal(out.at(-1).ok, true, op);
  }
});

test("setBounds moves the window's whole frame in one update, in whole points", async () => {
  const { chrome, out, b } = setup();
  await b.handle({ type: "cmd", id: "sb", op: "setBounds", windowId: 1, left: 280.4, top: 31, width: 1639.6, height: 1049 });
  assert.deepEqual(chrome.calls, [["windows.update", 1, { left: 280, top: 31, width: 1640, height: 1049 }]]);
  assert.ok(out.at(-1).ok);
});

test("setBounds without a whole frame is refused", async () => {
  const { chrome, out, b } = setup();
  await b.handle({ type: "cmd", id: "sb", op: "setBounds", windowId: 1, left: 0, top: 0, width: 800 });
  assert.match(out.at(-1).error, /no height/);
  await b.handle({ type: "cmd", id: "sb2", op: "setBounds", left: 0, top: 0, width: 800, height: 600 });
  assert.match(out.at(-1).error, /no window id/);
  assert.equal(chrome.calls.length, 0);
});

// A browser call the snapshot waits on that never answers (Dia, MAC-MINI-24's
// "Uniswap" profile: hello, then nothing, Dec 11 and Dec 16). Everything else
// waits behind the snapshot, so the copy said nothing at all.
function stuckSetup(stuck) {
  const chrome = fakeChrome();
  const answer = {};
  const real = { getAll: chrome.windows.getAll, query: async () => [] };
  chrome.tabGroups = { onCreated: ev(), onUpdated: ev(), onRemoved: ev(), query: real.query };
  const hang = (name) => () => new Promise((resolve) => { answer[name] = resolve; });
  if (stuck === "windows.getAll") chrome.windows.getAll = hang(stuck);
  if (stuck === "tabGroups.query") chrome.tabGroups.query = hang(stuck);
  const timers = [];
  const out = [];
  let clock = 1000;
  const b = createBridge(chrome, (m) => out.push(m), () => clock, async () => "", async () => "0.7.1", {
    setTimer: (fn, ms) => { const t = { fn, due: clock + ms, live: true }; timers.push(t); return t; },
    clearTimer: (t) => { if (t) t.live = false; },
  });
  b.attach();
  const elapse = (ms) => {
    clock += ms;
    for (const t of timers) if (t.live && t.due <= clock) { t.live = false; t.fn(); }
  };
  return { chrome, out, b, answer, elapse, real };
}

for (const step of ["windows.getAll"]) {
  test(`a snapshot whose ${step} never answers says so at once, and again when it answers`, async () => {
    const { chrome, out, b, answer, elapse, real } = stuckSetup(step);
    const done = b.snapshot();
    await new Promise((r) => setImmediate(r));
    chrome.tabs.onActivated.fire({ tabId: 10, windowId: 1 });
    assert.deepEqual(out, [], "held behind the snapshot, as before");
    elapse(4999);
    assert.deepEqual(out, []);
    elapse(1);
    assert.deepEqual(out, [{ type: "stalled", step, since: 1000, t: 6000 }], "ahead of what the snapshot holds");

    // Asked whether it is running: answered at once, naming the call.
    await b.handle({ type: "cmd", id: "p1", op: "ping" });
    assert.deepEqual(out.at(-1), { type: "ack", id: "p1", ok: true, t: 6000, waitingOn: [{ step, since: 1000 }] });

    elapse(60000);
    answer[step](step === "windows.getAll" ? await real.getAll() : []);
    await done;
    assert.deepEqual(out.filter((m) => m.type === "stalled").at(-1), { type: "stalled", step, since: 1000, t: 66000, answered: true });
    assert.deepEqual(out.filter((m) => m.type !== "stalled" && m.type !== "ack").map((m) => m.type), ["snapshot", "event"],
      "the snapshot, then what waited behind it");
  });
}

test("a tabGroups.query that never answers holds nothing back: the tabs go at once, the groups when listed", async () => {
  // Dia 1.61, MAC-MINI-24, profile "Uniswap": tabGroups.query never answered
  // (read live from extension 0.7.0's stalled line), and the snapshot that
  // waited for it was never sent.
  const { chrome, out, b, answer, elapse } = stuckSetup("tabGroups.query");
  await b.snapshot();
  assert.deepEqual(out.map((m) => m.type), ["snapshot"], "the tabs, without waiting for the groups");
  assert.deepEqual(out[0].groups, []);
  assert.ok(out[0].windows[0].tabs.length > 0);
  chrome.tabs.onActivated.fire({ tabId: 10, windowId: 1 });
  assert.equal(out.at(-1).kind, "tabActivated", "events go straight out");
  elapse(5000);
  assert.deepEqual(out.at(-1), { type: "stalled", step: "tabGroups.query", since: 1000, t: 6000 });

  // A second snapshot while the first listing still waits doesn't ask again,
  // and the stall keeps its first time.
  await b.snapshot();
  assert.equal(out.filter((m) => m.type === "snapshot").length, 2);
  await b.handle({ type: "cmd", id: "p3", op: "ping" });
  assert.deepEqual(out.at(-1).waitingOn, [{ step: "tabGroups.query", since: 1000 }]);

  // Listed at last: each group goes out as an event, numbered after the snapshots.
  answer["tabGroups.query"]([{ id: 7, windowId: 1, title: "Work", color: "blue", collapsed: false }]);
  await new Promise((r) => setImmediate(r));
  const g = out.filter((m) => m.kind === "groupUpdated");
  assert.deepEqual(g.map((m) => m.group), [{ id: 7, windowId: 1, title: "Work", color: "blue", collapsed: false }]);
  assert.ok(g[0].seq > out.filter((m) => m.type === "snapshot").at(-1).seq);
  // And the next snapshot carries it.
  await b.snapshot();
  assert.deepEqual(out.filter((m) => m.type === "snapshot").at(-1).groups.map((x) => x.id), [7]);
});

test("a group listed before a change it missed doesn't undo the change", async () => {
  const { chrome, out, b, answer } = stuckSetup("tabGroups.query");
  await b.snapshot();
  chrome.tabGroups.onUpdated.fire({ id: 7, windowId: 1, title: "New", color: "red", collapsed: false });
  // The listing that began before the rename answers with the old title: read again.
  let again = 0;
  const first = answer["tabGroups.query"];
  chrome.tabGroups.query = async () => { again++; return [{ id: 7, windowId: 1, title: "New", color: "red", collapsed: false }]; };
  first([{ id: 7, windowId: 1, title: "Old", color: "red", collapsed: false }]);
  await new Promise((r) => setImmediate(r));
  await new Promise((r) => setImmediate(r));
  assert.equal(again, 1);
  assert.ok(!out.some((m) => m.group && m.group.title === "Old"), "the old title never goes out");
});

test("a group gone from the browser's list goes out as removed", async () => {
  const { chrome, out, b } = stuckSetup(null);
  chrome.tabGroups.query = async () => [{ id: 7, windowId: 1, title: "W", color: "blue", collapsed: false }];
  await b.snapshot();
  await new Promise((r) => setImmediate(r));
  chrome.tabGroups.query = async () => [];
  await b.snapshot();
  await new Promise((r) => setImmediate(r));
  assert.deepEqual(out.filter((m) => m.kind === "groupRemoved").map((m) => m.groupId), [7]);
});

test("a snapshot answered in time says nothing about stalling, and ping names nothing", async () => {
  const { out, b, elapse } = stuckSetup(null);
  await b.snapshot();
  elapse(10000);
  assert.equal(out.filter((m) => m.type === "stalled").length, 0);
  await b.handle({ type: "cmd", id: "p2", op: "ping" });
  assert.deepEqual(out.at(-1).waitingOn, []);
});

test("a copy stuck in a snapshot still reloads into newer files on disk", async () => {
  // How a release reaches a copy the browser never answered: its reloadSelf.
  const { chrome, b } = stuckSetup("windows.getAll");
  b.snapshot();
  await new Promise((r) => setImmediate(r));
  await b.handle({ type: "cmd", id: "r9", op: "reloadSelf" });
  assert.deepEqual(chrome.calls, [["runtime.reload"]]);
});

test("ping is in the ops every copy says it runs", () => {
  assert.ok(OPS.includes("ping"));
});
