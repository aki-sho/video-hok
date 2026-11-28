export const PLAYBACK_RATES = [0.25, 0.5, 1, 1.5, 2];
export const MAX_QUEUE = 200;
export const clamp = (value, min, max) => Math.min(max, Math.max(min, value));
export const supportedFile = (file) => /\.(mp4|webm|mp3|wav)$/i.test(file.name);
export const fileExtension = (file) => file.name.split(".").pop().toUpperCase();
export const isAudio = (file) => /\.(mp3|wav)$/i.test(file.name);

export async function fileKey(file) {
  // A path is neither required nor stored. Different files with the same name
  // remain separate; reopening the same selection restores its position.
  const metadata = JSON.stringify([file.name, file.size, file.lastModified]);
  const digest = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(metadata));
  return Array.from(new Uint8Array(digest), (byte) => byte.toString(16).padStart(2, "0")).join("");
}

export function formatTime(seconds, precise = false) {
  if (!Number.isFinite(seconds)) return "00:00";
  const total = Math.max(0, Math.floor(seconds));
  const h = Math.floor(total / 3600);
  const m = Math.floor((total % 3600) / 60);
  const s = total % 60;
  const base = `${String(m).padStart(2, "0")}:${String(s).padStart(2, "0")}`;
  return (h ? `${h}:${base}` : base) + (precise ? `.${Math.floor(Math.max(0, seconds) % 1 * 10)}` : "");
}

export function formatSize(bytes) {
  return bytes < 1_048_576 ? `${Math.max(1, Math.round(bytes / 1024))} KB` : `${(bytes / 1_048_576).toFixed(1)} MB`;
}

export function rememberPosition(position, duration) {
  return Number.isFinite(position) && Number.isFinite(duration) && duration > 0
    && position >= 0.5 && position < duration - 1;
}

export function resumePosition(entry, duration) {
  if (!entry || !rememberPosition(entry.position, duration)
    || !Number.isFinite(entry.duration) || Math.abs(entry.duration - duration) > 1) return 0;
  return entry.position;
}

export function validLoop(a, b, duration) {
  return Number.isFinite(a) && Number.isFinite(b) && Number.isFinite(duration)
    && a >= 0 && b - a >= 0.25 && b <= duration;
}

export function adjacentIndex(current, direction, length) {
  const next = current + direction;
  return current >= 0 && next >= 0 && next < length ? next : -1;
}
