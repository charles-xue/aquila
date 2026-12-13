import assert from 'node:assert/strict'
import { spawnSync } from 'node:child_process'
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { fileURLToPath } from 'node:url'
import test from 'node:test'
import {
  CHUNK_BYTES,
  computeHotwordHitRate,
  detectSpeechOnsetMs,
  parseMetricXJsonl,
  parsePcm16Wav,
  parseXCometJson,
  pcm16Rms,
  percentile,
  renderMarkdownReport,
} from './benchmark-lib.mjs'

function makeWav(pcmSamples, sampleRate = 16_000, channels = 1, bitsPerSample = 16) {
  const dataLen = pcmSamples.length * 2
  const buf = Buffer.alloc(44 + dataLen)
  buf.write('RIFF', 0)
  buf.writeUInt32LE(36 + dataLen, 4)
  buf.write('WAVE', 8)
  buf.write('fmt ', 12)
  buf.writeUInt32LE(16, 16)
  buf.writeUInt16LE(1, 20)
  buf.writeUInt16LE(channels, 22)
  buf.writeUInt32LE(sampleRate, 24)
  buf.writeUInt32LE(sampleRate * channels * (bitsPerSample / 8), 28)
  buf.writeUInt16LE(channels * (bitsPerSample / 8), 32)
  buf.writeUInt16LE(bitsPerSample, 34)
  buf.write('data', 36)
  buf.writeUInt32LE(dataLen, 40)
  for (let i = 0; i < pcmSamples.length; i += 1) {
    buf.writeInt16LE(pcmSamples[i], 44 + i * 2)
  }
  return buf
}

test('parsePcm16Wav validates 16kHz mono PCM16 and rejects invalid rates', () => {
  const wav = makeWav(new Int16Array(16_000))
  const parsed = parsePcm16Wav(wav)
  assert.equal(parsed.sampleRate, 16_000)
  assert.equal(parsed.channels, 1)
  assert.equal(parsed.durationSec, 1)
  assert.equal(parsed.pcmBytes.byteLength, 32_000)

  assert.throws(() => parsePcm16Wav(makeWav(new Int16Array(160), 44_100)), /Expected 16000 Hz/)
  assert.throws(() => parsePcm16Wav(Buffer.from('not a wav')), /too short/)
})

test('detectSpeechOnsetMs skips leading silence frames and finds speech onset', () => {
  // 2 silent 100ms chunks (3200 samples), then loud speech on chunk index 2 (200ms).
  const samples = new Int16Array(4_800)
  for (let i = 3_200; i < 4_800; i += 1) samples[i] = 4_000
  const bytes = new Uint8Array(samples.buffer)
  assert.equal(bytes.byteLength, CHUNK_BYTES * 3)
  assert.equal(pcm16Rms(bytes.subarray(0, CHUNK_BYTES)), 0)
  assert.equal(detectSpeechOnsetMs(bytes), 200)
})

test('percentile and hotword hit rate calculate accurately', () => {
  assert.equal(percentile([100, 200, 300, 400, 500], 50), 300)
  assert.equal(percentile([100, 200, 300, 400, 500], 90), 500)
  assert.equal(percentile([null, undefined], 50), null)

  const rate = computeHotwordHitRate([
    { hypothesis: 'We discussed West Lake and Luna Translator.', hotwords: [{ target: 'West Lake' }, { target: 'Hangzhou' }] },
    { hypothesis: 'Simultaneous interpretation latency.', hotwords: [{ target: 'simultaneous interpretation' }] },
  ])
  assert.equal(rate, 66.7)
})

test('parseXCometJson and parseMetricXJsonl parse official scorer outputs', () => {
  const xc = parseXCometJson(JSON.stringify({
    system_score: 0.91234,
    segments: [
      { score: 0.95, errors: [] },
      { score: 0.87, errors: [{ text: 'foo', severity: 'minor' }] },
    ],
  }))
  assert.deepEqual(xc, { systemScore: 0.9123, segmentCount: 2, errorSpans: 1 })

  const mx = parseMetricXJsonl([
    JSON.stringify({ provider: 'luna', prediction: 1.2 }),
    JSON.stringify({ provider: 'luna', prediction: 1.8 }),
    JSON.stringify({ provider: 'openai', prediction: 2.5 }),
  ].join('\n'))
  assert.equal(mx.count, 3)
  assert.equal(mx.perProvider.luna.mean, 1.5)
  assert.equal(mx.perProvider.openai.mean, 2.5)
})

test('renderMarkdownReport outputs leaderboard table with xCOMET & MetricX-24 columns', () => {
  const md = renderMarkdownReport(
    {
      generatedAtUtc: '2026-12-12T00:00:00Z',
      track: 'fleurs',
      region: 'singapore',
      pace: 1,
      sourceLanguage: 'zh',
      targetLanguage: 'en',
      buildSha: 'abc1234',
      clipCount: 50,
      scorers: ['Unbabel/XCOMET-XL', 'google/metricx-24-hybrid-xl-v2p6'],
    },
    {
      providers: [{
        provider: 'luna',
        model: 'LunaLT Flash v3',
        completedClips: 50,
        totalClips: 50,
        ttftP50Ms: 420,
        ttftP90Ms: 680,
        ttfaP50Ms: 790,
        ttfaP90Ms: 1120,
        xcometScore: 0.9231,
        metricx24Score: 1.42,
        hotwordHitRatePct: 96.5,
        totalOutputAudioSec: 312.5,
      }],
    },
  )
  assert.match(md, /xCOMET \(↑\)/)
  assert.match(md, /MetricX-24 \(↓\)/)
  assert.match(md, /\| \*\*luna\*\* \| `LunaLT Flash v3` \| 50\/50 \| 420 ms \/ 680 ms \| 790 ms \/ 1120 ms \| 0\.9231 \| 1\.42 \| 96\.5% \| 312\.50 s \|/)
  assert.match(md, /comet-score -s xcomet\/luna\/src\.txt/)
  assert.match(md, /python -m metricx24\.predict/)
})

