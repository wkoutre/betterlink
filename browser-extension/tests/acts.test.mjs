// Node tests for acts.js (the Command Bar's browser actions) against fakes.
import { test } from "node:test";
import assert from "node:assert/strict";
import { actsFor, createActs, sitePattern } from "../acts.js";
import { createBridge } from "../bridge.js";

function setting(value, levelOfControl = "controllable_by_this_extension") {
  const s = {
    value, levelOfControl, user: value, calls: [],
    get: async () => ({ value: s.value, levelOfControl: s.levelOfControl }),
    set: async ({ value: v }) => { s.calls.push(["set", v]); s.value = v; s.levelOfControl = "controlled_by_this_extension"; },
    clear: async () => { s.calls.push(["clear"]); s.value = s.user; s.levelOfControl = "controllable_by_this_extension"; },
  };
  return s;
}

function contentSetting(initial = "allow") {
  const rules = new Map();
  return {
    rules,
    get: async ({ primaryUrl }) => ({ setting: rules.get(sitePattern(primaryUrl)) || initial }),
    set: async ({ primaryPattern, setting: v }) => { rules.set(primaryPattern, v); },
    clear: async () => rules.clear(),
  };
}

function fullApi() {
  const calls = [];
  const store = {};
  const tabs = [
    { id: 1, windowId: 1, title: "A", url: "https://a.test/", active: true },
    { id: 2, windowId: 1, title: "B", url: "https://b.test/", active: false },
    { id: 3, windowId: 1, title: "C", url: "https://c.test/", active: false },
  ];
  let zoom = 1;
  const api = {
    calls,
    runtime: { id: "self" },
    storage: { local: { get: async (k) => ({ [k]: store[k] }), set: async (o) => Object.assign(store, o) } },
    tabs: {
      update: async (id, o) => calls.push(["tabs.update", id, o]),
      reload: async (id, o) => calls.push(["tabs.reload", id, o]),
      goBack: async (id) => calls.push(["goBack", id]),
      goForward: async (id) => calls.push(["goForward", id]),
      getZoom: async () => zoom,
      setZoom: async (id, z) => { calls.push(["setZoom", id, z]); zoom = z === 0 ? 1 : z; },
      query: async (q) => tabs.filter((t) => q.active === undefined || t.active === q.active),
      discard: async (id) => { if (id === 3) throw new Error("audible"); calls.push(["discard", id]); },
      get: async (id) => tabs.find((t) => t.id === id),
      create: async (o) => { calls.push(["tabs.create", o]); return { id: 50, windowId: o.windowId ?? 1 }; },
      remove: async (id) => calls.push(["tabs.remove", id]),
    },
    windows: {
      create: async (o) => { calls.push(["windows.create", o]); return { id: 60, incognito: !!o.incognito }; },
      update: async (id, o) => calls.push(["windows.update", id, o]),
      get: async () => ({ id: 1, state: "fullscreen" }),
      remove: async (id) => calls.push(["windows.remove", id]),
    },
    bookmarks: {
      create: async (o) => calls.push(["bookmarks.create", o]),
      search: async () => [{ id: 7, title: "Docs", url: "https://docs.test/" }, { id: 8, title: "Folder" }],
    },
    history: { search: async () => [{ id: "h", title: "Old", url: "https://old.test/" }] },
    readingList: {
      addEntry: async (o) => calls.push(["readingList.addEntry", o]),
      query: async () => [{ title: "Later", url: "https://later.test/" }],
    },
    sessions: {
      restore: async (id) => calls.push(["sessions.restore", id]),
      getRecentlyClosed: async () => [{ tab: { sessionId: 4, title: "Gone", url: "https://gone.test/" } }, { window: {} }],
    },
    search: { query: async (o) => calls.push(["search.query", o]) },
    downloads: {
      search: async () => [{ id: 9 }],
      show: (id) => calls.push(["downloads.show", id]),
      showDefaultFolder: () => calls.push(["downloads.folder"]),
      erase: async (o) => calls.push(["downloads.erase", o]),
    },
    browsingData: { remove: async (o, t) => calls.push(["browsingData.remove", o, t]) },
    management: {
      getAll: async () => [
        { id: "self", name: "betterlink Tabs", type: "extension", enabled: true },
        { id: "z", name: "Zed", type: "extension", enabled: false, mayDisable: true },
        { id: "a", name: "Ad blocker", type: "extension", enabled: true, mayDisable: true, optionsUrl: "chrome-extension://a/o.html" },
        { id: "t", name: "A theme", type: "theme", enabled: true },
      ],
      setEnabled: async (id, on) => calls.push(["management.setEnabled", id, on]),
    },
    privacy: {
      websites: { doNotTrackEnabled: setting(false), topicsEnabled: setting(true, "controlled_by_other_extensions") },
      services: {},
      network: {},
    },
    contentSettings: { javascript: contentSetting("allow"), camera: contentSetting("ask") },
  };
  return api;
}

