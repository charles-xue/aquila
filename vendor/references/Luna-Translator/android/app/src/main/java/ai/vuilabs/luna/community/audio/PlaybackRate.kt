package ai.vuilabs.luna.community.audio

/**
 * 历史回放的倍速解析（finished-09）。
 *
 * 桥接入口拿到的是 JS 侧 `clampPlaybackRate` 已经夹好的值（mobile/src/native/
 * simulAudio.ts），这里只做同口径的区间夹取，不再按档位自己判一遍——原来的
 * `if (rate >= 2) 2f else 1f` 会把 1.25 / 1.5 静默压成 1x，界面 chip 显示 1.25x
 * 而耳朵听到的是 1x，比「不支持」更糟（HistoryAudioPlayer 里那条注释写的就是
 * 这件事）。iOS 侧同口径：`Float(min(2.0, max(0.5, rate)))`。
 *
 * [0.5, 2] 是两端原生的共同交集：MediaPlayer.setSpeed 在这个范围内可用，
 * 设不上会落到 HistoryAudioPlayer 的 playback_rate_unsupported 错误。
 */
const val MIN_PLAYBACK_RATE = 0.5
const val MAX_PLAYBACK_RATE = 2.0

/**
 * 把桥接参数里的 `rate` 解析成播放器倍速。
 *
 * @param rate 桥接参数里的原始值；缺省 / 非有限值一律回 1f（与 JS 侧一致）。
 */
fun parsePlaybackRate(rate: Double?): Float {
  if (rate == null || !rate.isFinite()) return 1f
  return rate.coerceIn(MIN_PLAYBACK_RATE, MAX_PLAYBACK_RATE).toFloat()
}
