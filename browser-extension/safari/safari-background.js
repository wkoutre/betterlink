// Safari's background page (persistent): the Tabs bridge over Safari's
// native messaging (link.js says how). bridge.js and reconnect.js are the
// Chromium extension's own files, copied in when the app is built.
import { createBridge } from "./bridge.js";
import { createLink, makeHello, safariApi } from "./safari/link.js";

const APP = "com.wkoutre.betterlink"; // Safari sends to the app this extension rides in, whatever this says

// A random id kept in this Safari profile's extension storage: one copy of
// the extension runs in each profile, and the app tells them apart by it.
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
let id = "";
instance.then((v) => { id = v; });

const api = safariApi(browser, browser.runtime.getURL("safari/placeholder.html"));

const link = createLink({
  sendNative: (body) => browser.runtime.sendNativeMessage(APP, body),
  instance,
  hello: () => makeHello({ version: browser.runtime.getManifest().version, userAgent: navigator.userAgent, instance: id, api }),
});

// No icons: Safari has no favicon store an extension can read. Pictures for
// the tab switcher, as in Chrome and Firefox (tabs.captureVisibleTab); link.js
// sends them on a lane of their own, so they never hold up a tab event.
const bridge = createBridge(api, link.send, () => Date.now(), async () => "", async () => "");
link.attach(bridge);
bridge.attach();

// The app's side: "host" when betterlink starts, "cmd" for a command.
let port = null;
function listen() {
  try {
    port = browser.runtime.connectNative(APP);
    port.onMessage.addListener((m) => { link.fromApp(m); });
    port.onDisconnect.addListener(() => { port = null; });
  } catch (e) {
    console.warn("[betterlink-tabs] native port:", e);
  }
}
listen();

// The instance id is needed in the hello.
instance.then(() => link.connect());
