package ai.vuilabs.luna.community.audio

import android.media.AudioManager

/** 历史回放收到焦点变化后该做的事（finished-x5）。 */
enum class AudioFocusAction {
  /** 什么都不做（重复通知、不认识的值）。 */
  NONE,

  /** 暂停但保留播放器与位置，等焦点回来接着播。 */
  PAUSE,

  /** 从暂停位置继续播。 */
  RESUME,

  /** 永久失去焦点：停止并释放。 */
  STOP,
}

/**
 * 焦点变化 → 动作的纯映射（finished-x5）。
 *
 * 改动前 `change <= AUDIOFOCUS_LOSS` 一刀切成 error + release：一条微信提示音
 * （LOSS_TRANSIENT）就把正在听的历史回放判成「音频加载失败，请检查网络」，
 * 用户还得重新点开、从头再播。短暂失焦本来就该暂停、回来再继续。
 */
object AudioFocusPolicy {

  /**
   * @param change AudioManager 的 AUDIOFOCUS_* 回调值。
   * @param pausedByFocus 当前是否**因为失焦**而处在暂停态。
   */
  fun onFocusChange(change: Int, pausedByFocus: Boolean): AudioFocusAction = when (change) {
    // 别人要长期占用（导航播报之外的音乐、通话）：焦点不会自己回来，停。
    AudioManager.AUDIOFOCUS_LOSS -> AudioFocusAction.STOP
    // 短暂占用（提示音、导航播报）。CAN_DUCK 本可以压低音量继续播，但历史回放
    // 是「听清每个字」的场景，压低不如暂停——按同一档处理。
    AudioManager.AUDIOFOCUS_LOSS_TRANSIENT,
    AudioManager.AUDIOFOCUS_LOSS_TRANSIENT_CAN_DUCK,
    -> if (pausedByFocus) AudioFocusAction.NONE else AudioFocusAction.PAUSE
    // 焦点回来了：只有「是我们自己让出去的」才自动续播，用户手动暂停的不抢戏。
    AudioManager.AUDIOFOCUS_GAIN,
    AudioManager.AUDIOFOCUS_GAIN_TRANSIENT,
    AudioManager.AUDIOFOCUS_GAIN_TRANSIENT_MAY_DUCK,
    AudioManager.AUDIOFOCUS_GAIN_TRANSIENT_EXCLUSIVE,
    -> if (pausedByFocus) AudioFocusAction.RESUME else AudioFocusAction.NONE
    else -> AudioFocusAction.NONE
  }
}
