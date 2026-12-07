import { PLAYBACK_RATES, MAX_QUEUE, clamp, supportedFile, fileExtension, isAudio,
  fileKey, legacyFileKey, formatTime, formatSize, rememberPosition, resumePosition, validLoop, adjacentIndex } from "./player-state.js";

const invoke = window.__TAURI__?.core?.invoke;
const $ = (id) => document.getElementById(id);
const player = $("player");
const frame = $("playerFrame");
const fileInput = $("fileInput");
const playlistPanel = $("playlistPanel");
const narrowPlaylist = matchMedia("(max-width: 760px)");
const configControls = [$("volume"), $("mute"), $("playbackRate")];
const legalDialog = $("legalDialog");
const legalHeading = $("legalHeading");
const legalMenu = $("legalMenu");
const legalText = $("legalText");
const legalBack = $("backLegal");
const legalSources = $("legalSources");
const legalMenuTitle = legalHeading.textContent;
let legalSelection;
let config = { volume: 0.8, muted: false, playbackRate: 1 };
let history = {};
let historyUnavailable = false;
let queue = [];
let activeIndex = -1;
let activeUrl = null;
let pendingPlayback = false;
let seeking = false;
let loop = { a: null, b: null, enabled: false };
let loopSeeking = false;
let loopFrame = 0;
let suppressedHistoryKey = null;
let lastProgressSave = 0;
let historyWrites = Promise.resolve();
let configWrites = Promise.resolve();
let configRevision = 0;
let savedConfigRevision = 0;
let ingestion = Promise.resolve();
let ingestionAbort = new AbortController();
let configTimer;
let noticeTimer;
let toastTimer;
let inputIntent = "open";
let dragDepth = 0;
let closing = false;
let lastSaveWarning = 0;
let legacyResume = 0;

const currentTrack = () => queue[activeIndex];
const hasDuration = () => Boolean(currentTrack()) && Number.isFinite(player.duration) && player.duration > 0;
const setIcon = (element, name) => element.querySelector("use").setAttribute("href", `#i-${name}`);
const setPressed = (element, value) => element.setAttribute("aria-pressed", String(value));

function icon(name) {
  const svg = document.createElementNS("http://www.w3.org/2000/svg", "svg");
  svg.classList.add("icon");
  svg.setAttribute("aria-hidden", "true");
  const use = document.createElementNS(svg.namespaceURI, "use");
  use.setAttribute("href", `#i-${name}`);
  svg.append(use);
  return svg;
}

function hideResume() {
  clearTimeout(noticeTimer);
  $("resumeNotice").hidden = true;
  $("resumeLegacy").hidden = true;
  legacyResume = 0;
}

function notify(message) {
  hideResume();
  clearTimeout(toastTimer);
  $("status").textContent = message;
  $("status").hidden = false;
  toastTimer = setTimeout(() => { $("status").hidden = true; }, 4000);
}

function saveWarning(error) {
  console.error("Playback history could not be saved", error);
  if (performance.now() - lastSaveWarning > 5000 || !lastSaveWarning) {
    notify("再生位置を保存できませんでした。履歴の消去で初期化できます。");
    lastSaveWarning = performance.now();
  }
  historyUnavailable = true;
  updateHistoryButton();
}

function readBrowserState(key, fallback) {
  try { return JSON.parse(localStorage.getItem(key)) ?? fallback; } catch { return fallback; }
}

function writeConfig() {
  clearTimeout(configTimer);
  const revision = configRevision;
  const snapshot = { ...config };
  configWrites = configWrites.then(async () => {
    if (revision <= savedConfigRevision) return;
    if (invoke) await invoke("save_config", { config: snapshot });
    else localStorage.setItem("video-hok-config", JSON.stringify(snapshot));
    savedConfigRevision = revision;
  }).catch((error) => { console.error("Settings save failed", error); notify("設定を保存できませんでした。"); });
  return configWrites;
}

