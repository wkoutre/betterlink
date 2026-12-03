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
// Nothing here polls: the only timer is reconnect.js's backoff after a failed
// request, and a browser event while not connected tries again at once.
import { OPS, PROTOCOL } from "../bridge.js";
import { createReconnector } from "../reconnect.js";

// What Safari runs of the bridge's commands: all but reloadSelf, since Safari
// updates the extension with the app. Each was run live on Safari 27
// (docs/tabs.md); move works within a window and into another.
export const SAFARI_OPS = OPS.filter((op) => op !== "reloadSelf");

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
  let generation = 0;
  let inFlight = false;
  let queue = [];
  let bridge = null;
  const reconnect = createReconnector(() => connect(), reconnectOptions);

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
      } else {
        up = false;
        queue = [];
        reconnect.failed();
        return;
      }
    }
    pump();
  }

  // Every message the bridge sends. Not connected: this event is the moment
  // to try again (reconnect.nudge), and the snapshot then heals the gap.
  function send(msg) {
    if (!up) { reconnect.nudge(); return; }
    queue.push(msg);
    pump();
  }

  // A new connection: hello, then the whole picture. What was waiting from
  // the one before is dropped; the snapshot covers it.
  function connect() {
    generation++;
    up = true;
    queue = [hello()];
    pump();
    if (bridge) bridge.snapshot().catch(() => {});
  }

  // A message from the app through the native port.
  async function fromApp(message) {
    if (!message) return;
    const name = message.name;
    const info = message.userInfo || {};
    if (name === "host") {
      connect();
      return;
    }
    if (name !== "cmd") return;
    const mine = await instance;
    if (!mine || info.instance !== mine) return;
    let cmd = info.cmd;
    if (typeof cmd === "string") {
      try { cmd = JSON.parse(cmd); } catch { return; }
    }
    if (!cmd || cmd.type !== "cmd") return;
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
  };
}

// The hello the app sees, as the Chromium extension's, with Safari's ops.
export function makeHello({ version, userAgent, instance }) {
  return { type: "hello", protocol: PROTOCOL, extension: version, ops: SAFARI_OPS, userAgent, brands: [], instance };
}
