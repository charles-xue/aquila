import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { pcm16Rms } from '@simultrans/ui-shared/src/audio'
import { translateUiLabel } from './i18n'
import {
  MIC_SILENCE_ENERGY_THRESHOLD,
  MIC_SILENCE_TIMEOUT_MS,
  MIC_SILENCE_WARNING_KEY,
  createMicSilenceDetector,
} from './micSilenceWarning'

function pcm16Constant(sampleValue: number, sampleCount = 160): Uint8Array {
  const bytes = new Uint8Array(sampleCount * 2)
  const view = new DataView(bytes.buffer)
  for (let index = 0; index < sampleCount; index += 1) {
    view.setInt16(index * 2, sampleValue, true)
  }
  return bytes
}

describe('pcm16Rms', () => {
  it('returns 0 for empty or silent PCM16 buffers', () => {
    expect(pcm16Rms(new Uint8Array(0))).toBe(0)
    expect(pcm16Rms(new Uint8Array(1))).toBe(0)
    expect(pcm16Rms(pcm16Constant(0))).toBe(0)
  })

  it('computes normalized RMS in [0, 1] for low noise and speech', () => {
    const lowNoise = pcm16Rms(pcm16Constant(50))
    const speech = pcm16Rms(pcm16Constant(2000))
    expect(lowNoise).toBeLessThan(MIC_SILENCE_ENERGY_THRESHOLD)
    expect(speech).toBeGreaterThanOrEqual(MIC_SILENCE_ENERGY_THRESHOLD)
    expect(pcm16Rms(pcm16Constant(-32768))).toBeCloseTo(1, 5)
  })
})

describe('createMicSilenceDetector', () => {
  beforeEach(() => { vi.useFakeTimers() })
  afterEach(() => { vi.useRealTimers() })

  it('shows the warning after 5 seconds of initial silence and not before', () => {
    const onChange = vi.fn()
    const detector = createMicSilenceDetector({ onChange })

    detector.start()
    vi.advanceTimersByTime(MIC_SILENCE_TIMEOUT_MS - 1)
    expect(detector.isWarning()).toBe(false)
    expect(onChange).not.toHaveBeenCalled()

    vi.advanceTimersByTime(1)
    expect(detector.isWarning()).toBe(true)
    expect(onChange).toHaveBeenCalledTimes(1)
    expect(onChange).toHaveBeenLastCalledWith(true)
    detector.dispose()
  })

  it('ignores sub-threshold noise and dismisses immediately on speech energy', () => {
    const onChange = vi.fn()
    const detector = createMicSilenceDetector({ onChange })

    detector.start()
    detector.observeEnergy(MIC_SILENCE_ENERGY_THRESHOLD * 0.5)
    vi.advanceTimersByTime(MIC_SILENCE_TIMEOUT_MS)
    expect(detector.isWarning()).toBe(true)

    detector.observeEnergy(MIC_SILENCE_ENERGY_THRESHOLD * 0.5)
    expect(detector.isWarning()).toBe(true)

    detector.observeEnergy(MIC_SILENCE_ENERGY_THRESHOLD)
    expect(detector.isWarning()).toBe(false)
    expect(detector.hasSpeechDetected()).toBe(true)
    expect(onChange).toHaveBeenLastCalledWith(false)

    // Subsequent silence must never re-trigger the warning in the same session.
    detector.observeEnergy(0)
    vi.advanceTimersByTime(MIC_SILENCE_TIMEOUT_MS * 3)
    expect(detector.isWarning()).toBe(false)
    expect(onChange).toHaveBeenCalledTimes(2)
    detector.dispose()
  })

  it('never triggers when speech is detected before the 5 second timeout', () => {
    const onChange = vi.fn()
    const detector = createMicSilenceDetector({ onChange })

    detector.start()
    vi.advanceTimersByTime(2000)
    detector.observeEnergy(0.05)
    vi.advanceTimersByTime(MIC_SILENCE_TIMEOUT_MS * 2)

    expect(detector.isWarning()).toBe(false)
    expect(onChange).not.toHaveBeenCalled()
    detector.dispose()
  })

  it('dismisses and suppresses the warning when transcript activity is reported', () => {
    const onChange = vi.fn()
    const detector = createMicSilenceDetector({ onChange })

    detector.start()
    vi.advanceTimersByTime(MIC_SILENCE_TIMEOUT_MS)
    expect(detector.isWarning()).toBe(true)

    detector.markSpeechDetected()
    expect(detector.isWarning()).toBe(false)
    expect(onChange).toHaveBeenLastCalledWith(false)
    detector.dispose()
  })

  it('pauses without warning and restarts cleanly on resume or new session', () => {
    const onChange = vi.fn()
    const detector = createMicSilenceDetector({ onChange })

    detector.start()
    vi.advanceTimersByTime(3000)
    detector.pause()
    vi.advanceTimersByTime(MIC_SILENCE_TIMEOUT_MS * 2)
    expect(detector.isWarning()).toBe(false)

    // Resuming before any speech restarts the 5 s window.
    detector.start()
    vi.advanceTimersByTime(MIC_SILENCE_TIMEOUT_MS)
    expect(detector.isWarning()).toBe(true)

    // Resetting clears the session latch so a new session detects silence again.
    detector.observeEnergy(0.1)
    expect(detector.isWarning()).toBe(false)
    detector.reset()
    detector.start()
    vi.advanceTimersByTime(MIC_SILENCE_TIMEOUT_MS)
    expect(detector.isWarning()).toBe(true)
    detector.dispose()
  })
})

describe('microphone silence warning localization', () => {
  it('provides localized copy in zh-CN, en, and de', () => {
    expect(translateUiLabel(MIC_SILENCE_WARNING_KEY, 'zh-CN')).toBe(MIC_SILENCE_WARNING_KEY)
    expect(translateUiLabel(MIC_SILENCE_WARNING_KEY, 'en')).toBe('No speech detected — check your microphone and input volume.')
    expect(translateUiLabel(MIC_SILENCE_WARNING_KEY, 'de')).not.toBe(MIC_SILENCE_WARNING_KEY)
    expect(translateUiLabel(MIC_SILENCE_WARNING_KEY, 'de')).toContain('Mikrofon')
  })
})
