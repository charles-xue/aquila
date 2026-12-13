import { afterEach, describe, expect, it, vi } from 'vitest'
import { buildSessionSettings } from './sessionSettings'
import {
  buildConsumerHistoryInput,
  checkpointConsumerHistory,
  clearConsumerHistoryCheckpoint,
  consumerHistoryAudioRange,
  consumerHistoryCheckpointOwner,
  consumerHistorySubtitleCues,
  consumerHistorySubtitles,
  consumerHistoryTranscript,
  createConsumerShareLink,
  formatSubtitleTimestamp,
  serializeSubtitleCues,
  activeConsumerHistoryShare,
  revokeConsumerShareLink,
  deleteConsumerHistory,
  listConsumerHistory,
  loadConsumerHistoryAudio,
  loadConsumerHistory,
  lookupConsumerHistoryId,
  retryConsumerHistoryCheckpoints,
  saveConsumerHistory,
  SUBTITLE_MAX_CUE_MS,
  SUBTITLE_MIN_CUE_MS,
  type ConsumerFetcher,
} from './consumerHistory'

const response = (status: number, body: unknown): Response => ({
  ok: status >= 200 && status < 300,
  status,
  json: async () => body,
}) as Response

afterEach(() => {
  vi.unstubAllGlobals()
})

