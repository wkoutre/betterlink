// Safari's link to betterlink. Pure: safari-background.js passes the browser
// calls in, tests pass fakes.
//
// Safari starts no helper of betterlink's, and its native messages go one at
// a time: each browser.runtime.sendNativeMessage starts betterlink's app
// extension, which hands that one message to the running app and answers.
// So this keeps ONE request in flight and batches everything that comes while
// it is out behind it, in order: no event can overtake another. A request the
// app doesn't answer (betterlink isn't running) drops what was waiting, as
// the Chromium extension drops what it can't send: the snapshot that starts
// the next connection puts the app's lists right.
//
// The app talks back through the port browser.runtime.connectNative opens:
// SFSafariApplication.dispatchMessage hands it {name, userInfo}. "host" says a
// betterlink just started (say hello and send a snapshot at once, without
// waiting for the backoff); "cmd" carries one command for one copy of this
// extension (one per Safari profile), so a copy runs only its own.
//
// Page pictures for the tab switcher (`preview`, 0.9) go on a lane of their
// own beside it: a picture is some 30 KB and names a tab, so it never holds
// up a tab event and needs no place in their order. At most one picture is
// out at a time, and only while no events are: an event that comes meanwhile
// waits for one picture at most, never for a row of them. A newer picture of
// a tab replaces one of it still waiting.
//
// Nothing here polls: the only timer is reconnect.js's backoff after a failed
// request, and a browser event while not connected tries again at once.
import { opsFor, PROTOCOL } from "../bridge.js";
import { actsFor } from "../acts.js";
import { createReconnector } from "../reconnect.js";

// What Safari runs of the bridge's commands: what the bridge runs with
// Safari's API (opsFor, as in Chrome and Firefox), less reloadSelf, since
// Safari updates the extension with the app. The core commands were run live
// on Safari 27 (docs/tabs.md); move works within a window and into another.
export const safariOps = (api) => opsFor(api).filter((op) => op !== "reloadSelf");

// The browser API as the bridge sees it in Safari: Safari's own, except that
// a window made for a tab (windows.create with tabId, the newWindow command)
// is made empty and the tab moved into it. Safari 27 aborts in
// -[BrowserWindowController replaceEmptyTabInNewWindowWithTabs:] when
// windows.create is given the id of a tab that isn't its window's active one
// (2026-12-03, NSRangeException), and tabs.move between windows works. The
// new window first holds `placeholderUrl`, a page of the extension's own, not
// a blank tab, so Safari has no empty tab to replace; it is closed once the
// tab is in. The tab keeps its page, history and id.
export function safariApi(api, placeholderUrl) {
  const w = api.windows;
  async function windowForTab(tabId, focused) {
    const win = await w.create({ url: placeholderUrl, focused: focused !== false });
    let placeholders = (win && win.tabs) || [];
    if (!placeholders.length) placeholders = await api.tabs.query({ windowId: win.id });
    const ids = placeholders.map((t) => t.id).filter(Number.isInteger);
    await api.tabs.move(tabId, { windowId: win.id, index: ids.length });
    if (ids.length) await api.tabs.remove(ids);
    await api.tabs.update(tabId, { active: true });
    return { ...win, tabs: [await api.tabs.get(tabId)] };
  }
  return {
    tabs: api.tabs,
    runtime: api.runtime,
    windows: {
      getAll: (...a) => w.getAll(...a),
      get: (...a) => w.get(...a),
      getLastFocused: (...a) => w.getLastFocused(...a),
      update: (...a) => w.update(...a),
      remove: (...a) => w.remove(...a),
      create: (opts) => (opts && Number.isInteger(opts.tabId) ? windowForTab(opts.tabId, opts.focused) : w.create(opts)),
      onCreated: w.onCreated,
      onRemoved: w.onRemoved,
      onFocusChanged: w.onFocusChanged,
      onBoundsChanged: w.onBoundsChanged,
    },
  };
}

