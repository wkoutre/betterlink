// Firefox's (and Zen's) background page: the same bridge as the Chromium
// extension's background.js, over Firefox's native messaging. Firefox's
// `chrome` namespace takes callbacks in Manifest V2, so the bridge gets
// `browser`, whose calls return promises. bridge.js and reconnect.js are the
// Chromium extension's own files, copied in when the add-on is packed.
import { actsFor } from "../acts.js";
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

// This copy's id: the random one Firefox gave the add-on in this profile
// (its moz-extension:// host), which stays the same across restarts and is
// read without waiting. Not from storage.local: a call made while the page
// loads would hold up the hello, and a value has to be ready before
// anything can reach connect() (a tab event can, through send). Firefox
// runs one process per profile, and betterlink finds the profile from that
// process, so this only tells two copies apart.
const instance = "betterlink-instance-" + new URL(browser.runtime.getURL("/")).host;

// No icon lookup: Firefox has no favicon store an add-on can read. A tab
// whose icon Firefox already holds as a data: URL sends it in favIconUrl.
const bridge = createBridge(browser, send, () => Date.now(), async () => "", diskVersion);
bridge.attach();

function connect() {
  if (port) return;
  let p;
  try {
    p = browser.runtime.connectNative(HOST);
  } catch (e) {
    return reconnect.failed();
  }
  port = p;
  let greeted = false;
  p.onMessage.addListener((msg) => {
    reconnect.succeeded();
    // Not before the host answers, as in background.js.
    if (!greeted) { greeted = true; bridge.snapshot(); }
    bridge.handle(msg);
  });
  p.onDisconnect.addListener(() => {
    if (p.error) console.warn("[betterlink-tabs] host:", p.error.message);
    if (port !== p) return;
    port = null;
    reconnect.failed();
  });
  send({
    type: "hello",
    protocol: PROTOCOL,
    extension: browser.runtime.getManifest().version,
    ops: opsFor(browser),
    acts: actsFor(browser),
    userAgent: navigator.userAgent,
    brands: [],
    instance,
  });
}

connect();
