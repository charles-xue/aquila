import { useCallback, useEffect, useRef, useState } from 'react'

export const MIC_SILENCE_WARNING_KEY = '未检测到语音，请检查麦克风和输入音量。'
export const MIC_SILENCE_TIMEOUT_MS = 5000
/** Normalized PCM16 RMS energy threshold (~ -42 dBFS) to distinguish speech from muted/idle mic noise. */
export const MIC_SILENCE_ENERGY_THRESHOLD = 0.008

export type MicSilenceDetectorOptions = {
  timeoutMs?: number
  threshold?: number
  onChange: (warning: boolean) => void
}

export type MicSilenceDetector = {
  start: () => void
  pause: () => void
  observeEnergy: (rms: number) => void
  markSpeechDetected: () => void
  reset: () => void
  dispose: () => void
  isWarning: () => boolean
  hasSpeechDetected: () => boolean
}

/**
 * Tracks initial silence after live capture begins.
 *
 * Triggers a warning once if no audio energy above `threshold` arrives within `timeoutMs`,
 * auto-dismisses as soon as speech is detected, and never re-triggers for the rest of the session.
 */
export function createMicSilenceDetector(options: MicSilenceDetectorOptions): MicSilenceDetector {
  const timeoutMs = options.timeoutMs ?? MIC_SILENCE_TIMEOUT_MS
  const threshold = options.threshold ?? MIC_SILENCE_ENERGY_THRESHOLD

  let active = false
  let speechDetected = false
  let warning = false
  let timer: ReturnType<typeof setTimeout> | null = null

  const clearTimer = () => {
    if (timer !== null) {
      clearTimeout(timer)
      timer = null
    }
  }

  const setWarning = (next: boolean) => {
    if (warning === next) return
    warning = next
    options.onChange(next)
  }

  const markSpeechDetected = () => {
    if (speechDetected) return
    speechDetected = true
    clearTimer()
    setWarning(false)
  }

  const start = () => {
    active = true
    if (speechDetected || warning || timer !== null) return
    timer = setTimeout(() => {
      timer = null
      if (active && !speechDetected) setWarning(true)
    }, timeoutMs)
  }

  const pause = () => {
    active = false
    clearTimer()
    setWarning(false)
  }

  const observeEnergy = (rms: number) => {
    if (!active || speechDetected) return
    if (Number.isFinite(rms) && rms >= threshold) markSpeechDetected()
  }

  const reset = () => {
    active = false
    speechDetected = false
    clearTimer()
    setWarning(false)
  }

  const dispose = () => {
    active = false
    clearTimer()
  }

  return {
    start,
    pause,
    observeEnergy,
    markSpeechDetected,
    reset,
    dispose,
    isWarning: () => warning,
    hasSpeechDetected: () => speechDetected,
  }
}

export function useMicSilenceWarning(options: {
  active: boolean
  paused?: boolean
  hasTranscript?: boolean
  enabled?: boolean
  timeoutMs?: number
  threshold?: number
}) {
  const { active, paused = false, hasTranscript = false, enabled = true, timeoutMs, threshold } = options
  const [warning, setWarning] = useState(false)
  const detectorRef = useRef<MicSilenceDetector | null>(null)

  if (detectorRef.current === null) {
    detectorRef.current = createMicSilenceDetector({
      timeoutMs,
      threshold,
      onChange: setWarning,
    })
  }

  useEffect(() => {
    const detector = detectorRef.current
    return () => { detector?.dispose() }
  }, [])

  useEffect(() => {
    const detector = detectorRef.current!
    if (!enabled || !active) {
      detector.reset()
      return
    }
    if (paused) {
      detector.pause()
      return
    }
    detector.start()
  }, [active, paused, enabled])

  useEffect(() => {
    if (hasTranscript) detectorRef.current?.markSpeechDetected()
  }, [hasTranscript])

  const onInputAudioEnergy = useCallback((rms: number) => {
    detectorRef.current?.observeEnergy(rms)
  }, [])

  return { warning, onInputAudioEnergy }
}
