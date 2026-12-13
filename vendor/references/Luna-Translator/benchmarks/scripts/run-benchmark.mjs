#!/usr/bin/env node
/**
 * One-command multi-provider simultaneous interpreting benchmark runner.
 *
 * Streams identical 16 kHz mono PCM16 WAV clips over Luna Translator's local
 * `/ws/translate` relay across one or more configured providers, measures exact
 * TTFT & TTFA latencies, and writes the complete auditable artifact bundle:
 *   config.json, dataset-manifest.jsonl, raw-events.jsonl, predictions.jsonl,
 *   xcomet/<provider>/{src,hyp,ref}.txt, summary.json, README.md.
 *
 * Requires Node.js 22+ (uses built-in fetch and WebSocket; zero npm deps).
 */
import { mkdirSync, readFileSync, writeFileSync } from 'node:fs'
import { basename, join, resolve } from 'node:path'
import { parseArgs } from 'node:util'
import {
  CHUNK_BYTES,
  CHUNK_MS,
  STOP_SILENCE_MS,
  computeHotwordHitRate,
  detectSpeechOnsetMs,
  loadManifest,
  parsePcm16Wav,
  pcm16Rms,
  percentile,
  renderMarkdownReport,
} from './benchmark-lib.mjs'

function usage() {
  console.log(`Usage:
  node benchmarks/scripts/run-benchmark.mjs [options]

Inputs (provide one):
  --wav <file.wav>              Single 16 kHz mono PCM16 WAV file
  --manifest <manifest.jsonl>   Dataset manifest (FLEURS / RealSI / custom)
  --limit <N>                   Optional max clips to evaluate from manifest

Target & Providers:
  --url <http://127.0.0.1:8088> Luna backend/workspace base URL (default: http://127.0.0.1:8088)
  --password <pwd>              Workspace admin password (or env LUNA_ADMIN_PASSWORD)
  --password-file <path>        Read password from file (e.g. data/admin-password)
  --providers <auto|list>       "auto" (all ready providers) or comma-separated ids (e.g. luna,openai,gemini)
  --source <lang>               Source language code (default: zh)
  --target <lang>               Target language code (default: en)
  --transcript <text>           Optional source transcript when using --wav
  --reference <text>            Optional reference translation when using --wav

Run & Output:
  --track <name>                Benchmark track tag: fleurs | realsi | covost2 | custom (default: custom)
  --region <label>              Network region label recorded in config.json (default: local)
  --pace <number>               Streaming speed multiplier (default: 1.0; use 1.0 for official runs)
  --timeout-sec <number>        Max wait seconds for session start or after stop (default: 30)
  --out <dir>                   Output directory (default: benchmarks/results/<date>-<track>-run)
`)
}

const valueOptions = [
  'wav', 'manifest', 'limit', 'url', 'password', 'password-file', 'providers',
  'source', 'target', 'transcript', 'reference', 'track', 'region', 'pace',
  'timeout-sec', 'out',
]

const sleep = ms => new Promise(resolveFn => setTimeout(resolveFn, ms))

async function fetchJson(url, init) {
  const resp = await fetch(url, init)
  const text = await resp.text()
  let body = null
  try { body = text ? JSON.parse(text) : null } catch { body = text }
  if (!resp.ok) {
    throw new Error(`HTTP ${resp.status} ${url}: ${typeof body === 'string' ? body : JSON.stringify(body)}`)
  }
  return body
}

function toWsUrl(baseUrl, pathAndQuery) {
  const u = new URL(pathAndQuery, baseUrl)
  u.protocol = u.protocol === 'https:' ? 'wss:' : 'ws:'
  return u.toString()
}

