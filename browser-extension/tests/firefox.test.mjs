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
  // Chrome's favicon store is the one permission Firefox has no such thing for.
  assert.deepEqual(firefox.permissions, chromium.permissions.filter((p) => p !== "favicon"));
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
      "bridge.js", "firefox/background.html", "firefox/firefox-background.js",
      "icons/128.png", "icons/16.png", "icons/32.png", "icons/48.png", "manifest.json", "reconnect.js",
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