function scheduleConfigSave() {
  configRevision++;
  clearTimeout(configTimer);
  configTimer = setTimeout(writeConfig, 150);
}

function captureProgress() {
  const track = currentTrack();
  if (!track || !hasDuration() || track.key === suppressedHistoryKey) return null;
  return { key: track.key, position: clamp(player.currentTime, 0, player.duration), duration: player.duration };
}

function persistProgress(snapshot) {
  if (!snapshot) return historyWrites;
  const { key, position, duration } = snapshot;
  if (rememberPosition(position, duration)) {
    delete history[key];
    history[key] = { position, duration, updatedAt: Date.now() };
    if (Object.keys(history).length > MAX_QUEUE) {
      const oldest = Object.keys(history).filter((entry) => entry !== key)
        .sort((a, b) => (history[a].updatedAt ?? 0) - (history[b].updatedAt ?? 0))[0];
      delete history[oldest];
    }
  }
  else delete history[key];
  updateHistoryButton();
  historyWrites = historyWrites.then(async () => {
    if (invoke) await invoke("save_progress", snapshot);
    else localStorage.setItem("video-hok-history", JSON.stringify(history));
    historyUnavailable = false;
    updateHistoryButton();
  }).catch(saveWarning);
  lastProgressSave = performance.now();
  return historyWrites;
}

function saveProgress() {
  return closing ? historyWrites : persistProgress(captureProgress());
}

function updateHistoryButton() {
  $("clearHistory").disabled = !historyUnavailable && Object.keys(history).length === 0;
}

async function clearHistory() {
  const oldHistory = history;
  const oldSuppressed = suppressedHistoryKey;
  suppressedHistoryKey = currentTrack()?.key ?? null;
  history = {};
  hideResume();
  $("clearHistory").disabled = true;
  historyWrites = historyWrites.then(async () => {
    if (invoke) await invoke("clear_history");
    else localStorage.removeItem("video-hok-history");
    historyUnavailable = false;
    notify("保存した再生位置をすべて消去しました。");
  }).catch((error) => {
    history = oldHistory;
    suppressedHistoryKey = oldSuppressed;
    saveWarning(error);
  }).finally(updateHistoryButton);
  await historyWrites;
}

function updateVolumeUi() {
  $("volume").value = String(player.volume);
  $("volumeValue").textContent = String(Math.round(player.volume * 100));
  const muted = player.muted || player.volume === 0;
  setIcon($("mute"), muted ? "muted" : "volume");
  setPressed($("mute"), muted);
  $("mute").title = muted ? "ミュートを解除" : "ミュート";
  $("mute").setAttribute("aria-label", $("mute").title);
}

function applyConfig() {
  const volume = Number(config.volume);
  config.volume = Number.isFinite(volume) ? clamp(volume, 0, 1) : 0.8;
  config.playbackRate = PLAYBACK_RATES.includes(Number(config.playbackRate)) ? Number(config.playbackRate) : 1;
  config.muted = config.muted === true;
  player.volume = config.volume;
  player.muted = config.muted;
  player.defaultPlaybackRate = config.playbackRate;
  player.playbackRate = config.playbackRate;
  $("playbackRate").value = String(config.playbackRate);
  updateVolumeUi();
}

function updatePlayUi() {
  setIcon($("playPause"), player.paused ? "play" : "pause");
  $("playPause").title = player.paused ? "再生 (Space)" : "一時停止 (Space)";
  $("playPause").setAttribute("aria-label", player.paused ? "再生" : "一時停止");
  updateQueueState();
}

function updateSeek() {
  $("duration").textContent = formatTime(player.duration);
  $("seek").disabled = !hasDuration();
  if (!seeking) {
    $("currentTime").textContent = formatTime(player.currentTime);
    const value = hasDuration() ? Math.round(player.currentTime / player.duration * 10000) : 0;
    $("seek").value = String(value);
    $("seekProgress").value = value;
    $("seek").setAttribute("aria-valuetext", `${formatTime(player.currentTime)} / ${formatTime(player.duration)}`);
  }
}

