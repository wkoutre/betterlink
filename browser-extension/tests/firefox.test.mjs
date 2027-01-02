// The Firefox and Zen add-on: its manifest, and what scripts/package-firefox.sh packs.
import { test } from "node:test";
import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { mkdtempSync, readFileSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const root = join(dirname(fileURLToPath(import.meta.url)), "..", "..");
const read = (p) => JSON.parse(readFileSync(join(root, p), "utf8"));
const chromium = read("browser-extension/manifest.json");
const firefox = read("browser-extension/firefox/manifest.json");

test("the add-on keeps the Chromium extension's version, icons and permissions", () => {
  assert.equal(firefox.version, chromium.version);
  assert.deepEqual(firefox.icons, chromium.icons);
  // Chrome's favicon store, Reading List and site settings Firefox has no
  // such thing for, and the add-on keeps nothing in storage (its id is its
  // moz-extension:// host; storage holds only the site rules contentSettings sets).
  const chromeOnly = ["favicon", "storage", "readingList", "contentSettings"];
  // Manifest V2 has no host_permissions: the pages the tab switcher pictures
  // (previews.js) are asked for among the permissions there.
  assert.deepEqual(firefox.permissions, [...chromium.permissions.filter((p) => !chromeOnly.includes(p)), ...chromium.host_permissions]);
});

test("the add-on id is the one betterlink's helper file allows", () => {
  const swift = readFileSync(join(root, "Sources/TabSyncCore/HostRegistration.swift"), "utf8");
  assert.ok(swift.includes(`geckoId = "${firefox.browser_specific_settings.gecko.id}"`));
  // A persistent page: Firefox keeps it running while the browser does.
  assert.equal(firefox.background.persistent, true);
});

test("the package holds the manifest, the background page, the shared scripts and the icons", () => {
  const out = mkdtempSync(join(tmpdir(), "bl-xpi-"));
  try {
    const xpi = execFileSync(join(root, "scripts/package-firefox.sh"), [out], {
      encoding: "utf8", env: { ...process.env, AMO_JWT_ISSUER: "", AMO_JWT_SECRET: "" },
    }).trim();
    assert.equal(xpi, join(out, `betterlink-tabs-firefox-${firefox.version}.xpi`));
    const names = execFileSync("unzip", ["-Z1", xpi], { encoding: "utf8" }).trim().split("\n").filter((n) => !n.endsWith("/")).sort();
    assert.deepEqual(names, [
      "acts.js", "bridge.js", "firefox/background.html", "firefox/firefox-background.js",
      "icons/128.png", "icons/16.png", "icons/32.png", "icons/48.png", "manifest.json", "previews.js", "reconnect.js",
    ]);
    assert.deepEqual(JSON.parse(execFileSync("unzip", ["-p", xpi, "manifest.json"], { encoding: "utf8" })), firefox);
    // The page loads the script the package has, which imports the shared files from the root.
    const page = execFileSync("unzip", ["-p", xpi, "firefox/background.html"], { encoding: "utf8" });
    assert.match(page, /src="firefox-background\.js"/);
    const script = execFileSync("unzip", ["-p", xpi, "firefox/firefox-background.js"], { encoding: "utf8" });
    assert.match(script, /from "\.\.\/bridge\.js"/);
    assert.match(script, /from "\.\.\/reconnect\.js"/);
  } finally {
    rmSync(out, { recursive: true, force: true });
  }
});

// The hello goes out as soon as the port opens. In a live test it never
// came: Firefox threw on the window events' filter, which stopped the page
// before its id was set, and the first tab event's connect() then threw
// building the hello.
test("the background page greets the host at once, with its version and a stable id", async () => {
  // Firefox's window events refuse a filter (Firefox 161, live).
  const listeners = () => ({ addListener(fn, filter) { if (filter !== undefined) throw new Error("Incorrect argument types"); }, removeListener() {} });
  const sent = [];
  const api = (name) => new Proxy({}, {
    get: (t, k) => (typeof k === "string" && k.startsWith("on") ? listeners() : async () => []),
  });
  const browser = new Proxy({
    runtime: {
      getManifest: () => ({ version: firefox.version }),
      getURL: (p) => "moz-extension://4d6f0c1e-1111-4222-8333-944455556666" + p,
      connectNative: () => ({ postMessage: (m) => sent.push(m), onMessage: listeners(), onDisconnect: listeners() }),
    },
    storage: { local: { get: () => new Promise(() => {}), set: () => new Promise(() => {}) } },
  }, { get: (t, k) => (k in t ? t[k] : (t[k] = api(k))) });
  globalThis.browser = browser;
  try {
    await import(join(root, "browser-extension/firefox/firefox-background.js") + "?greet");
    for (let i = 0; i < 20; i++) await new Promise((r) => setTimeout(r, 0));
    assert.deepEqual(sent.map((m) => m.type), ["hello"], "and reads no window before the host answers");
    assert.equal(sent[0].extension, firefox.version);
    assert.equal(sent[0].instance, "betterlink-instance-4d6f0c1e-1111-4222-8333-944455556666");
  } finally {
    delete globalThis.browser;
  }
});