describe('consumer history snapshots', () => {
  it('accepts only unexpired owner links with the expected public path', () => {
    const share = { token: 'existing', path: '/s/existing', expiresAt: '2030-01-01T00:00:00Z' }
    const now = Date.parse('2026-01-01T00:00:00Z')
    expect(activeConsumerHistoryShare(share, now)).toEqual(share)
    expect(activeConsumerHistoryShare({ ...share, expiresAt: '2020-01-01T00:00:00Z' }, now)).toBeUndefined()
    expect(activeConsumerHistoryShare({ ...share, path: 'https://other.invalid/s/existing' }, now)).toBeUndefined()
    expect(activeConsumerHistoryShare({ ...share, expiresAt: 'invalid' }, now)).toBeUndefined()
    expect(activeConsumerHistoryShare(null, now)).toBeUndefined()
  })

  it('revokes all sibling links for a record and does not hide server errors', async () => {
    const fetcher = vi.fn<ConsumerFetcher>().mockResolvedValue(response(200, { status: 'revoked' }))
    await revokeConsumerShareLink('token/with slash', fetcher)
    expect(fetcher).toHaveBeenCalledWith('/api/consumer/shares/token%2Fwith%20slash?scope=history', { method: 'DELETE' })
    fetcher.mockResolvedValue(response(500, { error: 'share_revoke_failed' }))
    await expect(revokeConsumerShareLink('existing', fetcher)).rejects.toThrow()
  })

  it('serializes every language and speaker into JSON-backed history units', () => {
    const input = buildConsumerHistoryInput({
      sessionId: 'left:right',
      provider: 'flash',
      sourceLanguage: 'auto',
      targetLanguages: ['en', 'ja', 'zh'],
      durationMs: 12_345,
      devices: {
        inputs: [{ side: 'shared', label: 'DJI MIC 3' }],
        outputs: [{ side: 'a', label: 'USB Headphones' }, { side: 'b', label: 'Display Audio' }],
      },
      rows: [
        {
          id: 'a-1', side: 'a', primaryLanguage: 'en', source: '你好。', startMs: 100, translations: { en: 'Hello.', ja: 'こんにちは。' },
          outputAudioStarts: { en: 12.4, ja: 20.6 }, outputAudioEnds: { en: 612.7, ja: 701.2 },
        },
        { id: 'b-1', side: 'b', primaryLanguage: 'zh', source: 'Welcome.', startMs: 900, translations: { zh: '欢迎。', ja: 'ようこそ。' } },
      ],
    })

    expect(input).toMatchObject({
      sourceLanguage: 'auto',
      targetLanguage: 'en',
      sourceText: '你好。\nWelcome.',
      translationText: 'Hello.\n欢迎。',
      devices: {
        inputs: [{ side: 'shared', label: 'DJI MIC 3' }],
        outputs: [{ side: 'a', label: 'USB Headphones' }, { side: 'b', label: 'Display Audio' }],
      },
    })
    expect(input.units).toEqual([
      {
        id: 'a-1', text: 'Hello.', source: '你好。', translations: { en: 'Hello.', ja: 'こんにちは。' }, side: 'a', startMs: 100,
        outputAudioStarts: { en: 12, ja: 21 }, outputAudioEnds: { en: 613, ja: 701 },
      },
      { id: 'b-1', text: '欢迎。', source: 'Welcome.', translations: { zh: '欢迎。', ja: 'ようこそ。' }, side: 'b', startMs: 900 },
    ])
  })

  it('carries the session settings snapshot and trace id into the upload payload', () => {
    const input = buildConsumerHistoryInput({
      sessionId: 'session-settings',
      provider: 'vuilabs-qwen3simul-qwen17b',
      sourceLanguage: 'auto',
      targetLanguages: ['en'],
      durationMs: 1_000,
      rows: [{ id: 'row-1', primaryLanguage: 'en', source: '你好。', startMs: 0, translations: { en: 'Hello.' } }],
      settings: buildSessionSettings({
        mode: 'solo',
        sourceLanguage: 'auto',
        targetLanguages: ['en'],
        translationModel: 'flash-v2',
        voiceMode: 'default',
      }),
      traceId: ' 4c05aa76bcba154e206497088857c1e1 ',
    })

    expect(input.settings).toEqual({
      client: { platform: 'web' },
      mode: 'solo',
      sourceLanguage: 'auto',
      targetLanguages: ['en'],
      translationModel: 'flash-v2',
      voiceMode: 'default',
    })
    expect(input.traceId).toBe('4c05aa76bcba154e206497088857c1e1')
  })

  it('leaves settings and trace id out when the session did not report them', () => {
    const input = buildConsumerHistoryInput({
      sessionId: 'session-plain',
      provider: 'flash',
      sourceLanguage: 'zh',
      targetLanguages: ['en'],
      durationMs: 1_000,
      rows: [{ id: 'row-1', primaryLanguage: 'en', source: '你好。', startMs: 0, translations: { en: 'Hello.' } }],
      traceId: '   ',
    })

    expect('settings' in input).toBe(false)
    expect('traceId' in input).toBe(false)
  })

  it('keeps every primary-language layout while deriving the summary from the selected layout', () => {
    const input = buildConsumerHistoryInput({
      sessionId: 'session-layouts',
      provider: 'flash-v2',
      sourceLanguage: 'zh',
      targetLanguages: ['ja', 'en'],
      durationMs: 2_000,
      rows: [
        { id: 'en-1', source: '第一句。', startMs: 0, translations: { en: 'First.' }, layoutLanguage: 'en' },
        { id: 'en-2', source: '第二句。', startMs: 1_000, translations: { en: 'Second.' }, layoutLanguage: 'en' },
        { id: 'ja-1', source: '第一句。第二句。', startMs: 0, translations: { ja: '第一文と第二文。' }, layoutLanguage: 'ja' },
      ],
    })

    expect(input.targetLanguage).toBe('ja')
    expect(input.sourceText).toBe('第一句。第二句。')
    expect(input.translationText).toBe('第一文と第二文。')
    expect(input.units.map((unit) => unit.layoutLanguage)).toEqual(['en', 'en', 'ja'])
    expect(consumerHistoryTranscript(input)).toEqual({
      source: '第一句。第二句。',
      translations: new Map([['ja', '第一文と第二文。'], ['en', 'First.\nSecond.']]),
    })
  })

  it('exports saved text without changing punctuation or line breaks', () => {
    const result = consumerHistoryTranscript({
      sourceText: '',
      translationText: 'First, “hello.”\n\nSecond!',
      targetLanguage: 'en',
      units: [],
    })
    expect(result.source).toBe('')
    expect(result.translations.get('en')).toBe('First, “hello.”\n\nSecond!')
    expect(consumerHistoryTranscript({
      sourceText: '',
      translationText: '',
      targetLanguage: 'en',
      units: [{ id: 'older-row', source: '以前の文。', text: 'Older text.' }],
    })).toEqual({ source: '以前の文。', translations: new Map([['en', 'Older text.']]) })
  })

  it('builds input and per-language output ranges without crossing speakers', () => {
    const units = [
      { id: 'a-1', text: 'One.', side: 'a' as const, startMs: 0, outputAudioStarts: { en: 100 }, outputAudioEnds: { en: 700 } },
      { id: 'b-1', text: 'Two.', side: 'b' as const, startMs: 50, outputAudioStarts: { en: 200 } },
      { id: 'a-2', text: 'Three.', side: 'a' as const, startMs: 1_500, outputAudioStarts: { en: 900 } },
      { id: 'b-2', text: 'Four.', side: 'b' as const, startMs: 1_800, outputAudioStarts: { en: 1_200 } },
    ]

    expect(consumerHistoryAudioRange(units, 0)).toEqual({ startMs: 0, endMs: 1_500 })
    expect(consumerHistoryAudioRange(units, 0, 'en')).toEqual({ startMs: 100, endMs: 700 })
    expect(consumerHistoryAudioRange(units, 1, 'en')).toEqual({ startMs: 200, endMs: 1_200 })
    expect(consumerHistoryAudioRange(units, 2, 'ja')).toBeNull()
  })

  it('uses the authenticated consumer endpoints to save, list, load, delete and share', async () => {
    const fetcher = vi.fn<ConsumerFetcher>()
      .mockResolvedValueOnce(response(201, { id: 'history-1', createdAt: '2026-09-01T00:00:00Z' }))
      .mockResolvedValueOnce(response(200, { records: [{ id: 'history-1', targetLanguages: ['en', 'ja'], mode: 'solo' }] }))
      .mockResolvedValueOnce(response(200, { id: 'history-1', units: [] }))
      .mockResolvedValueOnce(response(200, { ok: 'true' }))
      .mockResolvedValueOnce(response(200, { token: 'share-1', path: '/s/share-1', expiresAt: '2026-10-01T00:00:00Z' }))
    const input = buildConsumerHistoryInput({
      sessionId: 'session-1', provider: 'flash', sourceLanguage: 'zh', targetLanguages: ['en'], durationMs: 1000,
      rows: [{ id: 'row-1', source: '你好', startMs: 0, translations: { en: 'Hello' } }],
    })

    expect(await saveConsumerHistory(input, fetcher)).toMatchObject({ id: 'history-1' })
    expect(await listConsumerHistory(fetcher)).toEqual([
      { id: 'history-1', targetLanguages: ['en', 'ja'], mode: 'solo' },
    ])
    expect(await loadConsumerHistory('history-1', fetcher)).toMatchObject({ id: 'history-1' })
    await expect(deleteConsumerHistory('history-1', fetcher)).resolves.toBeUndefined()
    expect(await createConsumerShareLink('history-1', 'https://simultrans-canary.lunalabs.cn', fetcher))
      .toMatchObject({ url: 'https://simultrans-canary.lunalabs.cn/s/share-1' })

    expect(fetcher.mock.calls[0][0]).toBe('/api/consumer/history')
    expect(fetcher.mock.calls[1][0]).toBe('/api/consumer/history')
    expect(fetcher.mock.calls[2][0]).toBe('/api/consumer/history/history-1')
    expect(fetcher.mock.calls[3]).toEqual(['/api/consumer/history/history-1', { method: 'DELETE' }])
    expect(fetcher.mock.calls[4][0]).toBe('/api/consumer/shares')
  })

  it('keeps a synchronous checkpoint until a later authenticated retry succeeds', async () => {
    const values = new Map<string, string>()
    vi.stubGlobal('localStorage', {
      getItem: (key: string) => values.get(key) ?? null,
      setItem: (key: string, value: string) => { values.set(key, value) },
      removeItem: (key: string) => { values.delete(key) },
    })
    values.set('consumer_access_token', `e30.${btoa(JSON.stringify({ sub: 'owner-a' }))}.signature`)
    const input = buildConsumerHistoryInput({
      sessionId: 'cs-interrupted', provider: 'flash-v2', sourceLanguage: 'zh', targetLanguages: ['en'], durationMs: 1000,
      rows: [{ id: 'row-1', source: '你好', startMs: 0, translations: { en: 'Hello' } }],
    })
    checkpointConsumerHistory(input)
    const failed = vi.fn<ConsumerFetcher>().mockRejectedValue(new Error('offline'))
    await expect(retryConsumerHistoryCheckpoints(failed)).resolves.toBe(false)
    const recovered = vi.fn<ConsumerFetcher>().mockResolvedValue(response(201, { id: 'history-1' }))
    await expect(retryConsumerHistoryCheckpoints(recovered)).resolves.toBe(true)
    await expect(retryConsumerHistoryCheckpoints(recovered)).resolves.toBe(false)

    expect(failed).toHaveBeenCalledTimes(1)
    expect(JSON.parse(String(failed.mock.calls[0][1]?.body))).toMatchObject({
      sessionId: 'cs-interrupted',
      abnormalExit: true,
      completionReason: 'client_checkpoint',
    })
    expect(recovered).toHaveBeenCalledTimes(1)
    clearConsumerHistoryCheckpoint(input.sessionId)
  })

  it('keeps interrupted checkpoints isolated to the JWT subject', async () => {
    const values = new Map<string, string>()
    vi.stubGlobal('localStorage', {
      getItem: (key: string) => values.get(key) ?? null,
      setItem: (key: string, value: string) => { values.set(key, value) },
      removeItem: (key: string) => { values.delete(key) },
    })
    const token = (subject: string) => `e30.${btoa(JSON.stringify({ sub: subject }))}.signature`
    values.set('consumer_access_token', token('owner-a'))
    expect(consumerHistoryCheckpointOwner()).toBe('owner-a')
    checkpointConsumerHistory(buildConsumerHistoryInput({
      sessionId: 'cs-owner-a', provider: 'flash-v2', sourceLanguage: 'zh', targetLanguages: ['en'], durationMs: 1000,
      rows: [{ id: 'row-1', source: '私有原文', startMs: 0, translations: { en: 'Private text' } }],
    }))

    values.set('consumer_access_token', token('owner-b'))
    const fetcher = vi.fn<ConsumerFetcher>().mockResolvedValue(response(201, { id: 'history-b' }))
    await retryConsumerHistoryCheckpoints(fetcher)
    expect(fetcher).not.toHaveBeenCalled()
  })

  it('upgrades a legacy checkpoint to an abnormal exit before retrying it', async () => {
    const values = new Map<string, string>()
    vi.stubGlobal('localStorage', {
      getItem: (key: string) => values.get(key) ?? null,
      setItem: (key: string, value: string) => { values.set(key, value) },
      removeItem: (key: string) => { values.delete(key) },
    })
    values.set('consumer_access_token', `e30.${btoa(JSON.stringify({ sub: 'owner-legacy' }))}.signature`)
    const legacy = buildConsumerHistoryInput({
      sessionId: 'cs-legacy', provider: 'flash-v2', sourceLanguage: 'zh', targetLanguages: ['en'], durationMs: 1000,
      rows: [{ id: 'row-1', source: '旧缓存', startMs: 0, translations: { en: 'Legacy cache' } }],
    })
    values.set('simultrans.consumerHistoryCheckpoints.v2:owner-legacy', JSON.stringify([legacy]))
    const fetcher = vi.fn<ConsumerFetcher>().mockResolvedValue(response(201, { id: 'history-legacy' }))

    await retryConsumerHistoryCheckpoints(fetcher)

    expect(JSON.parse(String(fetcher.mock.calls[0][1]?.body))).toMatchObject({
      sessionId: 'cs-legacy',
      abnormalExit: true,
      completionReason: 'client_checkpoint',
    })
  })

  it('looks up the saved history id by session id and treats a missing record as not saved yet', async () => {
    const calls: string[] = []
    const fetcher: ConsumerFetcher = async (path) => {
      calls.push(path)
      if (path.includes('sess-saved')) return response(200, { id: 'history-1', sessionId: 'sess-saved' })
      if (path.includes('sess-old-backend')) return response(405, null)
      if (path.includes('sess-broken')) return response(500, { error: '存储不可用' })
      return response(404, { error: '历史记录尚未保存', code: 'history_not_found' })
    }
    await expect(lookupConsumerHistoryId('sess-saved', fetcher)).resolves.toBe('history-1')
    await expect(lookupConsumerHistoryId('left:right', fetcher)).resolves.toBe('')
    await expect(lookupConsumerHistoryId('sess-old-backend', fetcher)).resolves.toBe('')
    await expect(lookupConsumerHistoryId('sess-broken', fetcher)).rejects.toThrow('存储不可用')
    await expect(lookupConsumerHistoryId('', fetcher)).resolves.toBe('')
    expect(calls).toEqual([
      '/api/consumer/history/lookup?sessionId=sess-saved',
      '/api/consumer/history/lookup?sessionId=left%3Aright',
      '/api/consumer/history/lookup?sessionId=sess-old-backend',
      '/api/consumer/history/lookup?sessionId=sess-broken',
    ])
  })

  it('loads authenticated server audio for a recovered session', async () => {
    const blob = new Blob(['wav'], { type: 'audio/wav' })
    const fetcher = vi.fn<ConsumerFetcher>().mockResolvedValue({
      ok: true, status: 200, blob: async () => blob,
    } as Response)

    await expect(loadConsumerHistoryAudio('history-1', 'cs-1', 'output-en', fetcher)).resolves.toBe(blob)
    expect(fetcher.mock.calls[0][0]).toBe('/api/consumer/history/history-1/audio/output-en?sessionId=cs-1')
  })
})

