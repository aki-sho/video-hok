// Desktop integration test: no external packages or media downloads required.
// Run after a portable debug build, or supply an EXE path.
import assert from "node:assert/strict";
import { spawn, execFileSync } from "node:child_process";
import { createServer } from "node:net";
import { mkdirSync, mkdtempSync, copyFileSync, writeFileSync, readFileSync, existsSync, realpathSync, utimesSync } from "node:fs";
import { rm } from "node:fs/promises";
import { resolve, join, sep } from "node:path";

const root = resolve(import.meta.dirname, "..");
const executable = resolve(process.argv[2] ?? join(root, "src-tauri/target/debug/video-hok.exe"));
assert.ok(existsSync(executable), "Build the portable executable before running test:player.");
const testRoot = join(root, ".release-test");
mkdirSync(testRoot, { recursive: true });
assert.ok(realpathSync(testRoot).startsWith(realpathSync(root) + sep));
const fixture = mkdtempSync(join(testRoot, "player-"));
const testExe = join(fixture, "Video HOK.exe");
copyFileSync(executable, testExe);
const artifacts = join(root, "artifacts");
mkdirSync(artifacts, { recursive: true });
const firstName = "01 - Blue hour.wav";
const secondName = "02 - After the rain.wav";

function wav(seconds) {
  const data = Buffer.alloc(44 + seconds * 16000);
  data.write("RIFF", 0); data.writeUInt32LE(data.length - 8, 4); data.write("WAVEfmt ", 8);
  data.writeUInt32LE(16, 16); data.writeUInt16LE(1, 20); data.writeUInt16LE(1, 22);
  data.writeUInt32LE(8000, 24); data.writeUInt32LE(16000, 28); data.writeUInt16LE(2, 32);
  data.writeUInt16LE(16, 34); data.write("data", 36); data.writeUInt32LE(data.length - 44, 40);
  return data;
}
writeFileSync(join(fixture, firstName), wav(12));
writeFileSync(join(fixture, secondName), wav(16));
writeFileSync(join(fixture, "unsupported.txt"), "This is not media.");
const delay = (ms) => new Promise((resolve) => setTimeout(resolve, ms));
let app, socket, exitPromise, evaluate, call;
let id = 0;
const pending = new Map();
const errors = [];

async function until(check, message, timeout = 12000) {
  const end = Date.now() + timeout;
  while (Date.now() < end) { if (await check()) return; await delay(100); }
  throw new Error(message);
}

async function launch() {
  const server = createServer();
  await new Promise((resolve) => server.listen(0, "127.0.0.1", resolve));
  const port = server.address().port;
  await new Promise((resolve) => server.close(resolve));
  app = spawn(testExe, [], { cwd: fixture, windowsHide: true, stdio: "ignore", env: {
    ...process.env, APPDATA: join(fixture, "AppData"), WEBVIEW2_ADDITIONAL_BROWSER_ARGUMENTS: `--remote-debugging-port=${port}`,
  } });
  exitPromise = new Promise((resolve, reject) => { app.once("exit", resolve); app.once("error", reject); });
  let page;
  await until(async () => {
    try {
      const pages = await (await fetch(`http://127.0.0.1:${port}/json/list`)).json();
      page = pages.find((entry) => entry.type === "page" && entry.url.includes("tauri.localhost"));
      return Boolean(page);
    } catch { return false; }
  }, "The packaged WebView did not start.", 20000);
  socket = new WebSocket(page.webSocketDebuggerUrl);
  await new Promise((resolve, reject) => { socket.addEventListener("open", resolve, { once: true }); socket.addEventListener("error", reject, { once: true }); });
  socket.addEventListener("message", ({ data }) => {
    const result = JSON.parse(data);
    if (result.method === "Runtime.exceptionThrown") errors.push(result.params.exceptionDetails);
    const request = pending.get(result.id);
    if (request) { pending.delete(result.id); result.error ? request.reject(result.error) : request.resolve(result.result); }
  });
  call = (method, params = {}) => new Promise((resolve, reject) => {
    const requestId = ++id;
    const timer = setTimeout(() => { pending.delete(requestId); reject(new Error(`CDP timeout: ${method}`)); }, 15000);
    pending.set(requestId, { resolve: (value) => { clearTimeout(timer); resolve(value); }, reject: (error) => { clearTimeout(timer); reject(error); } });
    socket.send(JSON.stringify({ id: requestId, method, params }));
  });
  evaluate = async (source) => {
    const expression = typeof source === "function" ? `(${source})()` : source;
    const result = await call("Runtime.evaluate", { expression, awaitPromise: true, returnByValue: true, userGesture: true });
    if (result.exceptionDetails) throw new Error(JSON.stringify(result.exceptionDetails));
    return result.result.value;
  };
  await call("Runtime.enable");
  await until(() => evaluate(() => Boolean(window.__TAURI__?.core?.invoke) && document.querySelector("#volume")?.disabled === false && document.querySelector("#playPause")?.hasAttribute("aria-label")), "The app did not finish initializing.");
}

