// Pure bridge between the browser's tab API and a message sink.
// No chrome globals here: background.js passes `chrome` in, tests pass a fake.
//
// Browser -> app: every tab/window event the browser fires is turned into one
// message the instant it fires ({type:"event", kind, seq, t, ...}). Nothing polls.
// App -> browser: {type:"cmd", id, op, ...} runs the matching chrome.* call and
// answers {type:"ack", id, ok}. The resulting change reaches the app through the
// normal event path, so the app has one source of truth.

import { actsFor, createActs } from "./acts.js";
import { canPreview, createPreviews, shrink } from "./previews.js";

export const PROTOCOL = 1;

// Every command this copy runs. Sent in the hello, so the app only offers what
// the installed extension can do (an older copy keeps working, with less).
export const OPS = ["ping", "snapshot", "open", "close", "activate", "move", "mute", "duplicate", "reload", "navigate", "closeMany", "newWindow", "reloadSelf", "setBounds"];
// The commands for tab groups (0.4), run only where the browser has
// chrome.tabGroups: a browser without it is told nothing of groups.
export const GROUP_OPS = ["group", "ungroup", "updateGroup"];
// Every command this copy runs in this browser, for the hello.
// `act` (0.6) runs the Command Bar's browser actions (acts.js), where the
// browser has any. `capture` (0.8) pictures the tab in front of a window for
// the tab switcher (previews.js), where the browser can.
export const opsFor = (chrome) => [
  ...OPS,
  ...(chrome.tabGroups ? GROUP_OPS : []),
  ...(actsFor(chrome).length ? ["act"] : []),
  ...(canPreview(chrome) ? ["capture"] : []),
];

// How long a browser call the snapshot waits on may take before this copy
// says so (`stalled`). The browser answers these in milliseconds; a profile
// whose copy said hello and then nothing at all (Dia, MAC-MINI-24's
// "Uniswap" profile, Dec 11 and again after a reload on Dec 16) left its
// sidebar blank with nothing to say which call never came back.
export const STALL_MS = 5000;

// Chrome's id for "in no group" (chrome.tabGroups.TAB_GROUP_ID_NONE).
export const NO_GROUP = -1;
// The colors Chrome gives a group (chrome.tabGroups.Color).
const GROUP_COLORS = new Set(["grey", "blue", "red", "yellow", "green", "pink", "purple", "cyan", "orange"]);

export function serializeGroup(g) {
  return { id: g.id, windowId: g.windowId, title: g.title || "", color: g.color || "grey", collapsed: !!g.collapsed };
}

// The windows the app is told of: the snapshot lists these types, and the
// window events are asked for the same ones (left to itself Chrome sends them
// only for normal and popup windows, so an app window would open unannounced).
export const WINDOW_TYPES = ["normal", "popup", "app"];
// Every type there is, to ask what one window is.
const EVERY_WINDOW_TYPE = ["normal", "popup", "panel", "app", "devtools"];

// What the app may ask a tab to load. Never javascript: or data:.
const OPENABLE = /^(https?|chrome|chrome-extension|moz-extension|about|file):/i;

// An icon address that is the picture itself, in a form the app draws.
const DRAWN_ICON = /^data:image\/(png|jpe?g|gif|webp|x-icon|vnd\.microsoft\.icon);base64,/;

export function serializeTab(t) {
  return {
    id: t.id,
    windowId: t.windowId,
    index: t.index,
    title: t.title || "",
    url: t.url || t.pendingUrl || "",
    favIconUrl: t.favIconUrl || "",
    active: !!t.active,
    pinned: !!t.pinned,
    audible: !!t.audible,
    muted: !!(t.mutedInfo && t.mutedInfo.muted),
    status: t.status || "",
    groupId: Number.isInteger(t.groupId) ? t.groupId : NO_GROUP,
  };
}