function updateLoopUi() {
  for (const point of ["A", "B"]) {
    const value = loop[point.toLowerCase()];
    $("point" + point).textContent = value === null ? "—:—" : formatTime(value, true);
    $("mark" + point).classList.toggle("is-set", value !== null);
    $("mark" + point).disabled = !hasDuration();
  }
  $("toggleLoop").disabled = !validLoop(loop.a, loop.b, player.duration);
  $("clearLoop").disabled = loop.a === null && loop.b === null;
  setPressed($("toggleLoop"), loop.enabled);
  $("toggleLoop").title = loop.enabled ? "A–Bリピートを停止 (L)" : "A–Bリピートを開始 (L)";
}

function resetLoop() {
  loop = { a: null, b: null, enabled: false };
  loopSeeking = false;
  watchLoop();
  updateLoopUi();
}

function wrapLoop() {
  if (loop.enabled && !player.seeking && validLoop(loop.a, loop.b, player.duration) && player.currentTime >= loop.b) {
    const ended = player.ended;
    loopSeeking = true;
    player.currentTime = loop.a;
    if (ended) play();
  }
}

function watchLoop() {
  cancelAnimationFrame(loopFrame);
  loopFrame = 0;
  if (!loop.enabled || player.paused) return;
  const tick = () => {
    if (!loop.enabled || player.paused) { loopFrame = 0; return; }
    wrapLoop();
    loopFrame = requestAnimationFrame(tick);
  };
  loopFrame = requestAnimationFrame(tick);
}

function markPoint(point) {
  if (!hasDuration()) return;
  const time = clamp(player.currentTime, 0, player.duration);
  if (point === "a") {
    loop.a = time;
    if (!validLoop(loop.a, loop.b, player.duration)) { loop.b = null; loop.enabled = false; }
  } else {
    if (loop.a === null) { notify("先にA点を設定してください。"); return; }
    if (!validLoop(loop.a, time, player.duration)) { notify("B点はA点より0.25秒以上後に設定してください。"); return; }
    loop.b = time;
    loop.enabled = true;
    player.currentTime = loop.a;
  }
  watchLoop();
  updateLoopUi();
}

function toggleLoop() {
  if (!validLoop(loop.a, loop.b, player.duration)) return;
  loop.enabled = !loop.enabled;
  if (loop.enabled && (player.currentTime < loop.a || player.currentTime >= loop.b)) player.currentTime = loop.a;
  watchLoop();
  updateLoopUi();
}

function seekTo(time) {
  if (!hasDuration()) return;
  const start = loop.enabled ? loop.a : 0;
  const end = loop.enabled ? Math.max(loop.a, loop.b - 0.01) : player.duration;
  player.currentTime = clamp(time, start, end);
}

function play() {
  if (!currentTrack()) return;
  player.play().catch((error) => {
    if (error.name !== "AbortError" && error.name !== "NotAllowedError") notify("このファイルを再生できませんでした。");
    updatePlayUi();
  });
}

function togglePlayback() {
  if (!currentTrack()) { openPicker("open"); return; }
  if (player.paused) { if (player.ended) seekTo(loop.enabled ? loop.a : 0); play(); }
  else player.pause();
}

function updateTransport() {
  $("previousTrack").disabled = adjacentIndex(activeIndex, -1, queue.length) < 0;
  $("nextTrack").disabled = adjacentIndex(activeIndex, 1, queue.length) < 0;
  $("clearQueue").disabled = queue.length === 0;
}