// `sendNative(body)` resolves to the app's answer ({ok: true}) or rejects;
// `instance` resolves to this copy's id; `hello()` is the hello to send.
export function createLink({ sendNative, instance, hello, reconnectOptions }) {
  let up = false; // a hello went out on this connection and nothing failed since
  let greeted = false; // the app answered that hello
  let generation = 0;
  let inFlight = false;
  let queue = [];
  let bridge = null;
  const pictures = new Map(); // tabId -> the newest picture of it not sent yet
  let pictureOut = false;
  const seen = new Set(); // ids of the app's last messages
  const reconnect = createReconnector(() => connect(), reconnectOptions);

  // Safari can hand this page one message of the app's several times over:
  // 7 times each after a few updates of betterlink, so one `open` made 7 tabs
  // (Safari 27 on macOS 27.2.1, 2027-01-02; its page was one, and its events
  // came once). So each id runs once. Asked before anything waits: the copies
  // come within milliseconds.
  function isRepeat(id) {
    if (typeof id !== "string") return false;
    if (seen.has(id)) return true;
    seen.add(id);
    if (seen.size > 500) seen.delete(seen.values().next().value);
    return false;
  }

  async function pump() {
    if (inFlight || queue.length === 0) return;
    inFlight = true;
    const batch = queue;
    queue = [];
    const g = generation;
    let ok = false;
    try {
      const id = await instance;
      const answer = await sendNative({ instance: id, messages: batch });
      ok = !!answer && answer.ok === true;
    } catch {
      ok = false;
    }
    inFlight = false;
    if (g === generation) {
      if (ok) {
        reconnect.succeeded();
        // The whole picture, once the app is known to be there to take it.
        if (!greeted) {
          greeted = true;
          if (bridge) bridge.snapshot().catch(() => {});
        }
      } else {
        up = false;
        queue = [];
        reconnect.failed();
        return;
      }
    }
    pump();
    pumpPictures();
  }

  // One picture, when nothing else is out or waiting. A picture the app
  // didn't take is dropped with the rest waiting: the event lane notices
  // when betterlink is gone, and the extension sends its kept pictures again
  // when it reconnects (previews.resend).
  async function pumpPictures() {
    if (!up || pictureOut || inFlight || queue.length || pictures.size === 0) return;
    const [tabId, msg] = pictures.entries().next().value;
    pictures.delete(tabId);
    pictureOut = true;
    let ok = false;
    try {
      const answer = await sendNative({ instance: await instance, messages: [msg] });
      ok = !!answer && answer.ok === true;
    } catch {
      ok = false;
    }
    pictureOut = false;
    if (!ok) { pictures.clear(); return; }
    pump();
    pumpPictures();
  }

  // Every message the bridge sends. Not connected: this event is the moment
  // to try again (reconnect.nudge), and the snapshot then heals the gap.
  function send(msg) {
    if (!up) { reconnect.nudge(); return; }
    if (msg && msg.type === "preview") {
      pictures.delete(msg.tabId);
      pictures.set(msg.tabId, msg);
      pumpPictures();
      return;
    }
    queue.push(msg);
    pump();
  }

  // A new connection: hello, then, once the app answers it, the whole
  // picture. What was waiting from the one before is dropped; the snapshot
  // covers it.
  function connect() {
    generation++;
    up = true;
    greeted = false;
    pictures.clear();
    queue = [hello()];
    pump();
  }

  // A message from the app through the native port.
  async function fromApp(message) {
    if (!message) return;
    const name = message.name;
    const info = message.userInfo || {};
    if (name === "host") {
      if (!isRepeat(info.id)) connect();
      return;
    }
    if (name !== "cmd") return;
    let cmd = info.cmd;
    if (typeof cmd === "string") {
      try { cmd = JSON.parse(cmd); } catch { return; }
    }
    if (!cmd || cmd.type !== "cmd" || isRepeat(cmd.id)) return;
    const mine = await instance;
    if (!mine || info.instance !== mine) return;
    // The app is there, so this copy is connected whatever it thought.
    if (!up) connect();
    if (bridge) bridge.handle(cmd);
  }

  return {
    attach(b) { bridge = b; },
    send,
    connect,
    fromApp,
    get connected() { return up; },
    get waiting() { return queue.length; },
    get inFlight() { return inFlight; },
    get picturesWaiting() { return pictures.size; },
    get pictureOut() { return pictureOut; },
  };
}

// The hello the app sees, as the Chromium extension's: Safari's commands and
// the Command Bar actions Safari's API has (`api`, as the bridge gets it).
export function makeHello({ version, userAgent, instance, api }) {
  return { type: "hello", protocol: PROTOCOL, extension: version, ops: safariOps(api), acts: actsFor(api), userAgent, brands: [], instance };
}