async function click(selector) {
  const bounds = await evaluate(`(() => { const e = document.querySelector(${JSON.stringify(selector)}); const r = e?.getBoundingClientRect(); return e && !e.disabled && r.width && r.height ? {x:r.x+r.width/2,y:r.y+r.height/2} : null; })()`);
  assert.ok(bounds, `Control is not available: ${selector}`);
  await call("Input.dispatchMouseEvent", { type: "mouseMoved", ...bounds });
  await call("Input.dispatchMouseEvent", { type: "mousePressed", button: "left", clickCount: 1, ...bounds });
  await call("Input.dispatchMouseEvent", { type: "mouseReleased", button: "left", clickCount: 1, ...bounds });
}

async function pick(names) {
  const { root: document } = await call("DOM.getDocument");
  const { nodeId } = await call("DOM.querySelector", { nodeId: document.nodeId, selector: "#fileInput" });
  await call("DOM.setFileInputFiles", { nodeId, files: names.map((name) => join(fixture, name)) });
}

async function seek(time) {
  await evaluate(`(() => { const p = document.querySelector('#player'); p.pause(); p.currentTime = ${time}; })()`);
  await until(() => evaluate(`Math.abs(document.querySelector('#player').currentTime - ${time}) < .1 && !document.querySelector('#player').seeking`), "Seeking did not finish.");
}

async function screenshot(name, width, height) {
  await call("Emulation.setDeviceMetricsOverride", { width, height, deviceScaleFactor: 1, mobile: false });
  await delay(150);
  const layout = await evaluate(() => {
    const footer = document.querySelector(".controls").getBoundingClientRect();
    return { overflow: document.documentElement.scrollWidth > innerWidth, footerVisible: footer.bottom <= innerHeight + 1 && footer.top >= 0,
      buttonsFit: ["#playPause", "#fullscreen", "#markA", "#markB"].every((s) => { const r = document.querySelector(s).getBoundingClientRect(); return r.x >= 0 && r.right <= innerWidth + 1; }) };
  });
  assert.deepEqual(layout, { overflow: false, footerVisible: true, buttonsFit: true });
  const result = await call("Page.captureScreenshot", { format: "png", captureBeyondViewport: false });
  writeFileSync(join(artifacts, name), Buffer.from(result.data, "base64"));
}

async function closeApp() {
  // Send the ordinary Windows close request, exercising the app's save-before-close handler.
  execFileSync("powershell.exe", ["-NoProfile", "-Command", `(Get-Process -Id ${app.pid}).CloseMainWindow() | Out-Null`], { windowsHide: true });
  await Promise.race([exitPromise, delay(10000).then(() => { throw new Error("The close handler did not finish."); })]);
  socket.close(); socket = null; app = null;
}

async function key(key, code, windowsVirtualKeyCode, modifiers = 0) {
  const options = { key, code, windowsVirtualKeyCode, modifiers };
  await call("Input.dispatchKeyEvent", { type: "rawKeyDown", ...options });
  await call("Input.dispatchKeyEvent", { type: "keyUp", ...options });
}

