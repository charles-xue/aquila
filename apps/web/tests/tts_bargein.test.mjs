// Barge-in logic tests for the inline speakText() manager.
// Extracts the real functions from index.html so the test validates shipped code,
// not a reimplementation. Run: node --test apps/web/tests/tts_bargein.test.mjs
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import path from 'node:path';

const here = path.dirname(fileURLToPath(import.meta.url));
const html = readFileSync(path.join(here, '..', 'index.html'), 'utf8');

// Pull the barge-in block (declarations + helpers) out of the inline script.
const start = html.indexOf('let currentAudio = null;');
const end = html.indexOf('// Text to Speech');
assert.ok(start > 0 && end > start, 'barge-in block not found in index.html');
const block = html.slice(start, end);

// Minimal browser stubs.
class FakeAudio {
  constructor(url) { this.url = url; this.paused = false; this.currentTime = 0; this.onended = null; this.playCount = 0; }
  pause() { this.paused = true; }
  play() { this.playCount++; return Promise.resolve(); }
}
const created = [];
globalThis.Audio = class extends FakeAudio { constructor(url) { super(url); created.push(this); } };
globalThis.URL = { createObjectURL: (b) => `blob:${b}`, revokeObjectURL: (u) => { revoked.push(u); } };
const revoked = [];
let cancelCount = 0;
globalThis.synthesis = { cancel: () => { cancelCount++; } };
globalThis.console = console;

const factory = new Function('return (() => { ' + block + '\nreturn { stopSpeaking, playAudioBlob, stopAudio, get seq(){return speakSeq}, get audio(){return currentAudio} }; })()');
const api = factory();

test('newer playback stops the previous audio and revokes its URL', () => {
  api.playAudioBlob('A', api.seq);
  const first = api.audio;
  assert.equal(first.playCount, 1);
  api.playAudioBlob('B', api.seq);
  assert.equal(first.paused, true, 'previous audio paused');
  assert.ok(revoked.includes('blob:A'), 'previous blob URL revoked');
  assert.equal(api.audio.url, 'blob:B');
});

test('stale async result (superseded seq) is not played', () => {
  const before = created.length;
  const staleSeq = api.seq - 1;
  api.playAudioBlob('STALE', staleSeq);
  assert.equal(created.length, before, 'stale blob never became audio');
});

test('stopSpeaking cancels webspeech and bumps generation', () => {
  const seqBefore = api.seq;
  const cancelsBefore = cancelCount;
  api.stopSpeaking();
  assert.equal(api.seq, seqBefore + 1, 'generation invalidated');
  assert.equal(cancelCount, cancelsBefore + 1, 'webspeech cancelled');
  assert.equal(api.audio, null, 'audio stopped');
});

test('user recording triggers barge-in via recognition.onstart', () => {
  assert.match(html, /recognition\.onstart[\s\S]{0,200}stopSpeaking\(\)/,
    'recognition.onstart must call stopSpeaking()');
});