test("a browser offers only the actions it has the API for", () => {
  assert.deepEqual(actsFor({}), []);
  assert.deepEqual(actsFor({ tabs: { update() {}, reload() {} } }), ["pin", "hardReload"]);
  const all = actsFor(fullApi());
  for (const name of ["pin", "zoom", "bookmark", "readLater", "restoreClosed", "find", "search", "downloads", "deleteData", "extensions", "privacy", "site"]) {
    assert.ok(all.includes(name), name);
  }
  // Firefox: no reading list, no site settings.
  const ff = fullApi();
  delete ff.readingList;
  delete ff.contentSettings;
  const names = actsFor(ff);
  assert.ok(!names.includes("readLater") && !names.includes("site") && names.includes("find"));
});

test("an action the browser can't run, or one that doesn't exist, is refused", async () => {
  const acts = createActs({ tabs: { update: async () => {} } });
  await assert.rejects(acts.run("zoom", { tabId: 1, by: 0.1 }), /can't zoom/);
  await assert.rejects(acts.run("toString", {}), /unknown action/);
  await assert.rejects(acts.run("pin", {}), /no tab id/);
});

test("tab actions call the browser with the tab", async () => {
  const api = fullApi();
  const acts = createActs(api, { self: "self" });
  await acts.run("pin", { tabId: 2, pinned: false });
  await acts.run("hardReload", { tabId: 2 });
  await acts.run("back", { tabId: 2 });
  assert.deepEqual(await acts.run("zoom", { tabId: 2, by: 0.1 }), { percent: 110 });
  assert.deepEqual(await acts.run("zoom", { tabId: 2, by: 10 }), { percent: 500 });
  assert.deepEqual(await acts.run("zoom", { tabId: 2, reset: true }), { percent: 100 });
  assert.deepEqual(await acts.run("discardBackground"), { count: 1 });
  await acts.run("bookmark", { tabId: 1 });
  await acts.run("readLater", { tabId: 1 });
  assert.deepEqual(api.calls.slice(0, 3), [["tabs.update", 2, { pinned: false }], ["tabs.reload", 2, { bypassCache: true }], ["goBack", 2]]);
  assert.ok(api.calls.some((c) => c[0] === "bookmarks.create" && c[1].url === "https://a.test/"));
  assert.ok(api.calls.some((c) => c[0] === "readingList.addEntry" && c[1].hasBeenRead === false));
});

test("recent lists closed tabs and the reading list; find lists bookmarks with an address and history", async () => {
  const acts = createActs(fullApi());
  assert.deepEqual(await acts.run("recent"), {
    closed: [{ sessionId: "4", title: "Gone", url: "https://gone.test/" }],
    reading: [{ title: "Later", url: "https://later.test/" }],
  });
  assert.deepEqual(await acts.run("find", { text: "do" }), {
    bookmarks: [{ id: "7", title: "Docs", url: "https://docs.test/" }],
    history: [{ title: "Old", url: "https://old.test/" }],
  });
  assert.deepEqual((await acts.run("find", { text: "do", history: false })).history, []);
  await assert.rejects(acts.run("find", { text: " " }), /no text/);
});

test("search uses the browser's default engine in a new tab of the window", async () => {
  const api = fullApi();
  const r = await createActs(api).run("search", { text: "swift tabs", windowId: 3 });
  assert.deepEqual(r, { tabId: 50 });
  assert.deepEqual(api.calls.filter((c) => c[0] !== "windows.update"), [["tabs.create", { active: true, windowId: 3 }], ["search.query", { text: "swift tabs", tabId: 50 }]]);
  // A failed search leaves no empty tab behind.
  api.search.query = async () => { throw new Error("Missing default search provider"); };
  await assert.rejects(createActs(api).run("search", { text: "x" }), /Missing default/);
  assert.deepEqual(api.calls.at(-1), ["tabs.remove", 50]);
});

test("windows, downloads and browsing data", async () => {
  const api = fullApi();
  const acts = createActs(api);
  await acts.run("newWindow", { incognito: true });
  await acts.run("windowState", { windowId: 1, state: "fullscreen" });
  await acts.run("closeWindow", { windowId: 1 });
  await acts.run("downloads", { what: "showLatest" });
  await acts.run("downloads", { what: "clear" });
  await acts.run("deleteData", { types: ["cache", "history"], since: 0 });
  await assert.rejects(acts.run("deleteData", { types: ["passwords"], since: 0 }), /unknown data type/);
  assert.deepEqual(api.calls, [
    ["windows.create", { incognito: true, focused: true }],
    ["windows.update", 1, { state: "normal" }],
    ["windows.remove", 1],
    ["downloads.show", 9],
    ["downloads.erase", {}],
    ["browsingData.remove", { since: 0 }, { cache: true, cacheStorage: true, history: true }],
  ]);
  api.downloads.search = async () => [];
  assert.deepEqual(await acts.run("downloads", { what: "showLatest" }), { none: true });
});

// Firefox 162, live: cacheStorage isn't a type it knows, its sites' storage
// goes only all at once, and setEnabled is for themes.
test("Firefox is asked only for what it can delete, and turns no extension off", async () => {
  const api = fullApi();
  api.runtime.getBrowserInfo = async () => ({ name: "Firefox" });
  const acts = createActs(api);
  await acts.run("deleteData", { types: ["cache"], since: 5 });
  await acts.run("deleteData", { types: ["cookies"], since: 0 });
  await assert.rejects(acts.run("deleteData", { types: ["cookies"], since: 5 }), /all at once; choose all time/);
  assert.deepEqual(api.calls, [
    ["browsingData.remove", { since: 5 }, { cache: true }],
    ["browsingData.remove", { since: 0 }, { cookies: true, localStorage: true, indexedDB: true, serviceWorkers: true }],
  ]);
  assert.ok(!actsFor(api).includes("setExtension"));
  assert.ok(actsFor(fullApi()).includes("setExtension"));
});

test("a private window the browser opens as a plain one is closed again, and the bar told", async () => {
  const api = fullApi();
  api.windows.create = async (o) => { api.calls.push(["windows.create", o]); return { id: 61, incognito: false }; };
  await assert.rejects(createActs(api).run("newWindow", { incognito: true }), /can't open a private window/);
  assert.deepEqual(api.calls, [["windows.create", { incognito: true, focused: true }], ["windows.remove", 61]]);
  // A plain window asked for is left open.
  api.calls.length = 0;
  await createActs(api).run("newWindow", {});
  assert.deepEqual(api.calls, [["windows.create", { incognito: false, focused: true }]]);
});

test("extensions: every other extension by name, never itself", async () => {
  const api = fullApi();
  const acts = createActs(api, { self: "self" });
  const { extensions } = await acts.run("extensions");
  assert.deepEqual(extensions.map((e) => e.name), ["Ad blocker", "Zed"]);
  assert.equal(extensions[0].optionsUrl, "chrome-extension://a/o.html");
  await acts.run("setExtension", { id: "z", enabled: true });
  await assert.rejects(acts.run("setExtension", { id: "self", enabled: false }), /itself/);
  assert.deepEqual(api.calls, [["management.setEnabled", "z", true]]);
});

test("privacy switches: listed with who controls them; flipping lets go of our own value first", async () => {
  const api = fullApi();
  const acts = createActs(api);
  assert.deepEqual((await acts.run("privacy")).switches, [
    { ns: "websites", key: "doNotTrackEnabled", value: false, control: "free" },
    { ns: "websites", key: "topicsEnabled", value: true, control: "locked" },
  ]);
  const dnt = api.privacy.websites.doNotTrackEnabled;
  assert.deepEqual(await acts.run("flipPrivacy", { ns: "websites", key: "doNotTrackEnabled" }), { value: true });
  // Ours now; flipping back clears it, and the person's own value (off) is the one wanted.
  assert.deepEqual(await acts.run("flipPrivacy", { ns: "websites", key: "doNotTrackEnabled" }), { value: false });
  assert.deepEqual(dnt.calls, [["set", true], ["clear"]]);
  await assert.rejects(acts.run("flipPrivacy", { ns: "websites", key: "topicsEnabled" }), /policy or another extension/);
  await assert.rejects(acts.run("flipPrivacy", { ns: "websites", key: "nope" }), /unknown switch/);
});

test("site permissions: set for the site's host, reset puts the others back", async () => {
  const api = fullApi();
  const acts = createActs(api);
  assert.deepEqual(await acts.run("site", { url: "chrome://settings" }), { site: null, settings: [] });
  const before = await acts.run("site", { url: "https://a.test/page" });
  assert.equal(before.site, "a.test");
  assert.deepEqual(before.settings.map((s) => [s.key, s.current, s.held]), [["javascript", "allow", false], ["camera", "ask", false]]);
  await acts.run("setSite", { key: "javascript", url: "https://a.test/page", value: "block" });
  await acts.run("setSite", { key: "javascript", url: "https://b.test/", value: "block" });
  await assert.rejects(acts.run("setSite", { key: "javascript", url: "https://a.test/", value: "ask" }), /unknown value/);
  const after = await acts.run("site", { url: "https://a.test/x" });
  assert.deepEqual(after.settings[0], { key: "javascript", current: "block", values: ["allow", "block"], held: true });
  await acts.run("resetSite", { key: "javascript", url: "https://a.test/" });
  assert.deepEqual([...api.contentSettings.javascript.rules], [["https://b.test/*", "block"]]);
});

test("the bridge runs an act and answers with its result", async () => {
  const api = fullApi();
  api.windows.getAll = async () => [];
  const out = [];
  const b = createBridge(api, (m) => out.push(m));
  await b.handle({ type: "cmd", id: "c1", op: "act", action: "zoom", args: { tabId: 1, by: 0.1 } });
  await b.handle({ type: "cmd", id: "c2", op: "act", action: "nope" });
  assert.deepEqual(out.map((m) => [m.id, m.ok, m.result ?? m.error]), [["c1", true, { percent: 110 }], ["c2", false, "unknown action: nope"]]);
});
