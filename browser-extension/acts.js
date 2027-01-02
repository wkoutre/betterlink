// The Command Bar's browser actions: what betterlink's Command Bar asks this
// browser to do or tell beyond moving tabs about (pin a tab, zoom, reopen a
// closed tab, find bookmarks and history, delete browsing data, turn an
// extension off, flip a privacy switch, change a site's permissions). The app
// sends {op:"act", action, args}; the answer's `result` carries what it read.
// No chrome globals here: the background passes its API in, tests a fake.
//
// Each action runs only where the browser has the API it needs, and the hello
// lists the ones that do (`actsFor`), so the app offers nothing a browser
// can't do: Firefox has no reading list or site settings, for one.

// Every action, with the API it needs (a path into the API object).
export const NEEDS = {
  pin: "tabs.update",
  hardReload: "tabs.reload",
  back: "tabs.goBack",
  forward: "tabs.goForward",
  zoom: "tabs.setZoom",
  discardBackground: "tabs.discard",
  bookmark: "bookmarks.create",
  readLater: "readingList.addEntry",
  restoreClosed: "sessions.restore",
  recent: "tabs.query",
  find: "tabs.query",
  search: "search.query",
  newWindow: "windows.create",
  windowState: "windows.update",
  closeWindow: "windows.remove",
  downloads: "downloads.search",
  deleteData: "browsingData.remove",
  extensions: "management.getAll",
  setExtension: "management.setEnabled",
  privacy: "privacy",
  flipPrivacy: "privacy",
  site: "contentSettings",
  setSite: "contentSettings",
  resetSite: "contentSettings",
};

function has(api, path) {
  let at = api;
  for (const part of path.split(".")) {
    if (!at || (typeof at !== "object" && typeof at !== "function")) return false;
    at = at[part];
  }
  return at !== undefined && at !== null;
}

// Firefox and the browsers built on it: no other has this call.
const isFirefox = (api) => has(api, "runtime.getBrowserInfo");

// The actions this browser can run, for the hello. Firefox has setEnabled,
// for themes only.
export const actsFor = (api) => Object.keys(NEEDS).filter((name) => has(api, NEEDS[name]) && !(name === "setExtension" && isFirefox(api)));

// What Delete browsing data can delete: [key, the browser's data types].
export const DATA_TYPES = {
  cache: { cache: true, cacheStorage: true },
  cookies: { cookies: true, localStorage: true, indexedDB: true, serviceWorkers: true },
  history: { history: true },
  downloads: { downloads: true },
  formData: { formData: true },
};

// [namespace, key] of the privacy switches, as chrome.privacy names them. A
// key this browser doesn't have is left out of the list.
export const PRIVACY_SETTINGS = [
  ["websites", "doNotTrackEnabled"],
  ["websites", "hyperlinkAuditingEnabled"],
  ["websites", "referrersEnabled"],
  ["websites", "topicsEnabled"],
  ["websites", "fledgeEnabled"],
  ["websites", "adMeasurementEnabled"],
  ["websites", "relatedWebsiteSetsEnabled"],
  ["services", "safeBrowsingEnabled"],
  ["services", "passwordSavingEnabled"],
  ["services", "autofillAddressEnabled"],
  ["services", "autofillCreditCardEnabled"],
  ["services", "searchSuggestEnabled"],
  ["services", "spellingServiceEnabled"],
  ["services", "translationServiceEnabled"],
  ["services", "alternateErrorPagesEnabled"],
  ["network", "networkPredictionEnabled"],
];

// [contentSettings key, the values it takes].
export const SITE_SETTINGS = [
  ["javascript", ["allow", "block"]],
  ["images", ["allow", "block"]],
  ["cookies", ["allow", "session_only", "block"]],
  ["popups", ["allow", "block"]],
  ["notifications", ["allow", "ask", "block"]],
  ["location", ["allow", "ask", "block"]],
  ["camera", ["allow", "ask", "block"]],
  ["microphone", ["allow", "ask", "block"]],
  ["automaticDownloads", ["allow", "ask", "block"]],
  ["clipboard", ["allow", "ask", "block"]],
];