function setPlaylistOpen(open, focus = false) {
  const modal = open && narrowPlaylist.matches && !document.fullscreenElement;
  const hadPanelFocus = playlistPanel.contains(document.activeElement);
  playlistPanel.hidden = !open;
  $("playlistBackdrop").hidden = !open;
  document.querySelector(".topbar").inert = modal;
  frame.inert = modal;
  if (modal) {
    playlistPanel.setAttribute("role", "dialog");
    playlistPanel.setAttribute("aria-modal", "true");
  } else {
    playlistPanel.removeAttribute("role");
    playlistPanel.removeAttribute("aria-modal");
  }
  $("togglePlaylist").setAttribute("aria-expanded", String(open));
  $("togglePlaylist").setAttribute("aria-label", open ? "プレイリストを閉じる" : "プレイリストを開く");
  if (open && (focus || (modal && !hadPanelFocus))) $("closePlaylist").focus();
  else if (!open && (focus || hadPanelFocus)) $("togglePlaylist").focus();
}

narrowPlaylist.addEventListener("change", () => setPlaylistOpen(!playlistPanel.hidden));

function updateQueueState() {
  $("playlistList").querySelectorAll("li").forEach((row, index) => {
    const active = index === activeIndex;
    row.classList.toggle("is-active", active);
    const button = row.querySelector(".track-play");
    if (active) button.setAttribute("aria-current", "true");
    else button.removeAttribute("aria-current");
    const order = row.querySelector(".track-order");
    order.replaceChildren(active ? icon(player.paused ? "pause" : "play") : document.createTextNode(String(index + 1).padStart(2, "0")));
  });
}

function renderQueue() {
  const fragment = document.createDocumentFragment();
  queue.forEach((track) => {
    const row = document.createElement("li");
    row.classList.toggle("is-error", Boolean(track.error));
    const button = document.createElement("button");
    button.className = "track-play";
    button.title = track.file.name;
    const order = document.createElement("span"); order.className = "track-order";
    const info = document.createElement("span"); info.className = "track-info";
    const title = document.createElement("span"); title.className = "track-title"; title.textContent = track.file.name;
    const meta = document.createElement("span"); meta.className = "track-meta";
    meta.textContent = track.error ? "再生できないファイル" : `${fileExtension(track.file)} · ${formatSize(track.file.size)}`;
    info.append(title, meta); button.append(order, info);
    button.addEventListener("click", () => loadTrack(queue.findIndex((item) => item.key === track.key)));
    const remove = document.createElement("button"); remove.className = "icon-button track-remove";
    remove.title = "リストから外す"; remove.setAttribute("aria-label", `${track.file.name}をリストから外す`); remove.append(icon("close"));
    remove.addEventListener("click", () => removeTrack(track.key));
    row.append(button, remove); fragment.append(row);
  });
  $("playlistList").replaceChildren(fragment);
  $("queueCount").textContent = String(queue.length);
  $("queueBadge").textContent = String(queue.length);
  $("queueBadge").hidden = queue.length === 0;
  $("queueEmpty").hidden = queue.length > 0;
  updateQueueState(); updateTransport();
}

function unloadTrack() {
  pendingPlayback = false;
  player.pause();
  player.removeAttribute("src");
  player.load();
  if (activeUrl) URL.revokeObjectURL(activeUrl);
  activeUrl = null;
  seeking = false;
  hideResume();
}

function resetPlayer() {
  unloadTrack();
  activeIndex = -1;
  $("fileName").textContent = "ファイルを選択してください";
  $("fileName").title = "";
  document.title = "Video HOK";
  $("emptyState").hidden = false;
  $("audioArtwork").hidden = true;
  $("fileDetails").hidden = true;
  frame.classList.remove("is-audio");
  resetLoop(); updateSeek(); updatePlayUi(); updateTransport();
}