// `favicon(pageUrl)` resolves to a data: URL of the browser's cached icon for
// that page, or "" (background.js reads Chrome's local favicon store; the app
// itself never fetches anything from the network).
// A window's frame in screen points, top-left origin (the same as macOS Accessibility).
export function bounds(w) {
  return { left: w.left ?? null, top: w.top ?? null, width: w.width ?? null, height: w.height ?? null };
}

//
// `diskVersion()` resolves to the version in the manifest.json on disk. For a
// copy loaded unpacked that can be newer than the one running, because the
// betterlink app replaces the files when it updates.
//
// `timers`: setTimeout and clearTimeout (tests pass fakes), for `stallMs`.
// `pictures`: whether tabs are pictured for the tab switcher (previews.js);
// Safari's copy says no (its messages go one at a time). `small` makes a
// picture card sized.
export function createBridge(chrome, send, now = () => Date.now(), favicon = async () => "", diskVersion = async () => "",
                             { setTimer = setTimeout, clearTimer = clearTimeout, stallMs = STALL_MS,
                               pictures = canPreview(chrome), small = shrink } = {}) {
  let seq = 0;
  const acts = createActs(chrome, { self: (chrome.runtime && chrome.runtime.id) || "" });
  // Sent straight to the app, never held behind a snapshot: a picture names
  // a tab and changes nothing in the lists.
  const previews = pictures ? createPreviews(chrome, send, { small, setTimer, clearTimer, now }) : null;
  // While a snapshot is being collected, events and acks wait here and go out
  // right behind it. Sent at once, an event that fired while
  // chrome.windows.getAll was still reading could be missing from the
  // snapshot and yet numbered before it, so the app would drop it as covered
  // and never ask again (#49); an ack could reach the app before the tab it
  // names. An event that puts a tab at an index can't be played over a
  // snapshot that may already show it (the order would come out wrong), so
  // the snapshot is read again instead, and such an event that fired before
  // that reading began is dropped: the reading shows it. Every other event
  // sets its tab or window to where the browser says, so it is sent after.
  //
  // One snapshot is read at a time, and everything that asks for one
  // meanwhile (at every connect this copy takes one and the app, joining,
  // asks) gets that one. Two readings at once shared what waits here: the one
  // that ended first took events the other still needed, and the app's list
  // kept a tab missing or out of order.
  let collecting = null; // the snapshot being read: { icons, reads, asked, read, done }
  let waiting = [];
  let held = 0; // events and acks that ever waited, to tell which came after a reading began
  const hold = (w) => waiting.push({ ...w, n: ++held });
  const emitNow = (kind, body) => send({ type: "event", kind, seq: ++seq, t: now(), ...body });
  const emit = (kind, body) => (collecting ? hold({ kind, body }) : emitNow(kind, body));
  const reply = (msg) => (collecting ? hold({ msg }) : send(msg));
  function flush() {
    const out = waiting;
    waiting = [];
    for (const w of out) w.msg ? send(w.msg) : emitNow(w.kind, w.body);
  }
  const PLACES = new Set(["tabCreated", "tabMoved", "tabAttached", "tabDetached", "tabReplaced"]);
  const placesATab = (w) => !!w.kind && PLACES.has(w.kind);
  // At most this many readings before a snapshot goes out, while tabs keep moving under it.
  const READS = 3;
  const iconSent = new Map(); // tabId -> the page and the icon address whose icon was last looked up
  const tabSent = new Map(); // tabId -> the tab as last sent in an update
  const told = new Set(); // windows the app has been sent, by the snapshot or their own event
  let snapped = false;

  // A browser call the snapshot waits on: when it hasn't answered after
  // `stallMs`, the app hears which one at once, ahead of everything held
  // behind the snapshot (`stalled`), and again once it answers late.
  // step -> { since, count }: the browser calls not answered yet. Two calls of
  // one step at once (a second snapshot asked while the first still waits)
  // keep the first one's time, so `since` says how long the browser has
  // left that step unanswered, not when the latest call began.
  const waitingOn = new Map();
  async function browserCall(step, call) {
    const since = now();
    const open = waitingOn.get(step);
    if (open) open.count++;
    else waitingOn.set(step, { since, count: 1 });
    let late = false;
    const timer = setTimer(() => {
      late = true;
      send({ type: "stalled", step, since, t: now() });
    }, stallMs);
    try {
      return await call();
    } finally {
      clearTimer(timer);
      const left = waitingOn.get(step);
      if (left && --left.count === 0) waitingOn.delete(step);
      if (late) send({ type: "stalled", step, since, t: now(), answered: true });
    }
  }

  // The windows' tab groups, as this copy last heard them: from its own
  // tabGroups.query and the group events since. A snapshot carries these and
  // never waits for the browser to list its groups: in one Dia profile
  // (Dia 1.61) chrome.tabGroups.query never answers, and a snapshot that
  // waited for it was never sent, so that profile's sidebar stayed empty.
  // Tabs come from windows.getAll alone; the groups follow as group events
  // whenever the browser lists them.
  const groupMap = new Map(); // group id -> group, as sent
  let groupsReading = false;
  let groupChanges = 0; // group events heard; a reading that saw one begin is read again
  const GROUP_READS = 3;
  function setGroup(g) {
    groupChanges++;
    groupMap.set(g.id, g);
  }
  function dropGroup(id) {
    groupChanges++;
    groupMap.delete(id);
  }
  async function readGroups() {
    if (!chrome.tabGroups || groupsReading) return;
    groupsReading = true;
    try {
      for (let read = 1; read <= GROUP_READS; read++) {
        const before = groupChanges;
        let listed;
        try { listed = (await browserCall("tabGroups.query", () => chrome.tabGroups.query({}))).map(serializeGroup); } catch { return; }
        // A group event came while the browser was listing them: the list may
        // be older than the event, so it is read again rather than undo it.
        if (groupChanges !== before && read < GROUP_READS) continue;
        const seen = new Set();
        for (const g of listed) {
          seen.add(g.id);
          const was = groupMap.get(g.id);
          groupMap.set(g.id, g);
          if (snapped && JSON.stringify(was) !== JSON.stringify(g)) emit("groupUpdated", { group: g });
        }
        for (const [id, g] of [...groupMap]) {
          if (seen.has(id)) continue;
          groupMap.delete(id);
          if (snapped) emit("groupRemoved", { groupId: id, windowId: g.windowId });
        }
        return;
      }
    } finally {
      groupsReading = false;
    }
  }

  const windowBody = (w) => ({ windowId: w.id, focused: !!w.focused, incognito: !!w.incognito, windowType: w.type || null, ...bounds(w) });

  // A tab can name a window the app was never sent (one of a type that has no
  // events here, or whose event is still to come). The app must not take it
  // for a normal window, so the window is asked for and sent as its own
  // event, right behind the tab's. Once per window; nothing before the first
  // snapshot, which lists the windows itself.
  async function tellWindow(windowId) {
    if (!snapped || !Number.isInteger(windowId) || told.has(windowId)) return;
    told.add(windowId);
    try {
      const w = await chrome.windows.get(windowId, { windowTypes: EVERY_WINDOW_TYPE });
      if (told.has(windowId)) emit("windowCreated", windowBody(w));
    } catch {
      told.delete(windowId); // gone already, or not to be had
    }
  }

  async function sendFavicon(tab) {
    const page = tab.url || tab.pendingUrl || "";
    // A page can change its icon and keep its address (an unread badge).
    const asked = page + "\n" + (tab.favIconUrl || "");
    if (!/^https?:/.test(page) || iconSent.get(tab.id) === asked) return;
    iconSent.set(tab.id, asked);
    // A picture the page drew itself is in the tab's own event already.
    if (DRAWN_ICON.test(tab.favIconUrl || "")) return;
    let data = "";
    try { data = await favicon(page); } catch {}
    // Asked again since, or the tab is gone: this answer is an older icon.
    if (data && iconSent.get(tab.id) === asked) emit("tabFavicon", { tabId: tab.id, favicon: data });
  }

  // Each window goes with the browser's own word for what it is (`windowType`:
  // normal, popup or app), so the app pairs a sidebar only with a normal one.
  // `icons: false` (the app checking a list it already has, see
  // `Command.refresh`) leaves out the icons: the app keeps the ones it has
  // for tabs still at the same address.
  function snapshot({ icons = true } = {}) {
    if (collecting) {
      collecting.icons ||= icons;
      // The browser has gone quiet on this one: ask it again, and take
      // whichever answer comes first.
      if (now() - collecting.asked >= stallMs) collecting.read();
      return collecting.done;
    }
    const job = { icons, reads: 0, asked: 0 };
    collecting = job;
    job.done = new Promise((resolve, reject) => {
      const settle = (wins, error) => {
        collecting = null;
        try {
          if (error) { flush(); reject(error); } else { sendSnapshot(wins, job.icons); resolve(); }
        } catch (e) { reject(e); }
      };
      job.read = async () => {
        const start = held; // what was held before this reading began, it shows
        job.reads++;
        job.asked = now();
        let wins;
        try {
          wins = await browserCall("windows.getAll", () => chrome.windows.getAll({ populate: true, windowTypes: WINDOW_TYPES }));
        } catch (e) {
          if (collecting === job) settle(null, e);
          return;
        }
        if (collecting !== job) return;
        waiting = waiting.filter((w) => w.n > start || !placesATab(w));
        if (job.reads < READS && waiting.some(placesATab)) job.read();
        else {
          // Tabs moved under the last reading too: those moves go out over a
          // list that may already show them, so the app gets its order from
          // another snapshot right behind this one.
          const moving = waiting.some(placesATab);
          settle(wins);
          if (moving) snapshot({ icons: false }).catch(() => {});
        }
      };
    });
    // The groups are listed alongside, not waited for (see groupMap).
    readGroups();
    job.read();
    return job.done;
  }

  function sendSnapshot(wins, icons) {
    // The groups as last heard. A group listed or changed meanwhile goes out
    // as an event right behind the snapshot.
    const groups = [...groupMap.values()];
    told.clear();
    for (const w of wins) told.add(w.id);
    snapped = true;
    // seq is assigned once the windows are read, so no event can slip between
    // the snapshot's contents and its sequence number.
    send({
      type: "snapshot",
      seq: ++seq,
      t: now(),
      windows: wins.map((w) => ({
        id: w.id,
        focused: !!w.focused,
        incognito: !!w.incognito,
        windowType: w.type || null,
        ...bounds(w),
        tabs: (w.tabs || []).map(serializeTab),
      })),
      groups,
    });
    flush();
    // Icons follow the snapshot, one event per tab, so the list appears at once.
    // A check (`icons: false`) sends only those of pages not sent yet: the app
    // keeps the rest.
    if (icons) {
      iconSent.clear();
      tabSent.clear();
      // A snapshot with icons is what an app that just connected asks for.
      if (previews) previews.resend();
    }
    for (const w of wins) for (const t of w.tabs || []) sendFavicon(t);
  }

  // The list changed in a way no event tells.
  const listAgain = () => { snapshot({ icons: false }).catch(() => {}); };
  const isZen = (async () => {
    try { return (await chrome.runtime.getBrowserInfo()).name === "Zen"; } catch { return false; }
  })();

  // The window events take a filter of window types; the tab events take none.
  const windowFilter = { windowTypes: WINDOW_TYPES };
  const listeners = [
    [chrome.tabs.onCreated, (tab) => {
      emit("tabCreated", { tab: serializeTab(tab) });
      tellWindow(tab.windowId);
    }],
    [chrome.tabs.onUpdated, (tabId, changes, tab) => {
      // Chrome also fires for what the app never sees (freezing, a title
      // set to what it was): nothing to say then.
      const body = serializeTab(tab);
      const same = JSON.stringify(body);
      if (tabSent.get(tabId) !== same) {
        tabSent.set(tabId, same);
        emit("tabUpdated", { tab: body, changes: Object.keys(changes) });
      }
      if (changes.favIconUrl || changes.status === "complete") sendFavicon(tab);
      if (previews) previews.updated(tab, changes);
    }],
    [chrome.tabs.onRemoved, (tabId, info) => {
      iconSent.delete(tabId);
      if (previews) previews.removed(tabId);
      tabSent.delete(tabId);
      emit("tabRemoved", { tabId, windowId: info.windowId, isWindowClosing: !!info.isWindowClosing });
    }],
    [chrome.tabs.onMoved, (tabId, info) => emit("tabMoved", { tabId, windowId: info.windowId, fromIndex: info.fromIndex, toIndex: info.toIndex })],
    [chrome.tabs.onActivated, (info) => {
      emit("tabActivated", { tabId: info.tabId, windowId: info.windowId });
      if (previews) previews.activated(info);
    }],
    [chrome.tabs.onDetached, (tabId, info) => emit("tabDetached", { tabId, windowId: info.oldWindowId, fromIndex: info.oldPosition })],
    [chrome.tabs.onAttached, (tabId, info) => {
      emit("tabAttached", { tabId, windowId: info.newWindowId, toIndex: info.newPosition });
      tellWindow(info.newWindowId);
    }],
    [chrome.tabs.onReplaced, async (addedTabId, removedTabId) => {
      let tab = null;
      try { tab = serializeTab(await chrome.tabs.get(addedTabId)); } catch {}
      emit("tabReplaced", { tabId: addedTabId, removedTabId, tab });
    }],
    [chrome.windows.onCreated, (w) => {
      if (!WINDOW_TYPES.includes(w.type)) return; // where the filter couldn't be given (attach)
      told.add(w.id);
      emit("windowCreated", windowBody(w));
      // Zen opens a window with every workspace's tabs announced, and lists
      // only the front one's.
      isZen.then((zen) => { if (zen) listAgain(); });
    }, windowFilter],
    // Every type: a window sent because a tab named it (DevTools) is reported
    // gone as well.
    [chrome.windows.onRemoved, (windowId) => {
      told.delete(windowId);
      for (const [id, g] of [...groupMap]) if (g.windowId === windowId) dropGroup(id);
      emit("windowRemoved", { windowId });
    }, { windowTypes: EVERY_WINDOW_TYPE }],
    [chrome.windows.onFocusChanged, (windowId) => {
      emit("windowFocused", { windowId });
      if (previews) previews.focused(windowId);
    }, windowFilter],
  ];
  // Zen lists only the tabs of the workspace in front, and sends nothing when
  // another comes to the front but the tab that shows then. Where that is the
  // empty tab Zen keeps in each, the one word of it is a highlight of no tab
  // at all, which no other browser sends (Zen 1.28, live).
  if (chrome.tabs.onHighlighted) {
    listeners.push([chrome.tabs.onHighlighted, (info) => {
      if (Array.isArray(info.tabIds) && info.tabIds.length === 0) listAgain();
    }]);
  }
  // Tab groups: made, renamed, recolored, collapsed or gone. Which tabs are
  // in one comes with each tab (its groupId, on tabUpdated).
  if (chrome.tabGroups) {
    listeners.push(
      [chrome.tabGroups.onCreated, (g) => { setGroup(serializeGroup(g)); emit("groupUpdated", { group: serializeGroup(g) }); }],
      [chrome.tabGroups.onUpdated, (g) => { setGroup(serializeGroup(g)); emit("groupUpdated", { group: serializeGroup(g) }); }],
      [chrome.tabGroups.onRemoved, (g) => { dropGroup(g.id); emit("groupRemoved", { groupId: g.id, windowId: g.windowId }); }],
    );
  }
  // Where each window is on screen, so the app can tell which browser profile
  // owns the window in front (every profile runs its own copy of this extension).
  if (chrome.windows.onBoundsChanged) {
    listeners.push([chrome.windows.onBoundsChanged, (w) => emit("windowBounds", { windowId: w.id, ...bounds(w) })]);
  }

  // Firefox takes no filter on its window events: it throws "Incorrect
  // argument types" (Firefox 161, live), which stopped its background page
  // before it said hello. There the listener goes on unfiltered, and the
  // listeners check the window's type themselves where it matters.
  function attach() {
    for (const [ev, fn, filter] of listeners) {
      if (!filter) { ev.addListener(fn); continue; }
      try { ev.addListener(fn, filter); } catch { ev.addListener(fn); }
    }
  }
  function detach() {
    for (const [ev, fn] of listeners) ev.removeListener(fn);
    if (previews) previews.stop();
  }

  async function targetWindowId(windowId) {
    if (Number.isInteger(windowId)) return windowId;
    try {
      const w = await chrome.windows.getLastFocused({ windowTypes: ["normal"] });
      return w && w.id;
    } catch {
      return undefined;
    }
  }

  function tabId(cmd) {
    if (!Number.isInteger(cmd.tabId)) throw new Error("no tab id");
    return cmd.tabId;
  }

  // Runs one command. May return fields for the ack (the tab a command made).
  async function run(cmd) {
    switch (cmd.op) {
      case "snapshot":
        await snapshot({ icons: cmd.icons !== false });
        return;
      case "open": {
        const url = String(cmd.url || "");
        if (!OPENABLE.test(url)) throw new Error("refused url: " + url);
        const windowId = await targetWindowId(cmd.windowId);
        if (windowId === undefined) {
          const w = await chrome.windows.create({ url, focused: true });
          const first = w && w.tabs && w.tabs[0];
          return first ? { tabId: first.id } : undefined;
        }
        const tab = await chrome.tabs.create({ url, windowId, active: cmd.active !== false });
        if (cmd.focus) await chrome.windows.update(windowId, { focused: true });
        return tab ? { tabId: tab.id } : undefined;
      }
      case "close":
        await chrome.tabs.remove(tabId(cmd));
        return;
      case "closeMany": {
        const ids = Array.isArray(cmd.tabIds) ? cmd.tabIds.filter(Number.isInteger) : [];
        if (ids.length) await chrome.tabs.remove(ids);
        return;
      }
      case "activate": {
        const tab = await chrome.tabs.update(tabId(cmd), { active: true });
        if (cmd.focus !== false && tab) await chrome.windows.update(tab.windowId, { focused: true });
        return;
      }
      case "move": {
        if (!Number.isInteger(cmd.index)) throw new Error("no index");
        const to = { index: cmd.index };
        if (Number.isInteger(cmd.windowId)) to.windowId = cmd.windowId;
        await chrome.tabs.move(tabId(cmd), to);
        return;
      }
      case "mute":
        await chrome.tabs.update(tabId(cmd), { muted: cmd.muted !== false });
        return;
      case "duplicate": {
        const tab = await chrome.tabs.duplicate(tabId(cmd));
        return tab ? { tabId: tab.id } : undefined;
      }
      case "reload":
        await chrome.tabs.reload(tabId(cmd));
        return;
      case "navigate": {
        const url = String(cmd.url || "");
        if (!OPENABLE.test(url)) throw new Error("refused url: " + url);
        const tab = await chrome.tabs.update(tabId(cmd), cmd.focus === false ? { url } : { url, active: true });
        if (cmd.focus !== false && tab) await chrome.windows.update(tab.windowId, { focused: true });
        return;
      }
      case "group": {
        // Puts tabs in a group: the one named, or a new one (with a title
        // and color when given). Answers with the group's id.
        const ids = Array.isArray(cmd.tabIds) ? cmd.tabIds.filter(Number.isInteger) : [];
        if (!ids.length) throw new Error("no tab ids");
        const groupId = await chrome.tabs.group(Number.isInteger(cmd.groupId) ? { tabIds: ids, groupId: cmd.groupId } : { tabIds: ids });
        const change = groupChange(cmd);
        if (!Number.isInteger(cmd.groupId) && Object.keys(change).length) await chrome.tabGroups.update(groupId, change);
        return { groupId };
      }
      case "ungroup": {
        const ids = Array.isArray(cmd.tabIds) ? cmd.tabIds.filter(Number.isInteger) : [];
        if (!ids.length) throw new Error("no tab ids");
        await chrome.tabs.ungroup(ids);
        return;
      }
      case "updateGroup": {
        if (!Number.isInteger(cmd.groupId)) throw new Error("no group id");
        const change = groupChange(cmd);
        if (!Object.keys(change).length) throw new Error("nothing to change");
        await chrome.tabGroups.update(cmd.groupId, change);
        return;
      }
      case "setBounds": {
        // The window's whole frame in one call, while the sidebar slides:
        // moved with Accessibility it takes two (position, then size), and
        // the screen can show one without the other, the far edge out for a
        // refresh. One update lands as one frame (MAC-MINI-16, 2026-12-11:
        // 0 of 2,367 refreshes with the far edge off, against 182 of 2,570).
        if (!Number.isInteger(cmd.windowId)) throw new Error("no window id");
        const b = {};
        for (const k of ["left", "top", "width", "height"]) {
          if (!Number.isFinite(cmd[k])) throw new Error("no " + k);
          b[k] = Math.round(cmd[k]);
        }
        await chrome.windows.update(cmd.windowId, b);
        return;
      }
      case "newWindow":
        // The tab leaves its window for a new one of its own.
        await chrome.windows.create({ tabId: tabId(cmd), focused: true });
        return;
      case "capture": {
        // The tab switcher is opening: a fresh picture of the tab in front
        // (it arrives as its own `preview` message). `pictured`: one was sent.
        if (!previews) throw new Error("this browser can't picture tabs");
        if (!Number.isInteger(cmd.windowId)) throw new Error("no window id");
        return { pictured: await previews.captureNow(cmd.windowId) };
      }
      case "act":
        // The Command Bar's browser actions; `result` is what one read.
        return { result: await acts.run(String(cmd.action || ""), cmd.args) };
      case "reloadSelf": {
        // The app says the files this copy was loaded from have changed. Reload
        // only if they really are another version: a copy loaded from somewhere
        // the app doesn't manage, or the store's own copy, stays as it is, so
        // this can never loop.
        const running = chrome.runtime.getManifest().version;
        let onDisk = "";
        try { onDisk = await diskVersion(); } catch {}
        if (!onDisk || onDisk === running) throw new Error("nothing newer on disk (running " + running + ")");
        return { reload: true };
      }
      default:
        throw new Error("unknown op: " + cmd.op);
    }
  }

  // What a group command asks to change: a title, a color Chrome knows, collapsed.
  function groupChange(cmd) {
    const change = {};
    if (typeof cmd.title === "string") change.title = cmd.title;
    if (typeof cmd.color === "string") {
      if (!GROUP_COLORS.has(cmd.color)) throw new Error("unknown color: " + cmd.color);
      change.color = cmd.color;
    }
    if (typeof cmd.collapsed === "boolean") change.collapsed = cmd.collapsed;
    return change;
  }

  async function handle(msg) {
    if (!msg || msg.type !== "cmd") return;
    // Answered at once, ahead of anything held behind a snapshot: this copy
    // is running, and what it waits on the browser for (0.7).
    if (msg.op === "ping") {
      send({ type: "ack", id: msg.id, ok: true, t: now(), waitingOn: [...waitingOn].map(([step, w]) => ({ step, since: w.since })) });
      return;
    }
    try {
      const { reload, ...extra } = (await run(msg)) || {};
      reply({ type: "ack", id: msg.id, ok: true, t: now(), ...extra });
      // After the ack, so the app hears yes before this copy restarts.
      if (reload) chrome.runtime.reload();
    } catch (e) {
      reply({ type: "ack", id: msg.id, ok: false, error: String((e && e.message) || e), t: now() });
    }
  }

  return { attach, detach, handle, snapshot };
}