async function cleanFixture() {
  const resolved = realpathSync(fixture);
  assert.ok(resolved.startsWith(realpathSync(testRoot) + sep));
  try {
    await rm(resolved, { recursive: true, force: true, maxRetries: 6, retryDelay: 250 });
    return;
  } catch {
    // Terminate only WebView children that refer to this exact test data profile.
    const command = [
      "$folder=(Resolve-Path -LiteralPath $env:VIDEO_HOK_TEST_FIXTURE).Path.TrimEnd('\\')+'\\'",
      'Get-CimInstance Win32_Process -Filter "Name=\'msedgewebview2.exe\'" -ErrorAction SilentlyContinue |',
      'Where-Object { $_.CommandLine -and $_.CommandLine.IndexOf($folder,[StringComparison]::OrdinalIgnoreCase) -ge 0 } |',
      'ForEach-Object { $p=Get-Process -Id $_.ProcessId -ErrorAction SilentlyContinue; if ($p) { Stop-Process -InputObject $p -Force -ErrorAction SilentlyContinue; [void]$p.WaitForExit(3000) } }',
    ].join("\n");
    try {
      execFileSync("powershell.exe", ["-NoProfile", "-Command", command], {
        timeout: 15000, windowsHide: true,
        env: { ...process.env, VIDEO_HOK_TEST_FIXTURE: resolved },
      });
    } catch (error) {
      console.warn("Could not wait for the test WebView processes:", error.message);
    }
    await rm(resolved, { recursive: true, force: true, maxRetries: 8, retryDelay: 300 });
  }
}