function loadTrack(index, autoplay = true) {
  if (index < 0 || index >= queue.length) return;
  if (index === activeIndex && activeUrl) {
    if (autoplay) { if (player.ended) seekTo(0); play(); }
    return;
  }
  saveProgress();
  unloadTrack();
  activeIndex = index;
  suppressedHistoryKey = null;
  const track = currentTrack();
  track.error = false;
  activeUrl = URL.createObjectURL(track.file);
  pendingPlayback = autoplay;
  player.src = activeUrl;
  player.load();
  $("fileName").textContent = track.file.name;
  $("fileName").title = track.file.name;
  document.title = `${track.file.name} — Video HOK`;
  $("emptyState").hidden = true;
  $("audioArtwork").hidden = !isAudio(track.file);
  $("audioName").textContent = track.file.name;
  frame.classList.toggle("is-audio", isAudio(track.file));
  $("fileDetails").textContent = `${fileExtension(track.file)}  ·  ${formatSize(track.file.size)}`;
  $("fileDetails").hidden = false;
  $("status").hidden = true;
  resetLoop(); updateSeek(); updatePlayUi(); updateTransport(); updateQueueState();
}

function moveTrack(direction) {
  const index = adjacentIndex(activeIndex, direction, queue.length);
  if (index >= 0) loadTrack(index);
}

function removeTrack(key) {
  const index = queue.findIndex((track) => track.key === key);
  if (index < 0) return;
  const active = index === activeIndex;
  const wasPlaying = !player.paused;
  if (active) { saveProgress(); unloadTrack(); }
  queue.splice(index, 1);
  if (active) {
    activeIndex = -1;
    if (queue.length) loadTrack(Math.min(index, queue.length - 1), wasPlaying);
    else resetPlayer();
  } else if (index < activeIndex) activeIndex--;
  renderQueue();
}

function openPicker(intent) {
  inputIntent = intent;
  fileInput.click();
}

function addFiles(files, intent = "open") {
  const signal = ingestionAbort.signal;
  ingestion = ingestion.then(async () => {
    await ready;
    if (signal.aborted) return;
    const supported = Array.from(files).filter(supportedFile);
    if (!supported.length) { notify("MP4 / WebM / MP3 / WAVファイルを追加してください。"); return; }
    const candidates = new Map();
    for (const file of supported) {
      const key = await fileKey(file, signal);
      if (!candidates.has(key)) candidates.set(key, file);
      if (candidates.size > MAX_QUEUE) break;
    }
    if (signal.aborted || closing) return;

    const existing = new Map(queue.map((track, index) => [track.key, index]));
    let firstIndex = -1;
    let added = 0;
    let overflow = false;
    for (const [key, file] of candidates) {
      if (existing.has(key)) { if (firstIndex < 0) firstIndex = existing.get(key); continue; }
      if (queue.length >= MAX_QUEUE) { overflow = true; break; }
      const index = queue.length;
      queue.push({ file, key, error: false });
      existing.set(key, index);
      if (firstIndex < 0) firstIndex = index;
      added++;
    }
    renderQueue();
    if (queue.length > 1 && added > 1) setPlaylistOpen(true);
    if (firstIndex >= 0 && (intent === "open" || activeIndex < 0)) loadTrack(firstIndex);
    if (overflow) notify(`プレイリストには最大${MAX_QUEUE}件まで追加できます。`);
    else if (supported.length < files.length) notify("対応していない形式のファイルを除いて追加しました。");
    else if (!added && intent === "append") notify("選択したファイルはすでにリストにあります。");
  }).catch((error) => {
    if (signal.aborted) return;
    console.error("Could not add media", error);
    notify("ファイルを追加できませんでした。もう一度お試しください。");
  });
  return ingestion;
}

function updateFullscreen() {
  const fullscreen = document.fullscreenElement === frame;
  setIcon($("fullscreen"), fullscreen ? "exit-fullscreen" : "fullscreen");
  $("fullscreen").title = fullscreen ? "通常表示へ戻る (F)" : "フルスクリーン (F)";
  $("fullscreen").setAttribute("aria-label", fullscreen ? "通常表示へ戻る" : "フルスクリーン");
}

async function toggleFullscreen() {
  try {
    if (document.fullscreenElement) await document.exitFullscreen();
    else await frame.requestFullscreen();
  } catch { notify("フルスクリーンに切り替えられませんでした。"); }
}