const runner = fileURLToPath(new URL('./run-benchmark.mjs', import.meta.url))

test('benchmark CLI rejects unknown and valueless options before processing clips', () => {
  for (const [args, diagnostic] of [
    [['--provider', 'luna'], /unknown option.*--provider/i],
    [['--providers'], /argument.*missing|requires a value/i],
  ]) {
    const result = spawnSync(process.execPath, [runner, '--wav', 'not-a-file.wav', ...args],
      { encoding: 'utf8', timeout: 5_000 })
    assert.equal(result.status, 1, result.stderr)
    assert.match(result.stderr, diagnostic)
  }
})

test('benchmark CLI records streaming events, cumulative text and failed clips offline', t => {
  const dir = mkdtempSync(join(tmpdir(), 'luna-benchmark-'))
  t.after(() => rmSync(dir, { recursive: true, force: true }))
  const manifest = join(dir, 'manifest.jsonl')
  writeFileSync(join(dir, 'clip.wav'), makeWav(new Int16Array(160).fill(4_000)))
  writeFileSync(manifest, ['failed', 'disconnected', 'updates', 'deltas'].map(id =>
    JSON.stringify({ id, audio_path: 'clip.wav' })).join('\n'))
  const stub = `
    let session = 0
    let clock = 1000
    Date.now = () => clock
    globalThis.fetch = async url => {
      switch (url.pathname) {
        case '/api/config':
          return Response.json({ providers: [{ id: 'fixture', ready: true }] })
        case '/api/community/login':
          return Response.json({ accessToken: 'fixture' })
        case '/api/consumer/ws/session':
          session++
          return session === 1 ? Response.json('fixture failure', { status: 503 })
            : Response.json({ ticket: String(session), sessionId: String(session) })
        default:
          throw new Error('Unexpected fixture endpoint: ' + url.pathname)
      }
    }
    globalThis.WebSocket = class extends EventTarget {
      static OPEN = 1
      readyState = 1
      constructor(url) {
        super()
        this.ticket = new URL(url).searchParams.get('ticket')
        queueMicrotask(() => this.dispatchEvent(new Event('open')))
      }
      close() { this.readyState = 3 }
      send(message) {
        if (typeof message !== 'string') return
        const { type } = JSON.parse(message)
        if (type === 'start') queueMicrotask(() => this.message({ type: 'session_started' }))
        if (type === 'stop') queueMicrotask(() => {
          if (this.ticket === '2') {
            this.dispatchEvent(new Event('error'))
            return
          }
          this.message({ type: 'audio_config', sampleRate: 16000 })
          if (this.ticket === '3') {
            this.message({ type: 'translation_update', text: ' ' })
            this.message({ type: 'translation_update', text: 'First' })
            this.message({ type: 'source_update', text: 'One' })
            this.message({ type: 'translation_done', text: 'First.' })
            this.message({ type: 'translation_done', text: 'First. Second.' })
            this.message({ type: 'source_done', text: 'One.' })
            this.message({ type: 'source_done', text: 'One. Two.' })
          } else {
            this.message({ type: 'translation_delta', text: 'Hello' })
            this.message({ type: 'translation_delta', delta: ' ' })
            this.message({ type: 'translation_delta', text: 'world' })
          }
          this.message({ type: 'audio', audio: Buffer.alloc(3200, 1).toString('base64') })
          this.message({ type: 'state', state: 'finished' })
        })
      }
      message(payload) {
        clock += 10
        this.dispatchEvent(new MessageEvent('message', { data: JSON.stringify(payload) }))
      }
    }
  `
  const result = spawnSync(process.execPath, [
    '--import', 'data:text/javascript;base64,' + Buffer.from(stub).toString('base64'),
    runner, '--manifest', manifest, '--out', dir, '--password', 'fixture', '--pace', '0',
    '--providers', 'fixture',
  ], { encoding: 'utf8', timeout: 5_000 })
  assert.equal(result.status, 0, result.stderr)
  const entries = name => readFileSync(join(dir, name), 'utf8').trim().split('\n').map(line => JSON.parse(line))
  const predictions = entries('predictions.jsonl')
  assert.equal(predictions.length, 4)
  assert.equal(predictions[2].hypothesis, 'First. Second.')
  assert.equal(predictions[2].source, 'One. Two.')
  assert.equal(predictions[3].hypothesis, 'Hello world')
  const events = entries('raw-events.jsonl')
  assert.ok(events.some(e => e.clipId === 'failed' && e.type === 'error' && /fixture failure/.test(e.error)))
  assert.ok(events.some(e => e.clipId === 'disconnected' && e.type === 'error' && /WebSocket/.test(e.error)))
  assert.ok(events.some(e => e.type === 'source_update' && e.text === 'One'))
  assert.ok(events.some(e => e.type === 'translation_delta' && e.text === ' '))
  assert.ok(events.some(e => e.type === 'audio' && e.duration_ms === 100))
  assert.match(result.stdout, /updates: completed=true TTFT=30ms/)
})
