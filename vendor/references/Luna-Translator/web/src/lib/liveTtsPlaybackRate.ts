import { useCallback, useState } from 'react'
import { LIVE_TTS_MAX_PLAYBACK_RATE, LIVE_TTS_MIN_PLAYBACK_RATE } from '@simultrans/ui-shared/src/audio'

/**
 * 实时译文语音的播放倍速（#72）。
 *
 * 与 `@simultrans/core/playbackRate` 的历史回放档位（1 / 1.25 / 1.5 / 2，受 iOS 上限约束）
 * 互相独立：这里是同传中听译文用的 0.75–1.5，默认 1.0，按档位持久化到 localStorage。
 * 注意：Web Audio 的 `AudioBufferSourceNode.playbackRate` 是变速变调，浏览器没有现成的保持音高入口。
 */
export const LIVE_TTS_PLAYBACK_RATE_KEY = 'simultrans.liveTtsPlaybackRate'
export const LIVE_TTS_PLAYBACK_RATES = [0.75, 0.9, 1, 1.25, 1.5] as const
export const DEFAULT_LIVE_TTS_PLAYBACK_RATE = 1

/** 夹到合法区间；NaN / Infinity / 非数字回默认 1.0。 */
export function clampLiveTtsPlaybackRate(rate: unknown): number {
  if (typeof rate !== 'number' || !Number.isFinite(rate)) return DEFAULT_LIVE_TTS_PLAYBACK_RATE
  return Math.max(LIVE_TTS_MIN_PLAYBACK_RATE, Math.min(LIVE_TTS_MAX_PLAYBACK_RATE, rate))
}

/** 吸附到最近的一档；脏值先夹紧再取最近档。 */
export function normalizeLiveTtsPlaybackRate(rate: unknown): number {
  const clamped = clampLiveTtsPlaybackRate(rate)
  return LIVE_TTS_PLAYBACK_RATES.reduce((best, candidate) => (
    Math.abs(candidate - clamped) < Math.abs(best - clamped) ? candidate : best
  ))
}

export function formatLiveTtsPlaybackRate(rate: number): string {
  return `${Number.isInteger(rate) ? rate.toFixed(1) : rate}x`
}

export function readLiveTtsPlaybackRate(): number {
  try {
    const raw = localStorage.getItem(LIVE_TTS_PLAYBACK_RATE_KEY)
    return raw === null || raw.trim() === '' ? DEFAULT_LIVE_TTS_PLAYBACK_RATE : normalizeLiveTtsPlaybackRate(Number(raw))
  } catch { return DEFAULT_LIVE_TTS_PLAYBACK_RATE }
}

export function saveLiveTtsPlaybackRate(rate: number): void {
  try {
    localStorage.setItem(LIVE_TTS_PLAYBACK_RATE_KEY, String(normalizeLiveTtsPlaybackRate(rate)))
  } catch { /* 已即时生效，仅持久化失败 */ }
}

/** 所有实时模式共用：读取已保存的倍速，修改时即时生效并持久化。 */
export function useLiveTtsPlaybackRate(): [number, (value: string | number) => void] {
  const [rate, setRate] = useState(readLiveTtsPlaybackRate)
  const update = useCallback((value: string | number) => {
    const next = normalizeLiveTtsPlaybackRate(Number(value))
    setRate(next)
    saveLiveTtsPlaybackRate(next)
  }, [])
  return [rate, update]
}

export const LIVE_TTS_PLAYBACK_RATE_OPTIONS = LIVE_TTS_PLAYBACK_RATES.map(rate => ({ value: String(rate), label: formatLiveTtsPlaybackRate(rate) }))