async function loadPreferences() {
  configControls.forEach((control) => { control.disabled = true; });
  const results = await Promise.allSettled([
    invoke ? invoke("load_config") : Promise.resolve(readBrowserState("video-hok-config", config)),
    invoke ? invoke("load_history") : Promise.resolve(readBrowserState("video-hok-history", {}))
  ]);
  if (results[0].status === "fulfilled") {
    const saved = results[0].value;
    config = { ...config, ...(invoke ? saved.config : saved) };
    if (invoke && saved.warning) notify(saved.warning);
  } else {
    notify("設定を読み込めませんでした。既定値で起動しました。");
  }
  if (results[1].status === "fulfilled") history = results[1].value;
  else { historyUnavailable = true; notify("再生履歴を読み込めませんでした。履歴の消去で初期化できます。"); }
  applyConfig(); updateHistoryButton();
  configControls.forEach((control) => { control.disabled = false; });
}
function showLegalMenu() {
  const previous = legalSelection;
  legalSelection = undefined;
  legalHeading.textContent = legalMenuTitle;
  legalMenu.hidden = false;
  legalText.hidden = true;
  legalBack.hidden = true;
  legalSources.hidden = true;
  if (legalDialog.open) previous?.focus();
}

async function showLegalDocument(button) {
  legalSelection = button;
  legalHeading.textContent = button.textContent;
  legalMenu.hidden = true;
  legalText.textContent = "読み込み中…";
  legalText.lang = button.lang || "ja";
  legalText.hidden = false;
  legalText.scrollTop = 0;
  legalBack.hidden = false;
  legalSources.hidden = button.dataset.legalDocument !== "THIRD_PARTY_NOTICES.md";
  legalText.focus();

  let text;
  try {
    const { default: documents } = await import("./legal-documents.js");
    text = documents[button.dataset.legalDocument];
  } catch (error) {
    console.error("Could not load the packaged legal documents", error);
  }
  if (legalDialog.open && legalSelection === button) {
    legalText.textContent = text ?? "資料を表示できませんでした。";
  }
}

const ready = loadPreferences();

$("openFiles").addEventListener("click", () => openPicker("open"));
$("emptyOpen").addEventListener("click", () => openPicker("open"));
$("addFiles").addEventListener("click", () => openPicker("append"));
fileInput.addEventListener("change", () => { const files = Array.from(fileInput.files ?? []); fileInput.value = ""; if (files.length) addFiles(files, inputIntent); });
$("togglePlaylist").addEventListener("click", () => setPlaylistOpen(playlistPanel.hidden));
$("closePlaylist").addEventListener("click", () => setPlaylistOpen(false, true));
$("playlistBackdrop").addEventListener("click", () => setPlaylistOpen(false, true));
$("showLegal").addEventListener("click", () => {
  showLegalMenu();
  legalDialog.showModal();
});
legalMenu.addEventListener("click", (event) => {
  const button = event.target.closest("button[data-legal-document]");
  if (button) void showLegalDocument(button);
});
legalBack.addEventListener("click", showLegalMenu);
$("closeLegal").addEventListener("click", () => legalDialog.close());
$("clearQueue").addEventListener("click", () => {
  ingestionAbort.abort();
  ingestionAbort = new AbortController();
  saveProgress();
  queue = [];
  resetPlayer();
  renderQueue();
});
$("clearHistory").addEventListener("click", clearHistory);
$("previousTrack").addEventListener("click", () => moveTrack(-1));
$("nextTrack").addEventListener("click", () => moveTrack(1));
$("playPause").addEventListener("click", togglePlayback);
$("markA").addEventListener("click", () => markPoint("a"));
$("markB").addEventListener("click", () => markPoint("b"));
$("toggleLoop").addEventListener("click", toggleLoop);
$("clearLoop").addEventListener("click", resetLoop);
$("restartPlayback").addEventListener("click", () => { resetLoop(); seekTo(0); hideResume(); saveProgress(); });
$("resumeLegacy").addEventListener("click", () => {
  if (!legacyResume) return;
  resetLoop();
  seekTo(legacyResume);
  hideResume();
});
$("fullscreen").addEventListener("click", toggleFullscreen);
$("closeFullscreen").addEventListener("click", toggleFullscreen);
player.addEventListener("click", togglePlayback);
player.addEventListener("dblclick", toggleFullscreen);

