import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { createPCMStreamPlayer } from '@simultrans/ui-shared/src/audio'
import {
  DEFAULT_LIVE_TTS_PLAYBACK_RATE,
  LIVE_TTS_PLAYBACK_RATES,
  LIVE_TTS_PLAYBACK_RATE_KEY,
  clampLiveTtsPlaybackRate,
  formatLiveTtsPlaybackRate,
  normalizeLiveTtsPlaybackRate,
  readLiveTtsPlaybackRate,
  saveLiveTtsPlaybackRate,
} from './liveTtsPlaybackRate'

function stubStorage(initial: Record<string, string> = {}) {
  const store = new Map(Object.entries(initial))
  vi.stubGlobal('localStorage', {
    getItem: (key: string) => store.get(key) ?? null,
    setItem: (key: string, value: string) => { store.set(key, value) },
  })
  return store
}

describe('live TTS playback rate', () => {
  beforeEach(() => { stubStorage() })
  afterEach(() => { vi.unstubAllGlobals() })

  it('offers 0.75x–1.5x with a 1.0x default', () => {
    expect([...LIVE_TTS_PLAYBACK_RATES]).toEqual([0.75, 0.9, 1, 1.25, 1.5])
    expect(DEFAULT_LIVE_TTS_PLAYBACK_RATE).toBe(1)
  })

  it('clamps out-of-range and invalid values', () => {
    expect(clampLiveTtsPlaybackRate(0.1)).toBe(0.75)
    expect(clampLiveTtsPlaybackRate(3)).toBe(1.5)
    expect(clampLiveTtsPlaybackRate(1.1)).toBe(1.1)
    for (const bad of [NaN, Infinity, -Infinity, '1.5', null, undefined]) expect(clampLiveTtsPlaybackRate(bad)).toBe(1)
  })

  it('snaps to the nearest preset', () => {
    expect(normalizeLiveTtsPlaybackRate(0.8)).toBe(0.75)
    expect(normalizeLiveTtsPlaybackRate(1.3)).toBe(1.25)
    expect(normalizeLiveTtsPlaybackRate(2)).toBe(1.5)
    expect(normalizeLiveTtsPlaybackRate(NaN)).toBe(1)
  })

  it('persists to localStorage and reads back', () => {
    expect(readLiveTtsPlaybackRate()).toBe(1)
    saveLiveTtsPlaybackRate(1.25)
    expect(localStorage.getItem(LIVE_TTS_PLAYBACK_RATE_KEY)).toBe('1.25')
    expect(readLiveTtsPlaybackRate()).toBe(1.25)
  })

  it('falls back to 1.0x on dirty stored values or unavailable storage', () => {
    stubStorage({ [LIVE_TTS_PLAYBACK_RATE_KEY]: 'abc' })
    expect(readLiveTtsPlaybackRate()).toBe(1)
    stubStorage({ [LIVE_TTS_PLAYBACK_RATE_KEY]: '9' })
    expect(readLiveTtsPlaybackRate()).toBe(1.5)
    stubStorage({ [LIVE_TTS_PLAYBACK_RATE_KEY]: '' })
    expect(readLiveTtsPlaybackRate()).toBe(1)
    stubStorage({ [LIVE_TTS_PLAYBACK_RATE_KEY]: '   ' })
    expect(readLiveTtsPlaybackRate()).toBe(1)
    vi.stubGlobal('localStorage', { getItem: () => { throw new Error('denied') } })
    expect(readLiveTtsPlaybackRate()).toBe(1)
  })

  it('swallows storage write errors', () => {
    vi.stubGlobal('localStorage', { setItem: () => { throw new Error('quota') } })
    expect(() => saveLiveTtsPlaybackRate(1.25)).not.toThrow()
  })

  it('formats labels with one decimal for whole numbers', () => {
    expect(LIVE_TTS_PLAYBACK_RATES.map(formatLiveTtsPlaybackRate)).toEqual(['0.75x', '0.9x', '1.0x', '1.25x', '1.5x'])
  })
})

describe('PCM player playback rate', () => {
  let context: { currentTime: number }
  const sources: Array<{ playbackRate: { value: number }; start: ReturnType<typeof vi.fn>; onended: (() => void) | null }> = []

  beforeEach(() => {
    sources.length = 0
    class FakeContext {
      state = 'running'
      currentTime = 0
      constructor() { context = this }
      destination = {}
      createGain() { return { gain: { value: 1 }, connect() {}, disconnect() {} } }
      createBuffer(_channels: number, length: number, sampleRate: number) {
        return { duration: length / sampleRate, copyToChannel() {} }
      }
      createBufferSource() {
        const source = { buffer: null, playbackRate: { value: 1 }, start: vi.fn(), stop() {}, connect() {}, disconnect() {}, onended: null }
        sources.push(source)
        return source
      }
      resume() { return Promise.resolve() }
      close() { return Promise.resolve() }
      addEventListener() {}
      removeEventListener() {}
    }
    vi.stubGlobal('AudioContext', FakeContext)
    vi.stubGlobal('window', globalThis)
  })
  afterEach(() => { vi.unstubAllGlobals() })

  // 1 秒 @ 1kHz 的 PCM16。
  const pcm = () => new Uint8Array(2000)

  it('applies the rate to future chunks and keeps queued chunks gapless', async () => {
    const player = await createPCMStreamPlayer()
    player.push(pcm(), 1000)
    player.setPlaybackRate?.(2) // 夹到 1.5
    player.push(pcm(), 1000)
    player.setPlaybackRate?.(0.75)
    player.push(pcm(), 1000)

    expect(sources.map(source => source.playbackRate.value)).toEqual([1, 1.5, 0.75])
    const starts = sources.map(source => source.start.mock.calls[0][0] as number)
    expect(starts[1]).toBeCloseTo(starts[0] + 1)
    expect(starts[2]).toBeCloseTo(starts[1] + 1 / 1.5)
    expect(player.getBufferedDurationMs?.()).toBeCloseTo((starts[2] + 1 / 0.75) * 1000)
    await player.close()
  })

  it('fires onStart/onEnded and drains on the effective duration at a non-1.0 rate', async () => {
    vi.useFakeTimers()
    try {
      const player = await createPCMStreamPlayer()
      player.setPlaybackRate?.(1.25)
      const events: string[] = []
      player.push(pcm(), 1000, { onStart: () => events.push('start'), onEnded: () => events.push('end') })
      const source = sources[0]
      const startTime = source.start.mock.calls[0][0] as number // 0.03
      const endTime = startTime + 1 / 1.25 // 0.83，而非 1.03

      let drained = false
      const draining = player.drain().then(() => { drained = true })

      context.currentTime = startTime
      await vi.advanceTimersByTimeAsync(40)
      expect(events).toEqual(['start'])
      expect(drained).toBe(false) // 播放中：drain 必须仍处于 pending

      // 已过 1/1.25 的有效时长但未到原时长：渲染结束后应立即结束。
      context.currentTime = endTime + 0.01
      source.onended?.()
      await vi.advanceTimersByTimeAsync(20)
      expect(events).toEqual(['start', 'end'])
      await Promise.resolve()
      await draining
      expect(drained).toBe(true)
      await player.close()
    } finally {
      vi.useRealTimers()
    }
  })

  it('ignores non-finite rates', async () => {
    const player = await createPCMStreamPlayer()
    player.setPlaybackRate?.(1.25)
    player.setPlaybackRate?.(NaN)
    player.push(pcm(), 1000)
    expect(sources[0].playbackRate.value).toBe(1.25)
    await player.close()
  })
})