describe('subtitle export (.srt / .vtt)', () => {
  const record = {
    targetLanguage: 'en',
    durationMs: 9_000,
    units: [
      { id: 'u1', text: 'Hello everyone.', source: '大家好。', translations: { en: 'Hello everyone.' }, startMs: 0 },
      { id: 'u2', text: 'Today we talk about AI.', source: '今天我们谈谈人工智能。', translations: { en: 'Today we talk about AI.' }, startMs: 4_000 },
      { id: 'u3', text: 'Thank you.', source: '谢谢。', translations: { en: 'Thank you.' }, startMs: 7_500 },
    ],
  }

  it('formats SRT with a comma and WebVTT with a dot, padding every field', () => {
    expect(formatSubtitleTimestamp(0, 'srt')).toBe('00:00:00,000')
    expect(formatSubtitleTimestamp(0, 'vtt')).toBe('00:00:00.000')
    expect(formatSubtitleTimestamp(3_661_001, 'srt')).toBe('01:01:01,001')
    expect(formatSubtitleTimestamp(3_661_001, 'vtt')).toBe('01:01:01.001')
    expect(formatSubtitleTimestamp(59_999.6, 'srt')).toBe('00:01:00,000')
    expect(formatSubtitleTimestamp(360_000_000, 'vtt')).toBe('100:00:00.000')
  })

  it('clamps negative and non-finite timestamps to zero', () => {
    expect(formatSubtitleTimestamp(-5, 'srt')).toBe('00:00:00,000')
    expect(formatSubtitleTimestamp(Number.NaN, 'vtt')).toBe('00:00:00.000')
    expect(formatSubtitleTimestamp(Number.POSITIVE_INFINITY, 'srt')).toBe('00:00:00,000')
  })

  it('writes a numbered, blank-line separated SRT of the translation', () => {
    expect(consumerHistorySubtitles(record, { format: 'srt', content: 'translation' })).toBe([
      '1',
      '00:00:00,000 --> 00:00:04,000',
      'Hello everyone.',
      '',
      '2',
      '00:00:04,000 --> 00:00:07,500',
      'Today we talk about AI.',
      '',
      '3',
      '00:00:07,500 --> 00:00:09,000',
      'Thank you.',
      '',
    ].join('\n'))
  })

  it('writes WebVTT with the WEBVTT header and no cue numbers', () => {
    const vtt = consumerHistorySubtitles(record, { format: 'vtt', content: 'source' })
    expect(vtt.startsWith('WEBVTT\n\n00:00:00.000 --> 00:00:04.000\n大家好。\n\n')).toBe(true)
    expect(vtt).not.toMatch(/^\d+$/m)
    expect(vtt.endsWith('谢谢。\n')).toBe(true)
  })

  it('stacks the source above the translation for bilingual cues', () => {
    expect(consumerHistorySubtitleCues(record, { content: 'bilingual' })[0]).toEqual({
      startMs: 0,
      endMs: 4_000,
      text: '大家好。\nHello everyone.',
    })
  })

  it('picks the requested translation language and its layout only', () => {
    const multi = {
      targetLanguage: 'ja',
      durationMs: 3_000,
      units: [
        { id: 'en-1', text: 'First.', source: '第一句。', translations: { en: 'First.' }, layoutLanguage: 'en', startMs: 0 },
        { id: 'ja-1', text: '第一文。', source: '第一句。', translations: { ja: '第一文。' }, layoutLanguage: 'ja', startMs: 0 },
        { id: 'en-2', text: 'Second.', source: '第二句。', translations: { en: 'Second.' }, layoutLanguage: 'en', startMs: 1_500 },
      ],
    }
    expect(consumerHistorySubtitleCues(multi, { content: 'translation', language: 'en' }).map(cue => cue.text)).toEqual(['First.', 'Second.'])
    expect(consumerHistorySubtitleCues(multi, { content: 'translation' }).map(cue => cue.text)).toEqual(['第一文。'])
    expect(consumerHistorySubtitleCues(multi, { content: 'bilingual', language: 'en' })[1].text).toBe('第二句。\nSecond.')
  })

  it('falls back to the unit text for older records without a translations map', () => {
    const older = { targetLanguage: 'en', durationMs: 2_000, units: [{ id: 'o1', text: 'Older text.', source: '以前の文。', startMs: 0 }] }
    expect(consumerHistorySubtitleCues(older, { content: 'translation' })[0].text).toBe('Older text.')
    expect(consumerHistorySubtitleCues(older, { content: 'translation', language: 'ja' })).toEqual([])
  })

  it('returns an empty file for empty, untimed or text-less units', () => {
    expect(consumerHistorySubtitles({ targetLanguage: 'en', durationMs: 0, units: [] }, { format: 'srt', content: 'bilingual' })).toBe('')
    expect(consumerHistorySubtitles({ targetLanguage: 'en', durationMs: 0, units: [] }, { format: 'vtt', content: 'bilingual' })).toBe('')
    expect(serializeSubtitleCues([], 'vtt')).toBe('')
    // No startMs (older records) or a negative / NaN one: not timeable, so skipped.
    expect(consumerHistorySubtitleCues({
      targetLanguage: 'en',
      durationMs: 5_000,
      units: [
        { id: 'a', text: 'No timing.', source: 'x' },
        { id: 'b', text: 'Negative.', source: 'y', startMs: -1 },
        { id: 'c', text: 'Not a number.', source: 'z', startMs: Number.NaN },
      ],
    }, { content: 'translation' })).toEqual([])
    // Whitespace-only text does not make a cue; a source-only cue survives in bilingual mode.
    const sparse = {
      targetLanguage: 'en',
      durationMs: 4_000,
      units: [
        { id: 'blank', text: '  ', source: ' \n ', translations: { en: '  ' }, startMs: 0 },
        { id: 'src', text: '', source: 'Only source.', translations: {}, startMs: 1_000 },
      ],
    }
    expect(consumerHistorySubtitleCues(sparse, { content: 'bilingual' })).toEqual([{ startMs: 1_000, endMs: 4_000, text: 'Only source.' }])
    expect(consumerHistorySubtitleCues(sparse, { content: 'translation' })).toEqual([])
  })

  it('keeps cue times ordered, never overlapping, and caps long pauses', () => {
    const cues = consumerHistorySubtitleCues({
      targetLanguage: 'en',
      durationMs: 60_000,
      units: [
        { id: 'late', text: 'Third.', translations: { en: 'Third.' }, startMs: 40_000 },
        { id: 'first', text: 'First.', translations: { en: 'First.' }, startMs: 0 },
        { id: 'quick', text: 'Second.', translations: { en: 'Second.' }, startMs: 200 },
      ],
    }, { content: 'translation' })
    expect(cues.map(cue => cue.text)).toEqual(['First.', 'Second.', 'Third.'])
    // A cue ends where the next sentence starts, even when that is shorter than SUBTITLE_MIN_CUE_MS.
    expect(cues[0]).toEqual({ startMs: 0, endMs: 200, text: 'First.' })
    // A pause longer than SUBTITLE_MAX_CUE_MS is cut off instead of keeping the cue on screen.
    expect(cues[1].endMs).toBe(200 + SUBTITLE_MAX_CUE_MS)
    expect(cues[2].endMs).toBe(40_000 + SUBTITLE_MAX_CUE_MS)
    expect(cues.every((cue, index) => index === 0 || cue.startMs >= cues[index - 1].endMs)).toBe(true)
    // The last cue is never shorter than SUBTITLE_MIN_CUE_MS, even when the saved duration ends right after it.
    expect(consumerHistorySubtitleCues({ targetLanguage: 'en', durationMs: 5_200, units: [{ id: 'y', text: 'Tail.', startMs: 5_000 }] }, { content: 'translation' })[0].endMs)
      .toBe(5_000 + SUBTITLE_MIN_CUE_MS)
    // The last cue with no known duration still gets a visible length.
    expect(consumerHistorySubtitleCues({ targetLanguage: 'en', durationMs: 0, units: [{ id: 'x', text: 'Tail.', startMs: 5_000 }] }, { content: 'translation' })[0])
      .toEqual({ startMs: 5_000, endMs: 5_000 + SUBTITLE_MAX_CUE_MS, text: 'Tail.' })
  })

  it('keeps blank lines out of cue text and escapes markup only in WebVTT', () => {
    const risky = {
      targetLanguage: 'en',
      durationMs: 3_000,
      units: [{ id: 'r', text: 'x', source: 'A & B', translations: { en: 'one\r\n\r\n  two <b> --> three' }, startMs: 0 }],
    }
    const srt = consumerHistorySubtitles(risky, { format: 'srt', content: 'bilingual' })
    expect(srt).toBe('1\n00:00:00,000 --> 00:00:03,000\nA & B\none\ntwo <b> --> three\n')
    const vtt = consumerHistorySubtitles(risky, { format: 'vtt', content: 'bilingual' })
    expect(vtt).toBe('WEBVTT\n\n00:00:00.000 --> 00:00:03.000\nA &amp; B\none\ntwo &lt;b&gt; --&gt; three\n')
  })
})