$("seek").addEventListener("input", () => {
  seeking = true;
  const fraction = Number($("seek").value) / 10000;
  $("currentTime").textContent = formatTime(fraction * player.duration);
  $("seekProgress").value = Number($("seek").value);
});
$("seek").addEventListener("change", () => { seekTo(Number($("seek").value) / 10000 * player.duration); seeking = false; updateSeek(); });
$("volume").addEventListener("input", () => {
  player.volume = Number($("volume").value);
  if (player.volume > 0) player.muted = false;
  config.volume = player.volume; config.muted = player.muted;
  updateVolumeUi(); scheduleConfigSave();
});
$("mute").addEventListener("click", () => { player.muted = !player.muted; config.muted = player.muted; updateVolumeUi(); scheduleConfigSave(); });
$("playbackRate").addEventListener("change", () => {
  config.playbackRate = Number($("playbackRate").value);
  player.defaultPlaybackRate = config.playbackRate;
  player.playbackRate = config.playbackRate;
  scheduleConfigSave();
});

document.addEventListener("dragenter", (event) => {
  if (Array.from(event.dataTransfer?.types ?? []).includes("Files")) { event.preventDefault(); dragDepth++; $("dropOverlay").hidden = false; }
});
document.addEventListener("dragover", (event) => { event.preventDefault(); if (event.dataTransfer) event.dataTransfer.dropEffect = "copy"; });
document.addEventListener("dragleave", () => { dragDepth = Math.max(0, dragDepth - 1); if (!dragDepth) $("dropOverlay").hidden = true; });
document.addEventListener("drop", (event) => {
  event.preventDefault(); dragDepth = 0; $("dropOverlay").hidden = true;
  const files = Array.from(event.dataTransfer?.files ?? []);
  if (files.length) addFiles(files, event.target.closest?.("#playlistPanel") ? "append" : "open");
});
window.addEventListener("blur", () => { dragDepth = 0; $("dropOverlay").hidden = true; });

document.addEventListener("keydown", (event) => {
  if (legalDialog.open || event.isComposing) return;
  const key = event.key.toLowerCase();
  if (key === "escape" && !playlistPanel.hidden && !document.fullscreenElement) {
    event.preventDefault();
    setPlaylistOpen(false, true);
    return;
  }
  if (playlistPanel.hasAttribute("aria-modal")) {
    if (key === "tab") {
      const buttons = [...playlistPanel.querySelectorAll("button:not(:disabled)")];
      const first = buttons[0];
      const last = buttons.at(-1);
      if (event.shiftKey ? document.activeElement === first : document.activeElement === last) {
        event.preventDefault();
        (event.shiftKey ? last : first).focus();
      }
    }
    return;
  }
  if ((event.ctrlKey || event.metaKey) && key === "o") {
    event.preventDefault();
    if (!event.repeat) openPicker("open");
    return;
  }
  if (event.altKey || event.ctrlKey || event.metaKey || event.target.closest?.("select,textarea,input:not([type=range]),[contenteditable='true']")) return;
  if ((key === " " || key.startsWith("arrow")) && event.target.closest?.("button,input")) return;
  if (event.repeat && ["a", "b", "l", "f"].includes(key)) return;
  if ([" ", "arrowright", "arrowleft", "arrowup", "arrowdown", "a", "b", "l", "f"].includes(key)) event.preventDefault();
  if (key === " " && !event.repeat) togglePlayback();
  else if (key === "arrowright") seekTo(player.currentTime + 5);
  else if (key === "arrowleft") seekTo(player.currentTime - 5);
  else if (key === "arrowup" || key === "arrowdown") {
    player.volume = clamp(Math.round(player.volume * 100) + (key === "arrowup" ? 1 : -1), 0, 100) / 100;
    player.muted = false; config.volume = player.volume; config.muted = false; updateVolumeUi(); scheduleConfigSave();
  } else if (key === "a" || key === "b") markPoint(key);
  else if (key === "l") toggleLoop();
  else if (key === "f") toggleFullscreen();
});