async function runSingleClip({ baseUrl, token, provider, clip, sourceLanguage, targetLanguage, pace, timeoutMs }) {
  const wav = parsePcm16Wav(readFileSync(clip.resolved_audio_path))
  const onsetMs = detectSpeechOnsetMs(wav.pcmBytes)
  const session = await fetchJson(new URL('/api/consumer/ws/session', baseUrl), {
    method: 'POST',
    headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${token}` },
    body: JSON.stringify({ provider }),
  })

  const wsUrl = toWsUrl(baseUrl, `/ws/translate?ticket=${encodeURIComponent(session.ticket)}`)
  const events = []
  let streamStartedAt = 0
  let firstTextMs = null
  let firstAudioMs = null
  const translation = { done: '', update: '', deltas: [] }
  const sourceText = { done: '', update: '', deltas: [] }
  let outputSampleRate = 24_000
  let totalOutputAudioMs = 0
  let finished = false
  let errorMsg = null

  await new Promise(resolveRun => {
    const ws = new WebSocket(wsUrl)
    let startedAcked = false
    let timer
    let settled = false

    const finishRun = () => {
      if (settled) return
      settled = true
      clearTimeout(timer)
      try { ws.close() } catch { /* ignore */ }
      resolveRun()
    }

    const failRun = error => {
      if (settled) return
      errorMsg = error
      const tMs = startedAcked ? Date.now() - streamStartedAt : 0
      events.push({ clipId: clip.id, provider, t_ms: tMs, type: 'error', error })
      finishRun()
    }
    ws.addEventListener('error', ev => failRun(ev?.message || 'WebSocket connection error'))
    ws.addEventListener('close', () => failRun('WebSocket closed before the clip finished'))
    timer = setTimeout(() => failRun(`Timed out waiting ${timeoutMs}ms for session start`), timeoutMs)

    ws.addEventListener('open', () => {
      if (settled) return
      try {
        ws.send(JSON.stringify({
          type: 'start',
          sessionId: session.sessionId,
          ticket: session.ticket,
          provider,
          sourceLanguage,
          targetLanguages: [targetLanguage],
        }))
      } catch (err) {
        failRun(err?.message || String(err))
      }
    })

    ws.addEventListener('message', async msg => {
      if (settled) return
      const now = Date.now()
      const tMs = streamStartedAt > 0 ? now - streamStartedAt : 0
      let payload
      try {
        payload = JSON.parse(String(msg.data))
      } catch {
        return
      }

      if (!payload || typeof payload.type !== 'string') return
      if (payload.type === 'session_started' && !startedAcked) {
        clearTimeout(timer)
        startedAcked = true
        streamStartedAt = Date.now()
        events.push({ clipId: clip.id, provider, t_ms: 0, type: 'session_started', speech_onset_ms: onsetMs })

        // Stream PCM16 in 100 ms chunks at configured pace, then 1.2 s zero tail + stop.
        try {
          const intervalMs = pace > 0 ? CHUNK_MS / pace : 0
          let chunkIndex = 0
          for (let offset = 0; offset < wav.pcmBytes.byteLength; offset += CHUNK_BYTES) {
            if (ws.readyState !== WebSocket.OPEN) break
            const chunk = wav.pcmBytes.subarray(offset, Math.min(offset + CHUNK_BYTES, wav.pcmBytes.byteLength))
            ws.send(chunk)
            chunkIndex += 1
            if (intervalMs > 0) {
              const targetAt = streamStartedAt + chunkIndex * intervalMs
              const waitMs = targetAt - Date.now()
              if (waitMs > 1) await sleep(waitMs)
            }
          }
          const silenceFrames = Math.ceil(STOP_SILENCE_MS / CHUNK_MS)
          const zeroFrame = new Uint8Array(CHUNK_BYTES)
          for (let i = 0; i < silenceFrames; i += 1) {
            if (ws.readyState !== WebSocket.OPEN) break
            ws.send(zeroFrame)
          }
          if (ws.readyState === WebSocket.OPEN) {
            ws.send(JSON.stringify({ type: 'stop' }))
            events.push({ clipId: clip.id, provider, t_ms: Date.now() - streamStartedAt, type: 'client_stop_sent' })
          }
          if (settled) return
          timer = setTimeout(() => failRun(`Timed out waiting ${timeoutMs}ms after stop`), timeoutMs)
        } catch (err) {
          failRun(err?.message || String(err))
        }
        return
      }

      const textEvent = /^(translation|source)_(delta|update|done)$/.exec(payload.type)
      if (textEvent) {
        const [, direction, kind] = textEvent
        const text = String(payload.text ?? payload.delta ?? '')
        const transcript = direction === 'translation' ? translation : sourceText
        if (text.trim()) {
          if (direction === 'translation' && firstTextMs === null) {
            firstTextMs = Math.max(0, tMs - onsetMs)
          }
          // Both update and done are cumulative snapshots, not per-turn appends.
          if (kind !== 'delta') transcript[kind] = text
        }
        if (kind === 'delta') transcript.deltas.push(text)
        events.push({ clipId: clip.id, provider, t_ms: tMs, type: payload.type, text })
      } else if (payload.type === 'audio_config') {
        if (Number.isFinite(payload.sampleRate) && payload.sampleRate > 0) {
          outputSampleRate = payload.sampleRate
          events.push({ clipId: clip.id, provider, t_ms: tMs, type: 'audio_config', sample_rate: outputSampleRate })
        }
      } else if (payload.type === 'audio' && payload.audio) {
        const raw = Buffer.from(payload.audio, 'base64')
        const hasSignal = pcm16Rms(raw) > 0
        if (hasSignal && firstAudioMs === null) {
          firstAudioMs = Math.max(0, tMs - onsetMs)
        }
        const rate = Number.isFinite(payload.sampleRate) && payload.sampleRate > 0
          ? payload.sampleRate : outputSampleRate
        const durMs = typeof payload.audioDurationMs === 'number' && payload.audioDurationMs > 0
          ? payload.audioDurationMs
          : (raw.byteLength / (rate * 2)) * 1000
        totalOutputAudioMs += durMs
        events.push({ clipId: clip.id, provider, t_ms: tMs, type: 'audio', bytes: raw.byteLength, duration_ms: Math.round(durMs) })
      } else if (payload.type === 'state') {
        events.push({ clipId: clip.id, provider, t_ms: tMs, type: 'state', state: payload.state })
        if (payload.state === 'finished') {
          finished = true
          finishRun()
        }
      } else if (payload.type === 'error') {
        failRun(payload.error || payload.code || 'provider_error')
      }
    })
  })

  const finalText = input => (input.done || input.update || input.deltas.join('')).trim()
  const hypothesis = finalText(translation)
  const asrSource = finalText(sourceText)
  const source = String(clip.transcript || asrSource || '').trim()
  const reference = String(clip.reference_translations?.[targetLanguage] ?? clip.reference ?? '').trim()

  return {
    clipId: clip.id,
    provider,
    durationSec: wav.durationSec,
    speechOnsetMs: onsetMs,
    ttftMs: firstTextMs,
    ttfaMs: firstAudioMs,
    outputAudioSec: Number((totalOutputAudioMs / 1000).toFixed(3)),
    completed: finished && !errorMsg,
    error: errorMsg,
    source,
    hypothesis,
    reference,
    hotwords: clip.hotwords || [],
    events,
  }
}

async function main() {
  const { values: args } = parseArgs({
    options: Object.fromEntries([
      ['help', { type: 'boolean', short: 'h' }],
      ...valueOptions.map(key => [key, { type: 'string' }]),
    ]),
  })
  if (args.help || (!args.wav && !args.manifest)) {
    usage()
    process.exit(args.help ? 0 : 1)
  }

  const baseUrl = args.url || 'http://127.0.0.1:8088'
  const sourceLanguage = args.source || 'zh'
  const targetLanguage = args.target || 'en'
  const pace = Number(args.pace || '1.0')
  const timeoutMs = Number(args['timeout-sec'] || '30') * 1000
  if (!Number.isFinite(pace) || pace < 0) throw new Error('--pace must be a non-negative number')
  if (!Number.isFinite(timeoutMs) || timeoutMs <= 0) throw new Error('--timeout-sec must be a positive number')
  const track = args.track || 'custom'
  const region = args.region || 'local'

  let password = args.password || process.env.LUNA_ADMIN_PASSWORD || ''
  if (!password && args['password-file']) {
    password = readFileSync(args['password-file'], 'utf8').trim()
  }
  if (!password) {
    throw new Error('Workspace password required via --password, --password-file, or LUNA_ADMIN_PASSWORD')
  }

  let clips
  if (args.manifest) {
    clips = loadManifest(args.manifest)
    if (args.limit) clips = clips.slice(0, Math.max(1, Number(args.limit)))
  } else {
    const resolvedAudio = resolve(args.wav)
    const wav = parsePcm16Wav(readFileSync(resolvedAudio))
    clips = [{
      id: basename(resolvedAudio, '.wav'),
      dataset: track,
      audio_path: args.wav,
      resolved_audio_path: resolvedAudio,
      duration_sec: wav.durationSec,
      source_lang: sourceLanguage,
      target_langs: [targetLanguage],
      transcript: args.transcript || '',
      reference_translations: args.reference ? { [targetLanguage]: args.reference } : {},
    }]
  }

  const publicCfg = await fetchJson(new URL('/api/config', baseUrl))
  const readyProviders = (publicCfg.providers || []).filter(p => p.ready)
  const requested = (args.providers || 'auto').split(',').map(s => s.trim()).filter(Boolean)
  if (requested.length === 0 || (requested.includes('auto') && requested.length !== 1)) {
    throw new Error('--providers requires either auto or a comma-separated list of provider IDs')
  }
  const selectedProviders = requested[0] === 'auto'
    ? readyProviders
    : requested.map(id => {
        const match = readyProviders.find(p => p.id === id)
        if (!match) {
          throw new Error(`Provider "${id}" is not ready on ${baseUrl} (ready: ${readyProviders.map(p => p.id).join(', ') || 'none'})`)
        }
        return match
      })

  if (selectedProviders.length === 0) {
    throw new Error(`No ready providers found at ${baseUrl}/api/config`)
  }

  const login = await fetchJson(new URL('/api/community/login', baseUrl), {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ password }),
  })
  const token = login.accessToken

  const dateStamp = new Date().toISOString().slice(0, 10)
  const outDir = resolve(args.out || join('benchmarks', 'results', `${dateStamp}-${track}-run`))
  mkdirSync(outDir, { recursive: true })

  const allRawEvents = []
  const allPredictions = []
  const providerSummaries = []

  for (const prov of selectedProviders) {
    console.log(`\n[benchmark] Provider: ${prov.id} (${prov.model}) — ${clips.length} clip(s)`)
    const results = []
    for (const clip of clips) {
      let res
      try {
        res = await runSingleClip({
          baseUrl,
          token,
          provider: prov.id,
          clip,
          sourceLanguage: clip.source_lang || sourceLanguage,
          targetLanguage,
          pace,
          timeoutMs,
        })
      } catch (err) {
        const error = err?.message || String(err)
        res = {
          clipId: clip.id, provider: prov.id, completed: false, error,
          durationSec: Number(clip.duration_sec) || 0,
          ttftMs: null, ttfaMs: null, outputAudioSec: 0,
          source: String(clip.transcript || '').trim(), hypothesis: '',
          reference: String(clip.reference_translations?.[targetLanguage] ?? clip.reference ?? '').trim(),
          hotwords: clip.hotwords || [],
          events: [{ clipId: clip.id, provider: prov.id, t_ms: 0, type: 'error', error }],
        }
      }
      results.push(res)
      allRawEvents.push(...res.events)
      allPredictions.push({
        id: res.clipId,
        provider: prov.id,
        source: res.source,
        hypothesis: res.hypothesis,
        reference: res.reference,
      })
      console.log(`  - ${clip.id}: completed=${res.completed} TTFT=${res.ttftMs ?? '—'}ms TTFA=${res.ttfaMs ?? '—'}ms outAudio=${res.outputAudioSec}s`)
    }

    const xcometDir = join(outDir, 'xcomet', prov.id)
    mkdirSync(xcometDir, { recursive: true })
    const sanitizeLine = s => String(s || '').replace(/\r?\n/g, ' ').trim()
    writeFileSync(join(xcometDir, 'src.txt'), `${results.map(r => sanitizeLine(r.source)).join('\n')}\n`, 'utf8')
    writeFileSync(join(xcometDir, 'hyp.txt'), `${results.map(r => sanitizeLine(r.hypothesis)).join('\n')}\n`, 'utf8')
    writeFileSync(join(xcometDir, 'ref.txt'), `${results.map(r => sanitizeLine(r.reference)).join('\n')}\n`, 'utf8')

    providerSummaries.push({
      provider: prov.id,
      model: prov.model || prov.id,
      totalClips: results.length,
      completedClips: results.filter(r => r.completed).length,
      ttftP50Ms: percentile(results.map(r => r.ttftMs), 50),
      ttftP90Ms: percentile(results.map(r => r.ttftMs), 90),
      ttfaP50Ms: percentile(results.map(r => r.ttfaMs), 50),
      ttfaP90Ms: percentile(results.map(r => r.ttfaMs), 90),
      totalInputAudioSec: Number(results.reduce((s, r) => s + r.durationSec, 0).toFixed(3)),
      totalOutputAudioSec: Number(results.reduce((s, r) => s + r.outputAudioSec, 0).toFixed(3)),
      hotwordHitRatePct: computeHotwordHitRate(results),
      xcometScore: null,
      xcometErrorSpans: null,
      metricx24Score: null,
    })
  }

  const sanitizedManifest = clips.map(({ resolved_audio_path: _omit, ...rest }) => rest)
  const config = {
    generatedAtUtc: new Date().toISOString(),
    track,
    region,
    pace,
    sourceLanguage,
    targetLanguage,
    buildSha: publicCfg.buildSha || '',
    demo: Boolean(publicCfg.demo),
    clipCount: clips.length,
    providers: selectedProviders.map(p => ({ id: p.id, model: p.model })),
    scorers: [],
  }
  const summary = { providers: providerSummaries }

  writeFileSync(join(outDir, 'config.json'), `${JSON.stringify(config, null, 2)}\n`, 'utf8')
  writeFileSync(
    join(outDir, 'dataset-manifest.jsonl'),
    `${sanitizedManifest.map(row => JSON.stringify(row)).join('\n')}\n`,
    'utf8',
  )
  writeFileSync(
    join(outDir, 'raw-events.jsonl'),
    `${allRawEvents.map(ev => JSON.stringify(ev)).join('\n')}\n`,
    'utf8',
  )
  writeFileSync(
    join(outDir, 'predictions.jsonl'),
    `${allPredictions.map(p => JSON.stringify(p)).join('\n')}\n`,
    'utf8',
  )
  writeFileSync(join(outDir, 'summary.json'), `${JSON.stringify(summary, null, 2)}\n`, 'utf8')
  writeFileSync(join(outDir, 'README.md'), renderMarkdownReport(config, summary), 'utf8')

  console.log(`\n[benchmark] Wrote auditable artifact bundle to ${outDir}`)
}

main().catch(err => {
  console.error(`[benchmark] Error: ${err?.message || err}`)
  process.exit(1)
})
