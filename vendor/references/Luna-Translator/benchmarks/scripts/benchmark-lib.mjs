import { readFileSync } from 'node:fs'
import { dirname, isAbsolute, resolve } from 'node:path'

export const EXPECTED_SAMPLE_RATE = 16_000
export const CHUNK_MS = 100
export const CHUNK_BYTES = (EXPECTED_SAMPLE_RATE * 2 * CHUNK_MS) / 1000 // 3200 bytes
export const STOP_SILENCE_MS = 1_200
export const SPEECH_ONSET_RMS_THRESHOLD = 0.008

/**
 * Parse an uncompressed 16 kHz, 16-bit signed little-endian mono PCM WAV buffer.
 */
export function parsePcm16Wav(buf) {
  const bytes = buf instanceof Uint8Array ? buf : new Uint8Array(buf)
  if (bytes.byteLength < 44) {
    throw new Error(`WAV file too short (${bytes.byteLength} bytes)`)
  }
  const view = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength)
  const str = (offset, len) => Buffer.from(bytes.buffer, bytes.byteOffset + offset, len).toString('ascii')
  if (str(0, 4) !== 'RIFF' || str(8, 4) !== 'WAVE') {
    throw new Error('Unsupported audio format: expected RIFF/WAVE header')
  }
  let offset = 12
  let audioFormat = 0
  let channels = 0
  let sampleRate = 0
  let bitsPerSample = 0
  let dataStart = -1
  let dataLength = 0

  while (offset + 8 <= bytes.byteLength) {
    const chunkId = str(offset, 4)
    const chunkSize = view.getUint32(offset + 4, true)
    const chunkBody = offset + 8
    if (chunkBody + chunkSize > bytes.byteLength) {
      throw new Error(`Truncated WAV chunk "${chunkId}"`)
    }
    if (chunkId === 'fmt ') {
      if (chunkSize < 16) throw new Error('Invalid WAV fmt chunk')
      audioFormat = view.getUint16(chunkBody, true)
      channels = view.getUint16(chunkBody + 2, true)
      sampleRate = view.getUint32(chunkBody + 4, true)
      bitsPerSample = view.getUint16(chunkBody + 14, true)
    } else if (chunkId === 'data') {
      dataStart = chunkBody
      dataLength = chunkSize
      break
    }
    offset = chunkBody + chunkSize + (chunkSize % 2)
  }

  if (audioFormat !== 1) throw new Error(`Expected PCM format 1, got ${audioFormat}`)
  if (channels !== 1) throw new Error(`Expected mono (1 channel), got ${channels}`)
  if (bitsPerSample !== 16) throw new Error(`Expected 16-bit PCM, got ${bitsPerSample}-bit`)
  if (sampleRate !== EXPECTED_SAMPLE_RATE) {
    throw new Error(`Expected ${EXPECTED_SAMPLE_RATE} Hz WAV, got ${sampleRate} Hz`)
  }
  if (dataStart < 0 || dataLength < 2) {
    throw new Error('WAV file contains no PCM data chunk')
  }

  const pcmBytes = bytes.subarray(dataStart, dataStart + dataLength)
  const durationSec = Number((pcmBytes.byteLength / (sampleRate * 2)).toFixed(3))
  return { sampleRate, channels, bitsPerSample, pcmBytes, durationSec }
}

/** Normalized RMS energy in [0, 1] for little-endian signed 16-bit PCM. */
export function pcm16Rms(pcm) {
  const sampleCount = Math.floor(pcm.byteLength / 2)
  if (sampleCount <= 0) return 0
  const view = new DataView(pcm.buffer, pcm.byteOffset, sampleCount * 2)
  let sumSq = 0
  for (let i = 0; i < sampleCount * 2; i += 2) {
    const s = view.getInt16(i, true) / 32768
    sumSq += s * s
  }
  return Math.sqrt(sumSq / sampleCount)
}

/** Detect the first frame offset (ms) whose RMS >= threshold, or 0 if none crosses. */
export function detectSpeechOnsetMs(pcmBytes, threshold = SPEECH_ONSET_RMS_THRESHOLD) {
  for (let offset = 0, idx = 0; offset < pcmBytes.byteLength; offset += CHUNK_BYTES, idx += 1) {
    const slice = pcmBytes.subarray(offset, Math.min(offset + CHUNK_BYTES, pcmBytes.byteLength))
    if (pcm16Rms(slice) >= threshold) return idx * CHUNK_MS
  }
  return 0
}

