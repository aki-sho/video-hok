import { test } from "node:test";
import assert from "node:assert/strict";
import { fileKey, legacyFileKey, supportedFile, resumePosition, rememberPosition, validLoop, adjacentIndex } from "../app/player-state.js";

test("reopening a file has the same key; same-name replacements do not share a position", async () => {
  const makeFile = (bytes, lastModified = 1000) => new File([bytes], "movie.mp4", { lastModified });
  const file = makeFile("abc");
  assert.equal(await fileKey(file), await fileKey(makeFile("abc")));
  assert.notEqual(await fileKey(file), await fileKey(makeFile("abcd")));
  assert.notEqual(await fileKey(file), await fileKey(makeFile("abc", 1001)));
  assert.equal(await legacyFileKey(file), await legacyFileKey(makeFile("abd")));
  assert.notEqual(await fileKey(file), await fileKey(makeFile("abd")));
  const large = new Uint8Array(4 * 1024 * 1024 + 1);
  const first = makeFile(large);
  large[large.length - 1] = 1;
  assert.notEqual(await fileKey(first), await fileKey(makeFile(large)));
  assert.match(await fileKey(file), /^[a-f0-9]{64}$/);
  await assert.rejects(fileKey(file, AbortSignal.abort()), { name: "AbortError" });
});
test("only the advertised media formats enter the queue", () => {
  for (const name of ["a.MP4", "a.webm", "a.mp3", "a.wav"]) assert.equal(supportedFile({ name }), true);
  for (const name of ["a.html", "a.mp4.exe", "a.txt", ""]) assert.equal(supportedFile({ name }), false);
});
test("resume rejects finished files, changed durations and corrupt numbers", () => {
  assert.equal(resumePosition({ position: 12.5, duration: 60 }, 60), 12.5);
  for (const entry of [{ position: 59.5, duration: 60 }, { position: -1, duration: 60 },
    { position: Infinity, duration: 60 }, { position: 12, duration: 30 }, { position: 12 }]) {
    assert.equal(resumePosition(entry, 60), 0);
  }
  assert.equal(rememberPosition(0, 60), false);
  assert.equal(rememberPosition(60, 60), false);
});
test("A–B requires ordered points within the current media", () => {
  assert.equal(validLoop(2, 5, 10), true);
  for (const [a, b] of [[null, null], [5, 2], [2, 2], [-1, 3], [2, 11], [2, Infinity], [2, 2.1]]) {
    assert.equal(validLoop(a, b, 10), false);
  }
});
test("continuous playback advances once and stops at the end of the list", () => {
  assert.equal(adjacentIndex(0, 1, 3), 1);
  assert.equal(adjacentIndex(1, -1, 3), 0);
  assert.equal(adjacentIndex(2, 1, 3), -1);
  assert.equal(adjacentIndex(-1, 1, 0), -1);
  assert.equal(adjacentIndex(0, -1, 3), -1);
});
