// Pictures of the panel for the README, from the demo car ("Starlight").
//
// The panel is plain HTML/JS, so this loads windows/ui in a headless Chromium
// browser (Edge on Windows: the same engine as the app's WebView2) with a
// stand-in for the Tauri bridge: demo settings, no token, no Rust side. Only
// the map tiles and the car picture are downloaded.
//
//   node scripts/screenshots.mjs [outDir] [--dark] [--asleep]      (Node 22+)
//
// --asleep: only the Overview tab, with the car asleep (shows the Wake button), as windows-overview-asleep.png.
//
// outDir defaults to ../docs/screenshots. Set BROWSER to pick the browser.
import { spawn } from "node:child_process";
import { createServer } from "node:http";
import { cpSync, existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, extname, join, normalize, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const here = dirname(fileURLToPath(import.meta.url));
const args = process.argv.slice(2);
const dark = args.includes("--dark");
const asleep = args.includes("--asleep");
const outDir = resolve(args.find((a) => !a.startsWith("--")) ?? join(here, "../../docs/screenshots"));
const tabs = asleep ? ["overview"] : ["overview", "climate", "schedule", "history", "map"];

const browser = process.env.BROWSER || [
  "C:/Program Files (x86)/Microsoft/Edge/Application/msedge.exe",
  "C:/Program Files/Microsoft/Edge/Application/msedge.exe",
  "C:/Program Files/Google/Chrome/Application/chrome.exe",
  "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome",
  "/Applications/Microsoft Edge.app/Contents/MacOS/Microsoft Edge",
  "/usr/bin/google-chrome", "/usr/bin/chromium", "/usr/bin/chromium-browser",
].find((p) => existsSync(p));
if (!browser) { console.error("No Chromium browser found; set BROWSER."); process.exit(1); }
if (typeof WebSocket === "undefined") { console.error("Needs Node 22 or later (built-in WebSocket)."); process.exit(1); }
mkdirSync(outDir, { recursive: true });

// The bridge the panel expects from Tauri, answering as the Rust side would for the demo car.
const stub = (tab) => `
(() => {
  const settings = {
    backend: "demo", haUrl: "", vehiclePrefix: "", vehicleId: "", homeLat: "", homeLon: "",
    paintColor: "#5f6266", useRender: true, carModel: "my",
    paintCode: "PPSW", trimCode: "MTY48", wheelCode: "WY19P", interiorCode: "IPB7",
    panelShowRange: false, showMap: true, electricityRate: 0.15, currency: "$", homelinkRadius: 300,
    confirmUnlock: true, notifyChargeDone: false, notifyLeftOpen: false, notifyHotCabin: false,
    notifyDriving: false, hotCabinThreshold: 105, autostart: false,
  };
  const listeners = {};
  const answers = {
    get_settings: () => settings,
    save_settings: (a) => a.settings,
    has_token: () => false,
    history_load: () => "",
    geocode: () => "University Avenue",
  };
  window.Demo = { asleep: ${asleep} };     // demo.js keeps this flag
  window.__TAURI__ = {
    core: { invoke: async (cmd, a) => (answers[cmd] ? answers[cmd](a || {}) : null) },
    event: {
      listen: async (name, cb) => { (listeners[name] ||= []).push(cb); return () => {}; },
    },
  };
  // Panel open (polls and draws as when shown), then switch to the tab.
  window.addEventListener("load", () => setTimeout(() => {
    for (const cb of listeners.panel || []) cb({ payload: true });
    const b = [...document.querySelectorAll('[role="tab"]')].find((e) => e.textContent.trim().toLowerCase() === "${tab}");
    if (b) b.click();
  }, 300));
})();
`;

// Serve the panel over http (OpenStreetMap refuses tile requests with no referrer), drive the
// browser over its DevTools protocol for an exact 420×680 viewport, and save each tab.
const work = mkdtempSync(join(tmpdir(), "tesla-status-shots-"));
const root = join(work, "ui");
cpSync(join(here, "../ui"), root, { recursive: true });
writeFileSync(join(root, "index.html"), readFileSync(join(root, "index.html"), "utf8")
  .replace('<script src="map.js">', '<script src="preview-stub.js"></script>\n    <script src="map.js">'));
let currentTab = "overview";
const types = { ".html": "text/html", ".js": "text/javascript", ".css": "text/css", ".png": "image/png", ".svg": "image/svg+xml" };
const server = createServer((req, res) => {
  const path = decodeURIComponent(new URL(req.url, "http://x").pathname);
  if (path === "/preview-stub.js") { res.writeHead(200, { "content-type": "text/javascript" }); return res.end(stub(currentTab)); }
  const file = join(root, normalize(path === "/" ? "/index.html" : path));
  if (!file.startsWith(root) || !existsSync(file)) { res.writeHead(404); return res.end(); }
  res.writeHead(200, { "content-type": types[extname(file)] || "application/octet-stream" });
  res.end(readFileSync(file));
});
await new Promise((r) => server.listen(0, "127.0.0.1", r));
const base = `http://127.0.0.1:${server.address().port}/`;

const port = 9300 + Math.floor(Math.random() * 500);
const proc = spawn(browser, [
  "--headless=new", "--disable-gpu", "--hide-scrollbars", "--no-first-run", "--no-default-browser-check",
  `--remote-debugging-port=${port}`, `--user-data-dir=${join(work, "profile")}`, "about:blank",
], { stdio: "ignore" });
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

try {
  let target;
  for (let i = 0; i < 60 && !target; i++) {
    await sleep(500);
    try { target = (await (await fetch(`http://127.0.0.1:${port}/json/list`)).json()).find((t) => t.type === "page"); } catch {}
  }
  if (!target) throw new Error("the browser didn't start");
  const ws = new WebSocket(target.webSocketDebuggerUrl);
  await new Promise((r, j) => { ws.onopen = r; ws.onerror = j; });
  let id = 0;
  const waiting = new Map();
  ws.onmessage = (e) => {
    const m = JSON.parse(e.data);
    if (m.id && waiting.has(m.id)) { waiting.get(m.id)(m); waiting.delete(m.id); }
  };
  const cdp = (method, params = {}) => new Promise((r, j) => {
    const n = ++id;
    waiting.set(n, (m) => (m.error ? j(new Error(`${method}: ${m.error.message}`)) : r(m.result)));
    ws.send(JSON.stringify({ id: n, method, params }));
  });
  await cdp("Emulation.setDeviceMetricsOverride", { width: 420, height: 680, deviceScaleFactor: 1, mobile: false });
  await cdp("Emulation.setEmulatedMedia", { features: [{ name: "prefers-color-scheme", value: dark ? "dark" : "light" }] });
  for (const tab of tabs) {
    currentTab = tab;
    await cdp("Page.navigate", { url: base + "?" + tab });
    await sleep(6000);              // demo data, car picture, map tiles
    const { data } = await cdp("Page.captureScreenshot", { format: "png" });
    const out = join(outDir, `windows-${tab}${asleep ? "-asleep" : ""}${dark ? "-dark" : ""}.png`);
    writeFileSync(out, Buffer.from(data, "base64"));
    console.log(out);
  }
  ws.close();
} finally {
  proc.kill();
  server.close();
  await sleep(500);
  rmSync(work, { recursive: true, force: true });
}