/** Compute nearest-rank percentile (e.g. p=50 or p=90) over finite numbers. */
export function percentile(values, p) {
  const sorted = values.filter(v => typeof v === 'number' && Number.isFinite(v)).sort((a, b) => a - b)
  if (sorted.length === 0) return null
  const rank = Math.ceil((p / 100) * sorted.length)
  const idx = Math.min(sorted.length - 1, Math.max(0, rank - 1))
  return Math.round(sorted[idx])
}

/** Compute hotword target hit rate across predictions that declare `hotwords`. */
export function computeHotwordHitRate(items) {
  let total = 0
  let hits = 0
  for (const item of items) {
    const hotwords = Array.isArray(item.hotwords) ? item.hotwords : []
    const hyp = String(item.hypothesis || '').toLowerCase()
    for (const hw of hotwords) {
      const target = String(hw?.target || '').trim().toLowerCase()
      if (!target) continue
      total += 1
      if (hyp.includes(target)) hits += 1
    }
  }
  if (total === 0) return null
  return Number(((hits / total) * 100).toFixed(1))
}

/** Parse a manifest.jsonl file into clip descriptors. */
export function loadManifest(manifestPath) {
  const baseDir = dirname(resolve(manifestPath))
  const lines = readFileSync(manifestPath, 'utf8')
    .split(/\r?\n/)
    .map(l => l.trim())
    .filter(Boolean)
  return lines.map((line, i) => {
    const row = JSON.parse(line)
    if (!row.id || !row.audio_path) {
      throw new Error(`Manifest line ${i + 1} requires "id" and "audio_path"`)
    }
    const resolvedAudio = isAbsolute(row.audio_path) ? row.audio_path : resolve(baseDir, row.audio_path)
    return { ...row, resolved_audio_path: resolvedAudio }
  })
}

/**
 * Parse `comet-score --to_json` output (supports both flat object and keyed dict shapes).
 */
export function parseXCometJson(rawText) {
  const parsed = JSON.parse(rawText)
  let entries = []
  if (Array.isArray(parsed)) {
    entries = parsed
  } else if (parsed && typeof parsed === 'object') {
    if (Array.isArray(parsed.segments) || typeof parsed.system_score === 'number') {
      return {
        systemScore: typeof parsed.system_score === 'number' ? Number(parsed.system_score.toFixed(4)) : null,
        segmentCount: Array.isArray(parsed.segments) ? parsed.segments.length : 0,
        errorSpans: Array.isArray(parsed.segments)
          ? parsed.segments.reduce((n, seg) => n + (Array.isArray(seg.errors) ? seg.errors.length : 0), 0)
          : 0,
      }
    }
    const firstKey = Object.keys(parsed)[0]
    if (firstKey && Array.isArray(parsed[firstKey])) {
      entries = parsed[firstKey]
    }
  }
  const scores = entries.map(e => e?.COMET ?? e?.score).filter(v => typeof v === 'number' && Number.isFinite(v))
  const mean = scores.length > 0 ? Number((scores.reduce((a, b) => a + b, 0) / scores.length).toFixed(4)) : null
  const errorSpans = entries.reduce((n, seg) => n + (Array.isArray(seg?.errors) ? seg.errors.length : 0), 0)
  return { systemScore: mean, segmentCount: scores.length, errorSpans }
}

/**
 * Parse `metricx24.predict` JSONL output (each line has `prediction` in [0, 25], lower is better).
 */
export function parseMetricXJsonl(rawText) {
  const lines = rawText.split(/\r?\n/).map(l => l.trim()).filter(Boolean)
  const scores = []
  const byProvider = new Map()
  for (const line of lines) {
    const row = JSON.parse(line)
    const val = row.prediction ?? row.score
    if (typeof val !== 'number' || !Number.isFinite(val)) continue
    scores.push(val)
    if (row.provider) {
      const list = byProvider.get(row.provider) || []
      list.push(val)
      byProvider.set(row.provider, list)
    }
  }
  const avg = arr => (arr.length > 0 ? Number((arr.reduce((a, b) => a + b, 0) / arr.length).toFixed(3)) : null)
  const perProvider = {}
  for (const [provider, list] of byProvider.entries()) {
    perProvider[provider] = { mean: avg(list), count: list.length }
  }
  return { overallMean: avg(scores), count: scores.length, perProvider }
}

function fmtMs(val) {
  return val === null || val === undefined ? '—' : `${val} ms`
}

