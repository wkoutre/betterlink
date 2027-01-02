// What the real-browser tests share: the built binaries, a temporary browser
// profile with the Tabs extension and its own NativeMessagingHosts file, the
// app's SyncHub (betterlink-tabs --json) and local pages. Nothing outside the
// temporary folders is touched.
import { spawn, execFileSync } from "node:child_process";
import { createHash } from "node:crypto";
import { existsSync, mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { createServer } from "node:http";
import { createRequire } from "node:module";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { crc32, deflateSync } from "node:zlib";

export const root = resolve(dirname(fileURLToPath(import.meta.url)), "../..");
const BIN = process.env.BETTERLINK_TABS_BIN || join(root, ".build/debug");
export const HOST = join(BIN, "betterlink-tabhost");
export const APP = join(BIN, "betterlink-tabs");
export const EXTENSION = join(root, "browser-extension");
export const version = JSON.parse(readFileSync(join(EXTENSION, "manifest.json"), "utf8")).version;

export let chromium = null;
try { ({ chromium } = createRequire(import.meta.url)("playwright")); } catch {}
const absent = !chromium ? "Playwright isn't installed (cd e2e/browser && npm ci)"
  : !existsSync(HOST) || !existsSync(APP) ? "build betterlink-tabhost and betterlink-tabs first" : false;
if (absent && process.env.BETTERLINK_BROWSER_E2E === "required") throw new Error(absent);
export const missing = absent;

// The id Chrome gives the unpacked extension: from the manifest's key.
export function extensionId() {
  const { key } = JSON.parse(readFileSync(join(EXTENSION, "manifest.json"), "utf8"));
  const hex = createHash("sha256").update(Buffer.from(key, "base64")).digest("hex").slice(0, 32);
  return [...hex].map((c) => String.fromCharCode(97 + parseInt(c, 16))).join("");
}

// A 16 by 16 PNG of one color.
function png(r, g, b) {
  const chunk = (type, data) => {
    const body = Buffer.concat([Buffer.from(type), data]);
    const size = Buffer.alloc(4), crc = Buffer.alloc(4);
    size.writeUInt32BE(data.length);
    crc.writeUInt32BE(crc32(body));
    return Buffer.concat([size, body, crc]);
  };
  const head = Buffer.from([0, 0, 0, 16, 0, 0, 0, 16, 8, 2, 0, 0, 0]);
  const row = Buffer.concat([Buffer.from([0]), ...Array(16).fill(Buffer.from([r, g, b]))]);
  return Buffer.concat([Buffer.from("89504e470d0a1a0a", "hex"), chunk("IHDR", head), chunk("IDAT", deflateSync(Buffer.concat(Array(16).fill(row)))), chunk("IEND", Buffer.alloc(0))]);
}

// Pages with titles, from 127.0.0.1. `/icon/…` has a site icon of its own
// (a red /read.png), and /unread.png is a blue one for it to change to.
export async function pages() {
  const icons = { "/read.png": png(220, 30, 30), "/unread.png": png(30, 30, 220) };
  const server = createServer((req, res) => {
    if (icons[req.url]) return res.writeHead(200, { "content-type": "image/png" }).end(icons[req.url]);
    if (req.url.startsWith("/icon/")) {
      res.writeHead(200, { "content-type": "text/html" });
      return res.end('<!doctype html><title>icon</title><link rel="icon" href="/read.png">');
    }
    res.writeHead(200, { "content-type": "text/html" });
    res.end(`<!doctype html><title>page ${req.url}</title><p>${req.url}`);
  });
  await new Promise((r) => server.listen(0, "127.0.0.1", r));
  return { server, url: (p) => `http://127.0.0.1:${server.address().port}${p}` };
}

// betterlink-tabs --json: the app's SyncHub, one JSON state per change.
export function startApp(sockets) {
  const app = spawn(APP, ["--json"], { env: { ...process.env, BETTERLINK_TABS_SOCKET_DIR: sockets }, stdio: ["pipe", "pipe", "inherit"] });
  const states = [];
  const waiters = [];
  let rest = "";
  app.stdout.on("data", (c) => {
    rest += c;
    let i;
    while ((i = rest.indexOf("\n")) >= 0) {
      const s = JSON.parse(rest.slice(0, i));
      rest = rest.slice(i + 1);
      if (!s.sessions) continue; // an answer or a picture, not a state
      states.push(s);
      if (process.env.DEBUG_E2E) console.error("state", JSON.stringify(s.sessions.map((x) => [x.instance, x.hasSnapshot, x.waitingOn])));
      for (const w of [...waiters]) if (w.pred(s)) { waiters.splice(waiters.indexOf(w), 1); w.resolve(s); }
    }
  });
  const until = (pred, label, ms = 10000) => new Promise((resolve, reject) => {
    if (states.length && pred(states.at(-1))) return resolve(states.at(-1));
    waiters.push({ pred, resolve });
    setTimeout(() => reject(new Error(`timed out waiting for: ${label}\nlast state: ${JSON.stringify(states.at(-1))}`)), ms).unref();
  });
  return { app, until, states, cmd: (line) => app.stdin.write(line + "\n") };
}

// A browser profile folder of its own, set up to start the real host, and
// the browser started on it with the extension loaded: the person's
// "install the extension in this profile".
export async function launchProfile(folder, sockets, name = "Chromium (test)") {
  mkdirSync(join(folder, "NativeMessagingHosts"), { recursive: true });
  writeFileSync(join(folder, "NativeMessagingHosts", "com.wkoutre.betterlink.tabs.json"), JSON.stringify({
    name: "com.wkoutre.betterlink.tabs",
    description: "betterlink tabs (test)",
    path: HOST,
    type: "stdio",
    allowed_origins: [`chrome-extension://${extensionId()}/`],
  }));
  const context = await chromium.launchPersistentContext(folder, {
    channel: "chromium", // the new headless mode, which runs extensions
    headless: process.env.HEADED !== "1",
    args: [`--disable-extensions-except=${EXTENSION}`, `--load-extension=${EXTENSION}`],
    env: { ...process.env, BETTERLINK_TABS_SOCKET_DIR: sockets, BETTERLINK_TABS_BROWSER_NAME: name },
  });
  const worker = context.serviceWorkers()[0] ?? await context.waitForEvent("serviceworker");
  const instance = async () => (await worker.evaluate(() => chrome.storage.local.get("betterlinkInstance"))).betterlinkInstance;
  return { context, worker, instance };
}

// What a test ends with. Each `later(step)` runs when the test is over, passed
// or failed, the last one first, and every one runs even when another throws.
// `t.after` runs them first to last and stops at one that throws: deleting the
// folder the browser still had open threw, so the browser was never closed and
// Node waited for it for ever.
export function teardown(t) {
  const steps = [];
  t.after(async () => {
    const problems = [];
    for (const step of steps.reverse()) {
      try { await step(); } catch (e) { problems.push(e); }
    }
    if (problems.length) throw problems[0];
  });
  return (step) => steps.push(step);
}

// Which profile folder under `dataFolder` the app finds `instance` in
// (ProfileLocator), or "" while it finds none.
export function locate(instance, dataFolder) {
  try { return execFileSync(APP, ["--locate", instance, dataFolder], { encoding: "utf8" }).trim(); } catch { return ""; }
}

export async function poll(fn, label, ms = 15000) {
  const end = Date.now() + ms;
  for (;;) {
    const v = await fn();
    if (v) return v;
    if (Date.now() > end) throw new Error(`timed out waiting for: ${label}`);
    await new Promise((r) => setTimeout(r, 200));
  }
}