try {
  await launch();
  await screenshot("player-desktop.png", 960, 620);
  const drop = { items: [], files: [join(fixture, firstName), join(fixture, secondName)], dragOperationsMask: 1 };
  for (const type of ["dragEnter", "dragOver", "drop"]) await call("Input.dispatchDragEvent", { type, x: 300, y: 200, data: drop });
  await until(() => evaluate(() => document.querySelectorAll(".track-play").length === 2 && document.querySelector("#player").readyState >= 2), "Dropping multiple files did not populate the playlist.");
  assert.equal(await evaluate(() => document.querySelector("#fileName").textContent), firstName);
  await pick([firstName]);
  await delay(150);
  assert.equal(await evaluate(() => document.querySelectorAll(".track-play").length), 2, "Duplicate files entered the queue.");

  await seek(2);
  await click("#markA");
  await seek(4);
  await click("#markB");
  assert.equal(await evaluate(() => document.querySelector("#toggleLoop").getAttribute("aria-pressed")), "true");
  const loopState = await evaluate(async () => {
    const p = document.querySelector("#player"); p.currentTime = 3.95; await p.play();
    let maxPosition = 0;
    const start = performance.now();
    while (performance.now() - start < 450) {
      maxPosition = Math.max(maxPosition, p.currentTime);
      await new Promise((resolve) => setTimeout(resolve, 10));
    }
    return { position: p.currentTime, maxPosition, file: document.querySelector("#fileName").textContent };
  });
  assert.ok(loopState.position >= 2 && loopState.position < 3.1, "A–B did not wrap to A.");
  assert.ok(loopState.maxPosition < 4.1, "A–B overshot B by more than 100ms.");
  assert.equal(loopState.file, firstName);
  await click("#clearLoop");
  await seek(2); await click("#markA");
  await seek(12); await click("#markB");
  await evaluate(async () => { const p = document.querySelector("#player"); p.currentTime = 11.95; await p.play(); });
  await delay(500);
  assert.equal(await evaluate(() => document.querySelector("#fileName").textContent), firstName, "A–B at the media end advanced the playlist.");
  assert.ok(await evaluate(() => { const p = document.querySelector("#player"); return !p.paused && p.currentTime >= 2 && p.currentTime < 3.1; }), "A–B at the media end stopped playback.");
  await click("#clearLoop");
  await click("#nextTrack");
  await until(() => evaluate(`document.querySelector('#fileName').textContent === ${JSON.stringify(secondName)} && document.querySelector('#player').readyState >= 2`), "Next track failed.");
  assert.equal(await evaluate(() => document.querySelector("#pointA").textContent), "—:—");
  await click("#previousTrack");
  await until(() => evaluate(`document.querySelector('#fileName').textContent === ${JSON.stringify(firstName)} && document.querySelector('#player').readyState >= 2`), "Previous track failed.");
  await seek(11.8);
  await evaluate(() => document.querySelector("#player").play());
  await until(() => evaluate(`document.querySelector('#fileName').textContent === ${JSON.stringify(secondName)} && !document.querySelector('#player').paused`), "Ended did not continuously play the next file.");
  await seek(15.8);
  await evaluate(() => document.querySelector("#player").play());
  await until(() => evaluate(() => document.querySelector("#player").ended), "The last file did not stop at its end.");
  await seek(6);
  await evaluate(() => document.querySelector("#player").play());
  await delay(600);
  await closeApp();

  const historyPath = join(fixture, "video-hok-PortableData/data/playback-history.json");
  const saved = Object.values(JSON.parse(readFileSync(historyPath, "utf8")));
  assert.ok(saved.some((entry) => entry.position >= 6.3 && entry.duration === 16), "Closing did not flush the latest position.");
  await launch();
  await pick([secondName]);
  await until(() => evaluate(() => document.querySelector("#player").currentTime >= 6.3 && !document.querySelector("#resumeNotice").hidden), "Position was not restored after restarting the app.");
  await click("#restartPlayback");
  await until(() => evaluate(() => document.querySelector("#player").currentTime < 1), "Start over failed.");
  await seek(5);
  await click("#togglePlaylist");
  await until(() => evaluate(() => !document.querySelector("#clearHistory").disabled), "History was not saved.");
  await click("#clearHistory");
  await until(() => evaluate(async () => Object.keys(await window.__TAURI__.core.invoke("load_history")).length === 0), "History clear failed.");
  await evaluate(() => document.querySelector("#player").pause());
  await delay(200);
  assert.equal(await evaluate(async () => Object.keys(await window.__TAURI__.core.invoke("load_history")).length), 0, "Pausing resurrected cleared history.");
  await pick([firstName]);
  await until(() => evaluate(() => document.querySelectorAll(".track-play").length === 2), "Adding after restarting failed.");
  await until(() => evaluate(() => document.querySelector("#player").readyState >= 2), "The added file did not load.");
  await click("#playlistList li:first-child .track-remove");
  assert.equal(await evaluate(() => document.querySelector("#fileName").textContent), firstName);
  assert.equal(await evaluate(() => document.querySelectorAll(".track-play").length), 1);
  await click("#clearQueue");
  assert.equal(await evaluate(() => document.querySelector("#emptyState").hidden), false);
  await pick(["unsupported.txt"]);
  await delay(150);
  assert.equal(await evaluate(() => document.querySelectorAll(".track-play").length), 0);
  await pick([firstName, secondName]);
  await until(() => evaluate(() => document.querySelectorAll(".track-play").length === 2 && document.querySelector("#player").readyState >= 2), "Rebuilding the playlist failed.");
  await seek(2); await click("#markA");
  await seek(4); await click("#markB");
  await evaluate(() => { document.querySelector("#player").pause(); document.querySelector("#status").hidden = true; document.querySelector("#resumeNotice").hidden = true; });
  await screenshot("player-playlist.png", 960, 620);
  await screenshot("store-playlist.png", 1440, 900);
  await click("#showLegal");
  assert.equal(await evaluate(() => document.querySelector("#legalDialog").open), true);
  const legalFiles = ["EULA.txt", "LICENSE", "THIRD_PARTY_NOTICES.md",
    "docs/PRIVACY.ja.md", "docs/PRIVACY.en.md", "docs/SUPPORT.md"];
  for (const file of legalFiles) {
    const name = file.split("/").pop();
    const selector = `#legalMenu button[data-legal-document="${name}"]`;
    const expected = readFileSync(join(root, file), "utf8").replace(/^\uFEFF/, "");
    await click(selector);
    await until(() => evaluate(`document.querySelector("#legalText").textContent === ${JSON.stringify(expected)}`),
      `The packaged app did not display ${name} inside the dialog.`);
    assert.equal(await evaluate(() => document.querySelector("#legalText").hidden), false);
    assert.equal(await evaluate(() => document.querySelector("#legalSources").hidden), name !== "THIRD_PARTY_NOTICES.md");
    await click("#backLegal");
    assert.equal(await evaluate(`document.activeElement.matches(${JSON.stringify(selector)})`), true);
  }
  assert.ok(await evaluate(() => document.querySelector("#legalSources").getAttribute("href").endsWith("-third-party-notices.zip")),
    "The packaged standalone EXE has no corresponding source archive.");
  await click("#closeLegal");
  await click("#closePlaylist");
  await screenshot("player-compact.png", 360, 420);
  await click("#togglePlaylist");
  assert.equal(await evaluate(() => document.activeElement.id), "closePlaylist");
  await key("Tab", "Tab", 9);
  assert.ok(await evaluate(() => document.querySelector("#playlistPanel").contains(document.activeElement)));
  await key("Escape", "Escape", 27);
  assert.equal(await evaluate(() => document.activeElement.id), "togglePlaylist");
  await click("#clearLoop");
  await evaluate(() => document.querySelector("#openFiles").focus());
  await key("a", "KeyA", 65);
  assert.notEqual(await evaluate(() => document.querySelector("#pointA").textContent), "—:—");
  await screenshot("player-wide.png", 1280, 720);
  await screenshot("store-player.png", 1440, 900);
  await click("#fullscreen");
  await until(() => evaluate(() => document.fullscreenElement?.id === "playerFrame"), "Fullscreen did not open.");
  await screenshot("player-fullscreen.png", 1280, 720);
  await click("#closeFullscreen");
  await until(() => evaluate(() => !document.fullscreenElement), "Fullscreen did not close.");

  for (const folder of ["first-copy", "second-copy"]) mkdirSync(join(fixture, folder));
  const identityNames = ["first-copy/collision.wav", "second-copy/collision.wav"];
  const sample = wav(12);
  writeFileSync(join(fixture, identityNames[0]), sample);
  sample.writeInt16LE(1000, 100);
  writeFileSync(join(fixture, identityNames[1]), sample);
  for (const name of identityNames) utimesSync(join(fixture, name), 1700000000, 1700000000);
  await pick(identityNames);
  await until(() => evaluate(() => document.querySelectorAll(".track-play").length === 4), "Equal metadata with different content was merged.");
  await evaluate(() => {
    const digest = crypto.subtle.digest.bind(crypto.subtle);
    crypto.subtle.digest = (...args) => {
      delete crypto.subtle.digest;
      return new Promise((resolve, reject) => {
        window.auditResumeDigest = () => digest(...args).then(resolve, reject);
      });
    };
  });
  await pick([firstName, secondName]);
  await until(() => evaluate(() => Boolean(window.auditResumeDigest)), "File add never reached its digest.");
  await evaluate(() => { if (document.querySelector("#playlistPanel").hidden) document.querySelector("#togglePlaylist").click(); });
  await click("#clearQueue");
  await evaluate(() => window.auditResumeDigest());
  await delay(180);
  assert.equal(await evaluate(() => document.querySelectorAll(".track-play").length), 0, "Clearing the queue did not cancel the pending add.");

  await evaluate(() => {
    const slider = document.querySelector("#volume");
    slider.value = "0.37";
    slider.dispatchEvent(new Event("input", { bubbles: true }));
  });

  const policy = await evaluate(async () => {
    window.__testViolations = [];
    document.addEventListener("securitypolicyviolation", (e) => window.__testViolations.push(e.effectiveDirective));
    const script = document.createElement("script"); script.textContent = "window.__testInjected = true"; document.head.append(script);
    try { await fetch("http://127.0.0.1:9/blocked"); } catch {}
    await new Promise((resolve) => setTimeout(resolve, 100));
    return { injected: window.__testInjected === true, violations: window.__testViolations };
  });
  assert.equal(policy.injected, false);
  assert.ok(policy.violations.includes("script-src-elem") && policy.violations.includes("connect-src"));
  assert.deepEqual(errors, [], "Unexpected JavaScript errors occurred.");
  await closeApp();
  await launch();
  await until(() => evaluate(() => document.querySelector("#volumeValue").textContent === "37"), "Settings were not restored after restart.");
  await closeApp();
  const configPath = join(fixture, "video-hok-PortableData/config.json");
  writeFileSync(configPath, "{");
  await launch();
  await until(() => evaluate(() => document.querySelector("#status").textContent.includes("バックアップ")), "Failed settings recovery was not reported.");
  await closeApp();
  assert.equal(readFileSync(configPath, "utf8"), "{", "Closing overwrote a damaged settings file.");
  console.log("Player integration passed: playback, history, focus, file identity, queue cancellation, settings recovery, layout, fullscreen, and CSP.");
  console.log(`Screenshots: ${artifacts}`);
} catch (error) {
  if (socket?.readyState === 1) {
    try { console.error(await evaluate(() => ({ title: document.title, text: document.body.innerText, mediaError: document.querySelector("#player")?.error?.message }))); } catch {}
  }
  throw error;
} finally {
  socket?.close();
  if (app) { app.kill(); await exitPromise.catch(() => {}); }
  try { await cleanFixture(); }
  catch (error) {
    console.error("Test cleanup did not finish. The isolated fixture was retained:", fixture, error.message);
    process.exitCode = 2;
  }
}