function fmtNum(val, suffix = '') {
  return val === null || val === undefined ? '*Pending*' : `${val}${suffix}`
}

/** Render a GitHub-ready Markdown benchmark report from config & summary. */
export function renderMarkdownReport(config, summary) {
  const lines = [
    `# Model Benchmark Report: ${config.track || 'custom'} (${config.sourceLanguage} → ${config.targetLanguage})`,
    '',
    `- **Generated (UTC):** ${config.generatedAtUtc}`,
    `- **Luna build SHA:** \`${config.buildSha || 'unknown'}\``,
    `- **Track / Dataset:** \`${config.track || 'custom'}\` (${config.clipCount} clip(s))`,
    `- **Language Pair:** \`${config.sourceLanguage} → ${config.targetLanguage}\``,
    `- **Stream Pace:** \`${config.pace}x\``,
    `- **Network Region:** ${config.region || 'unspecified'}`,
    `- **Scorers:** ${config.scorers?.length ? config.scorers.join(' · ') : 'Run xCOMET & MetricX-24 commands below, then `merge-scores.mjs`'}`,
    '',
    '## 1. Uploaded Process & Result Artifacts',
    '',
    '- [x] `config.json` (non-secret run configuration)',
    '- [x] `dataset-manifest.jsonl` (exact clips, durations, transcripts & references)',
    '- [x] `raw-events.jsonl` (timestamped WebSocket streaming trace)',
    '- [x] `predictions.jsonl` (raw hypotheses for MetricX-24 & independent re-scoring)',
    '- [x] `xcomet/<provider>/{src.txt,hyp.txt,ref.txt}` (ready for `comet-score`)',
    '- [x] `summary.json` (machine-readable aggregate metrics)',
    '',
    '## 2. Quantitative Results',
    '',
    '| Provider | Model | Completed | TTFT (P50 / P90) | TTFA (P50 / P90) | xCOMET (↑) | MetricX-24 (↓) | Term Hit | Output Audio |',
    '|---|---|---:|---|---|---|---|---|---|',
  ]

  for (const row of summary.providers || []) {
    const ttft = row.ttftP50Ms !== null ? `${fmtMs(row.ttftP50Ms)} / ${fmtMs(row.ttftP90Ms)}` : '—'
    const ttfa = row.ttfaP50Ms !== null ? `${fmtMs(row.ttfaP50Ms)} / ${fmtMs(row.ttfaP90Ms)}` : '—'
    const xcomet = fmtNum(row.xcometScore)
    const metricx = fmtNum(row.metricx24Score)
    const hotword = row.hotwordHitRatePct === null || row.hotwordHitRatePct === undefined ? '—' : `${row.hotwordHitRatePct}%`
    const audioSec = `${Number(row.totalOutputAudioSec || 0).toFixed(2)} s`
    lines.push(
      `| **${row.provider}** | \`${row.model || row.provider}\` | ${row.completedClips}/${row.totalClips} | ${ttft} | ${ttfa} | ${xcomet} | ${metricx} | ${hotword} | ${audioSec} |`,
    )
  }

  lines.push(
    '',
    '## 3. Score with `xCOMET` & `MetricX-24`',
    '',
    '```sh',
    '# 1. Score each provider with xCOMET ([0, 1], higher is better + error spans):',
  )
  for (const row of summary.providers || []) {
    lines.push(
      `comet-score -s xcomet/${row.provider}/src.txt -t xcomet/${row.provider}/hyp.txt -r xcomet/${row.provider}/ref.txt --model Unbabel/XCOMET-XL --to_json scores-xcomet-${row.provider}.json`,
    )
  }
  lines.push(
    '',
    '# 2. Score all predictions with MetricX-24 ([0, 25] MQM error scale, lower is better; add --qe if reference is empty):',
    'python -m metricx24.predict \\',
    '  --tokenizer google/mt5-xl \\',
    '  --model_name_or_path google/metricx-24-hybrid-xl-v2p6 \\',
    '  --max_input_length 1536 \\',
    '  --batch_size 1 \\',
    '  --input_file predictions.jsonl \\',
    '  --output_file scores-metricx24.jsonl',
    '',
    '# 3. Merge xCOMET & MetricX-24 outputs back into summary.json and this README.md:',
    'node benchmarks/scripts/merge-scores.mjs --dir <this-result-dir>',
    '```',
    '',
  )

  return lines.join('\n')
}