// A site's pattern for its permissions: every page of its host, on its scheme.
export function sitePattern(url) {
  let u;
  try {
    u = new URL(String(url || ""));
  } catch {
    return null;
  }
  if (!/^https?:$/.test(u.protocol)) return null;
  return `${u.protocol}//${u.hostname}/*`;
}

const int = (v, what) => {
  if (!Number.isInteger(v)) throw new Error("no " + what);
  return v;
};
const text = (v, what) => {
  if (typeof v !== "string" || !v.trim()) throw new Error("no " + what);
  return v.trim();
};

// `api`: chrome or browser. `storage`: where the site rules set from the bar
// are kept (chrome.storage.local), because the browser can't list them.
export function createActs(api, { self = "" } = {}) {
  const storage = api.storage && api.storage.local;

  async function siteRules() {
    if (!storage) return {};
    const got = await storage.get("siteRules");
    const rules = got && got.siteRules;
    return rules && typeof rules === "object" && !Array.isArray(rules) ? rules : {};
  }

  async function saveRules(rules) {
    if (storage) await storage.set({ siteRules: rules });
  }

  function privacySetting(ns, key) {
    if (!PRIVACY_SETTINGS.some(([n, k]) => n === ns && k === key)) throw new Error("unknown switch: " + ns + "." + key);
    const setting = api.privacy && api.privacy[ns] && api.privacy[ns][key];
    if (!setting) throw new Error("this browser has no switch " + key);
    return setting;
  }

  function siteSetting(key) {
    if (!SITE_SETTINGS.some(([k]) => k === key)) throw new Error("unknown site setting: " + key);
    const setting = api.contentSettings[key];
    if (!setting) throw new Error("this browser has no site setting " + key);
    return setting;
  }

  const actions = {
    async pin({ tabId, pinned }) {
      await api.tabs.update(int(tabId, "tab id"), { pinned: pinned !== false });
    },
    async hardReload({ tabId }) {
      await api.tabs.reload(int(tabId, "tab id"), { bypassCache: true });
    },
    async back({ tabId }) {
      await api.tabs.goBack(int(tabId, "tab id"));
    },
    async forward({ tabId }) {
      await api.tabs.goForward(int(tabId, "tab id"));
    },
    // by: +0.1 or -0.1, or reset: back to the browser's default. Answers the zoom as a percent.
    async zoom({ tabId, by, reset }) {
      const id = int(tabId, "tab id");
      if (reset) {
        await api.tabs.setZoom(id, 0);
        return { percent: Math.round((await api.tabs.getZoom(id)) * 100) };
      }
      if (typeof by !== "number" || !Number.isFinite(by)) throw new Error("no zoom step");
      const now = await api.tabs.getZoom(id);
      const next = Math.min(5, Math.max(0.25, Math.round((now + by) * 100) / 100));
      await api.tabs.setZoom(id, next);
      return { percent: Math.round(next * 100) };
    },
    // Every tab not in front, not playing sound and not already asleep.
    async discardBackground() {
      const tabs = await api.tabs.query({ active: false, discarded: false });
      let count = 0;
      for (const t of tabs) {
        try {
          await api.tabs.discard(t.id);
          count++;
        } catch {
          // A tab playing sound, or with its developer tools open, stays.
        }
      }
      return { count };
    },
    async bookmark({ tabId }) {
      const t = await api.tabs.get(int(tabId, "tab id"));
      await api.bookmarks.create({ title: t.title || t.url, url: t.url });
    },
    async readLater({ tabId }) {
      const t = await api.tabs.get(int(tabId, "tab id"));
      await api.readingList.addEntry({ title: t.title || t.url, url: t.url, hasBeenRead: false });
    },
    // The newest closed tab or window, or the one named.
    async restoreClosed({ sessionId }) {
      if (sessionId !== undefined) await api.sessions.restore(text(sessionId, "session id"));
      else await api.sessions.restore();
    },
    // What the bar lists without a search: recently closed tabs and the reading list.
    async recent() {
      const closed = api.sessions && api.sessions.getRecentlyClosed
        ? await api.sessions.getRecentlyClosed({ maxResults: 25 }).catch(() => [])
        : [];
      const reading = api.readingList ? await api.readingList.query({}).catch(() => []) : [];
      return {
        closed: closed
          .filter((s) => s.tab && s.tab.url && s.tab.sessionId !== undefined)
          .map((s) => ({ sessionId: String(s.tab.sessionId), title: s.tab.title || "", url: s.tab.url })),
        reading: reading.filter((r) => r.url).map((r) => ({ title: r.title || "", url: r.url })),
      };
    },
    // Bookmarks and history matching what was typed, from the browser's own indexes.
    async find({ text: query, bookmarks = true, history = true }) {
      const q = text(query, "text");
      const [marks, visits] = await Promise.all([
        bookmarks && api.bookmarks ? api.bookmarks.search(q).catch(() => []) : [],
        history && api.history ? api.history.search({ text: q, maxResults: 30, startTime: 0 }).catch(() => []) : [],
      ]);
      return {
        bookmarks: marks.filter((b) => b.url).slice(0, 30).map((b) => ({ id: String(b.id), title: b.title || "", url: b.url })),
        history: visits.filter((v) => v.url).map((v) => ({ title: v.title || "", url: v.url })),
      };
    },
    // Searches the web with the browser's own default engine, in a new tab
    // of the window named. An extension can't read which engine that is.
    async search({ text: query, windowId }) {
      const q = text(query, "text");
      const props = { active: true };
      if (Number.isInteger(windowId)) props.windowId = windowId;
      const tab = await api.tabs.create(props);
      try {
        await api.search.query({ text: q, tabId: tab.id });
      } catch (e) {
        await api.tabs.remove(tab.id).catch(() => {});
        throw e;
      }
      if (Number.isInteger(tab.windowId)) await api.windows.update(tab.windowId, { focused: true }).catch(() => {});
      return { tabId: tab.id };
    },
    // A private window only where the browser makes one: a browser that
    // opens a plain window for {incognito: true} (Safari's API can't open a
    // private window) has that window closed again, and the bar is told.
    async newWindow({ incognito }) {
      const win = await api.windows.create({ incognito: incognito === true, focused: true });
      if (incognito === true && win && win.incognito !== true) {
        if (Number.isInteger(win.id) && api.windows.remove) await api.windows.remove(win.id).catch(() => {});
        throw new Error("this browser can't open a private window for betterlink");
      }
    },
    // state: "fullscreen" (toggles it) or "minimized".
    async windowState({ windowId, state }) {
      const id = int(windowId, "window id");
      if (state === "minimized") return void (await api.windows.update(id, { state: "minimized" }));
      if (state !== "fullscreen") throw new Error("unknown window state: " + state);
      const w = await api.windows.get(id);
      await api.windows.update(id, { state: w.state === "fullscreen" ? "normal" : "fullscreen" });
    },
    async closeWindow({ windowId }) {
      await api.windows.remove(int(windowId, "window id"));
    },
    // what: "showLatest" (in Finder), "openFolder", or "clear" (the list; files stay).
    async downloads({ what }) {
      if (what === "openFolder") return void api.downloads.showDefaultFolder();
      if (what === "clear") return void (await api.downloads.erase({}));
      if (what !== "showLatest") throw new Error("unknown downloads action: " + what);
      const [last] = await api.downloads.search({ limit: 1, orderBy: ["-startTime"] });
      if (!last) return { none: true };
      api.downloads.show(last.id);
    },
    // types: keys of DATA_TYPES. since: ms since the epoch, or 0 for all time.
    async deleteData({ types, since }) {
      const keys = Array.isArray(types) ? types : [];
      if (!keys.length || keys.some((k) => !DATA_TYPES[k])) throw new Error("unknown data type");
      if (!Number.isFinite(since) || since < 0) throw new Error("no since");
      const what = Object.assign({}, ...keys.map((k) => DATA_TYPES[k]));
      if (isFirefox(api)) {
        // A type Firefox doesn't know stops the whole call.
        delete what.cacheStorage;
        // It would delete the cookies, then fail on the rest.
        if (what.localStorage && since > 0) throw new Error("Firefox deletes site data only all at once; choose all time");
      }
      await api.browsingData.remove({ since }, what);
    },
    // Every extension but this one, by name.
    async extensions() {
      const all = (await api.management.getAll()).filter((e) => e.type === "extension" && e.id !== self);
      all.sort((a, b) => a.name.localeCompare(b.name));
      return {
        extensions: all.map((e) => ({
          id: e.id,
          name: e.name,
          enabled: !!e.enabled,
          mayDisable: e.mayDisable !== false,
          optionsUrl: e.optionsUrl || "",
        })),
      };
    },
    async setExtension({ id, enabled }) {
      const ext = text(id, "extension id");
      if (ext === self) throw new Error("betterlink Tabs can't turn itself off");
      await api.management.setEnabled(ext, enabled === true);
    },
    // Each switch: its value and who controls it ("this", "free", "locked").
    async privacy() {
      const switches = [];
      for (const [ns, key] of PRIVACY_SETTINGS) {
        const setting = api.privacy[ns] && api.privacy[ns][key];
        if (!setting) continue;
        const { value, levelOfControl } = await setting.get({});
        const control = levelOfControl === "controlled_by_this_extension"
          ? "this"
          : levelOfControl === "controllable_by_this_extension" ? "free" : "locked";
        switches.push({ ns, key, value: !!value, control });
      }
      return { switches };
    },
    // The browser keeps a value an extension set until the extension clears
    // it, showing the setting as controlled by the extension meanwhile. So a
    // switch already ours is let go first, and set only if the person's own
    // value is not the one wanted. Answers the value it ends at.
    async flipPrivacy({ ns, key }) {
      const setting = privacySetting(ns, key);
      const { value, levelOfControl } = await setting.get({});
      const target = !value;
      if (levelOfControl === "controlled_by_this_extension") {
        await setting.clear({});
        if ((await setting.get({})).value === target) return { value: target };
      } else if (levelOfControl !== "controllable_by_this_extension") {
        throw new Error("this switch is controlled by policy or another extension");
      }
      await setting.set({ value: target });
      return { value: target };
    },
    // The site's permissions: each one's current value, its choices, and
    // whether the value is one set from the bar.
    async site({ url }) {
      const pattern = sitePattern(url);
      if (!pattern) return { site: null, settings: [] };
      const rules = await siteRules();
      const settings = [];
      for (const [key, values] of SITE_SETTINGS) {
        const setting = api.contentSettings[key];
        if (!setting) continue;
        const { setting: current } = await setting.get({ primaryUrl: url });
        settings.push({ key, current, values, held: !!(rules[key] && rules[key][pattern]) });
      }
      return { site: new URL(url).hostname, pattern, settings };
    },
    async setSite({ key, url, value }) {
      const pattern = sitePattern(url);
      if (!pattern) throw new Error("not a website");
      if (!SITE_SETTINGS.find(([k]) => k === key)[1].includes(value)) throw new Error("unknown value: " + value);
      await siteSetting(key).set({ primaryPattern: pattern, setting: value });
      const rules = await siteRules();
      rules[key] = { ...rules[key], [pattern]: value };
      await saveRules(rules);
    },
    // contentSettings clears every rule of a type at once and can't list them,
    // so the ones the bar set are kept: all go, the rest are put back.
    async resetSite({ key, url }) {
      const pattern = sitePattern(url);
      if (!pattern) throw new Error("not a website");
      const setting = siteSetting(key);
      const rules = await siteRules();
      const rest = { ...(rules[key] || {}) };
      delete rest[pattern];
      await setting.clear({});
      for (const [p, value] of Object.entries(rest)) await setting.set({ primaryPattern: p, setting: value });
      rules[key] = rest;
      await saveRules(rules);
    },
  };

  const names = new Set(actsFor(api));

  // Runs one action. Answers what it read, or nothing.
  async function run(action, args) {
    if (!Object.prototype.hasOwnProperty.call(actions, action)) throw new Error("unknown action: " + action);
    if (!names.has(action)) throw new Error("this browser can't " + action);
    const a = args && typeof args === "object" && !Array.isArray(args) ? args : {};
    return (await actions[action](a)) || null;
  }

  return { run, names: [...names] };
}
