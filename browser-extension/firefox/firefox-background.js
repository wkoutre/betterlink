// Firefox's (and Zen's) background page: the same bridge as the Chromium
// extension's background.js, over Firefox's native messaging. Firefox's
// `chrome` namespace takes callbacks in Manifest V2, so the bridge gets
// `browser`, whose calls return promises. bridge.js and reconnect.js are the
// Chromium extension's own files, copied in when the add-on is packed.
import { createBridge, opsFor, PROTOCOL } from "../bridge.js";
import { createReconnector } from "../reconnect.js";

const HOST = "com.wkoutre.betterlink.tabs";
let port = null;
const reconnect = createReconnector(connect);

function send(msg) {
  if (!port) { reconnect.nudge(); return; }
  try { port.postMessage(msg); } catch { port = null; reconnect.failed(); }
}

// The add-on is installed from a signed file, so what runs is what is on disk.
async function diskVersion() {
  return browser.runtime.getManifest().version;
}

// No icon lookup: Firefox has no favicon store an add-on can read. A tab
// whose icon Firefox already holds as a data: URL sends it in favIconUrl.
const bridge = createBridge(browser, send, () => Date.now(), async () => "", diskVersion);
bridge.attach();

// A random id kept in this profile's add-on storage. Firefox runs one process
// per profile, and betterlink finds the profile from that process, so this
// only tells two copies apart.
async function instanceId() {
  try {
    const got = await browser.storage.local.get("betterlinkInstance");
    if (got.betterlinkInstance) return got.betterlinkInstance;
    const id = "betterlink-instance-" + crypto.randomUUID();
    await browser.storage.local.set({ betterlinkInstance: id });
    return id;
  } catch {
    return "";
  }
}
const instance = instanceId();

function connect() {
  if (port) return;
  let p;
  try {
    p = browser.runtime.connectNative(HOST);
  } catch (e) {
    return reconnect.failed();
  }
  port = p;
  p.onMessage.addListener((msg) => {
    reconnect.succeeded();
    bridge.handle(msg);
  });
  p.onDisconnect.addListener(() => {
    if (p.error) console.warn("[betterlink-tabs] host:", p.error.message);
    if (port !== p) return;
    port = null;
    reconnect.failed();
  });
  instance.then((id) => {
    if (port !== p) return;
    send({
      type: "hello",
      protocol: PROTOCOL,
      extension: browser.runtime.getManifest().version,
      ops: opsFor(browser),
      userAgent: navigator.userAgent,
      brands: [],
      instance: id,
    });
    bridge.snapshot();
  });
}

connect();
