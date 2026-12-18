// Page pictures for betterlink's tab switcher (0.8): while you hold the
// Previous Tab or Next Tab keys, betterlink shows the window's tabs as cards
// with a small picture of each page, the way Arc and Dia do. A browser can
// only picture the tab in front of a window (tabs.captureVisibleTab), so each
// tab is pictured when it comes to the front, when its page finishes loading
// there, and when betterlink opens the switcher (the `capture` command). The
// pictures live in this copy's memory and in the app's, never on disk, and go
// only to betterlink over native messaging. No tab of a private window is
// pictured. No chrome globals here: the background passes its API in, tests
// a fake.

// How wide a picture is sent, in pixels: a card is 220 points wide, so this
// is sharp on a Retina screen and some 20 to 40 KB as a JPEG.
export const PREVIEW_WIDTH = 480;
// The JPEG quality the picture is sent at.
export const QUALITY = 0.7;
// How long after a tab comes to the front its picture is taken: the browser
// draws the tab's page on the next frames, and a picture taken at once shows
// the tab before. Pictures taken later replace it (load finished, switcher).
export const SETTLE_MS = 350;
// Chrome refuses more than two tabs.captureVisibleTab calls a second
// (MAX_CAPTURE_VISIBLE_TAB_CALLS_PER_SECOND); one at a time, this far apart.
export const GAP_MS = 550;
// The pictures kept for sending again when betterlink connects anew.
export const KEEP = 60;

// Whether this browser can picture a tab at all.
export const canPreview = (api) => !!(api && api.tabs && typeof api.tabs.captureVisibleTab === "function");

// Makes a picture smaller with the canvas the background has (Chrome's
// service worker and Firefox's page both have OffscreenCanvas). Without one
// the picture goes as the browser took it.
export async function shrink(dataUrl, { width = PREVIEW_WIDTH, quality = QUALITY, g = globalThis } = {}) {
  if (typeof g.OffscreenCanvas !== "function" || typeof g.createImageBitmap !== "function") return dataUrl;
  const blob = await (await g.fetch(dataUrl)).blob();
  const bmp = await g.createImageBitmap(blob);
  const scale = Math.min(1, width / bmp.width);
  const w = Math.max(1, Math.round(bmp.width * scale));
  const h = Math.max(1, Math.round(bmp.height * scale));
  const canvas = new g.OffscreenCanvas(w, h);
  canvas.getContext("2d").drawImage(bmp, 0, 0, w, h);
  if (bmp.close) bmp.close();
  const out = new Uint8Array(await (await canvas.convertToBlob({ type: "image/jpeg", quality })).arrayBuffer());
  let bin = "";
  for (let i = 0; i < out.length; i += 0x8000) bin += String.fromCharCode(...out.subarray(i, i + 0x8000));
  return "data:image/jpeg;base64," + g.btoa(bin);
}

// `send(msg)` hands {type:"preview", tabId, windowId, image} to the app.
// `small(dataUrl)` makes a picture card sized (tests pass one that returns it).
export function createPreviews(api, send, { small = shrink, setTimer = setTimeout, clearTimer = clearTimeout, now = () => Date.now() } = {}) {
  const kept = new Map(); // tabId -> the last message sent for it, oldest first
  const due = new Map(); // windowId -> timer of a picture to take
  let last = -Infinity; // when the last picture was taken
  let turn = Promise.resolve(); // one picture at a time

  const wait = (ms) => new Promise((done) => setTimer(done, ms));

  async function activeTab(windowId) {
    const [tab] = await api.tabs.query({ active: true, windowId });
    return tab;
  }

  // Pictures the tab in front of `windowId`. True when one was sent.
  async function take(windowId) {
    let tab;
    try { tab = await activeTab(windowId); } catch { return false; }
    if (!tab || tab.incognito || !Number.isInteger(tab.id)) return false;
    const since = now() - last;
    if (since < GAP_MS) await wait(GAP_MS - since);
    last = now();
    let raw;
    try {
      raw = await api.tabs.captureVisibleTab(windowId, { format: "jpeg", quality: 80 });
    } catch {
      return false; // a page the browser won't picture (its own pages, the store), a hidden window, no permission
    }
    // The window may have gone to another tab while the picture was taken:
    // then the picture could be of either one, and is not sent.
    let after;
    try { after = await activeTab(windowId); } catch { return false; }
    if (!raw || !after || after.id !== tab.id) return false;
    let image;
    try { image = await small(raw); } catch { return false; }
    const msg = { type: "preview", tabId: tab.id, windowId, image };
    kept.delete(tab.id);
    kept.set(tab.id, msg);
    while (kept.size > KEEP) kept.delete(kept.keys().next().value);
    send(msg);
    return true;
  }

  // Takes the picture now (behind any being taken). Resolves to whether one was sent.
  function captureNow(windowId) {
    const pending = due.get(windowId);
    if (pending !== undefined) { clearTimer(pending); due.delete(windowId); }
    const run = turn.then(() => take(windowId));
    turn = run.catch(() => false);
    return run;
  }

  // Takes it a moment from now, once the page is drawn; a later ask for the
  // same window replaces this one.
  function soon(windowId) {
    if (!Number.isInteger(windowId)) return;
    const pending = due.get(windowId);
    if (pending !== undefined) clearTimer(pending);
    due.set(windowId, setTimer(() => { due.delete(windowId); captureNow(windowId); }, SETTLE_MS));
  }

  return {
    captureNow,
    // tabs.onActivated
    activated(info) { soon(info.windowId); },
    // tabs.onUpdated: a page that finished loading in front.
    updated(tab, changes) { if (tab && tab.active && changes && changes.status === "complete") soon(tab.windowId); },
    // windows.onFocusChanged: the window is in front again, maybe changed.
    focused(windowId) { if (Number.isInteger(windowId) && windowId >= 0) soon(windowId); },
    removed(tabId) { kept.delete(tabId); },
    // Every picture kept, for an app that just connected.
    resend() { for (const msg of kept.values()) send(msg); },
    stop() { for (const t of due.values()) clearTimer(t); due.clear(); },
  };
}