player.addEventListener("loadedmetadata", async () => {
  if (!currentTrack() || player.currentSrc !== activeUrl) return;
  const track = currentTrack();
  applyConfig();
  const position = resumePosition(history[track.key], player.duration);
  if (position > 0) {
    player.currentTime = position;
    $("resumeText").textContent = `${formatTime(position)} から再開`;
    $("resumeNotice").hidden = false;
    noticeTimer = setTimeout(hideResume, 6500);
  }
  updateSeek(); updateLoopUi();
  if (pendingPlayback) { pendingPlayback = false; play(); }
  if (position || !Object.keys(history).length) return;
  try {
    const oldKey = await legacyFileKey(track.file);
    if (currentTrack() !== track || closing || suppressedHistoryKey === track.key) return;
    const oldPosition = resumePosition(history[oldKey], player.duration);
    if (!oldPosition) return;
    legacyResume = oldPosition;
    $("resumeText").textContent = `以前の履歴候補 ${formatTime(oldPosition)}`;
    $("resumeLegacy").hidden = false;
    $("resumeNotice").hidden = false;
  } catch (error) {
    console.warn("Legacy position could not be checked", error);
  }
});
player.addEventListener("timeupdate", () => {
  // Keep a timeupdate fallback when the window is in the background; the frame
  // watcher checks the visible player's B boundary without a 250ms event delay.
  wrapLoop();
  updateSeek();
  if (!player.paused && performance.now() - lastProgressSave >= 5000) saveProgress();
});
player.addEventListener("seeked", () => { updateSeek(); if (loopSeeking) loopSeeking = false; else saveProgress(); });
player.addEventListener("play", () => { updatePlayUi(); watchLoop(); });
player.addEventListener("pause", () => { updatePlayUi(); watchLoop(); saveProgress(); });
player.addEventListener("volumechange", updateVolumeUi);
player.addEventListener("ended", () => {
  if (loop.enabled && validLoop(loop.a, loop.b, player.duration)) { player.currentTime = loop.a; play(); return; }
  saveProgress();
  moveTrack(1);
  updatePlayUi();
});
player.addEventListener("error", () => {
  if (!currentTrack() || !player.getAttribute("src")) return;
  currentTrack().error = true; pendingPlayback = false;
  notify("このファイルを再生できません。形式やファイルの破損を確認してください。");
  renderQueue(); updatePlayUi();
});
document.addEventListener("fullscreenchange", () => {
  updateFullscreen();
  setPlaylistOpen(!playlistPanel.hidden);
});
document.addEventListener("visibilitychange", () => { if (document.hidden) saveProgress(); });
window.addEventListener("pagehide", saveProgress);

await ready;
renderQueue(); updatePlayUi(); updateSeek(); updateLoopUi(); updateFullscreen();

if (window.__TAURI__?.window) {
  try {
    const appWindow = window.__TAURI__.window.getCurrentWindow();
    await appWindow.onCloseRequested(async (event) => {
      event.preventDefault();
      if (closing) return;
      const snapshot = captureProgress();
      closing = true; player.pause();
      ingestionAbort.abort();
      await Promise.all([persistProgress(snapshot), writeConfig()]);
      try { await appWindow.destroy(); }
      catch (error) { closing = false; console.error("Could not close window", error); notify("終了できませんでした。もう一度お試しください。"); }
    });
  } catch (error) { console.error("Could not listen for window close", error); }
}
