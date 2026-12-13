package ai.vuilabs.luna.community.audio

import android.media.AudioManager
import org.junit.Assert.assertEquals
import org.junit.Test

/** finished-x5：历史回放的音频焦点处置。 */
class AudioFocusPolicyTest {

  @Test
  fun transientLossPausesInsteadOfFailing() {
    // 一条微信提示音 / 导航播报：暂停，不是「音频加载失败，请检查网络」。
    assertEquals(
      AudioFocusAction.PAUSE,
      AudioFocusPolicy.onFocusChange(AudioManager.AUDIOFOCUS_LOSS_TRANSIENT, false),
    )
    assertEquals(
      AudioFocusAction.PAUSE,
      AudioFocusPolicy.onFocusChange(AudioManager.AUDIOFOCUS_LOSS_TRANSIENT_CAN_DUCK, false),
    )
  }

  @Test
  fun repeatedTransientLossIsIdempotent() {
    assertEquals(
      AudioFocusAction.NONE,
      AudioFocusPolicy.onFocusChange(AudioManager.AUDIOFOCUS_LOSS_TRANSIENT, true),
    )
  }

  @Test
  fun gainResumesOnlyWhatFocusItselfPaused() {
    assertEquals(
      AudioFocusAction.RESUME,
      AudioFocusPolicy.onFocusChange(AudioManager.AUDIOFOCUS_GAIN, true),
    )
    assertEquals(
      AudioFocusAction.RESUME,
      AudioFocusPolicy.onFocusChange(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT, true),
    )
    // 不是我们让出去的（本来就没在因失焦暂停）：别抢戏。
    assertEquals(
      AudioFocusAction.NONE,
      AudioFocusPolicy.onFocusChange(AudioManager.AUDIOFOCUS_GAIN, false),
    )
  }

  @Test
  fun permanentLossStops() {
    assertEquals(
      AudioFocusAction.STOP,
      AudioFocusPolicy.onFocusChange(AudioManager.AUDIOFOCUS_LOSS, false),
    )
    assertEquals(
      AudioFocusAction.STOP,
      AudioFocusPolicy.onFocusChange(AudioManager.AUDIOFOCUS_LOSS, true),
    )
  }

  @Test
  fun unknownValuesDoNothing() {
    assertEquals(AudioFocusAction.NONE, AudioFocusPolicy.onFocusChange(0, false))
    assertEquals(AudioFocusAction.NONE, AudioFocusPolicy.onFocusChange(-99, true))
    assertEquals(AudioFocusAction.NONE, AudioFocusPolicy.onFocusChange(99, true))
  }

  @Test
  fun aTransientLossFollowedByGainKeepsThePlayerAlive() {
    // 走一遍完整时序：播放中 → 失焦暂停 → 焦点回来续播。全程没有 STOP。
    var pausedByFocus = false
    val first = AudioFocusPolicy.onFocusChange(AudioManager.AUDIOFOCUS_LOSS_TRANSIENT, pausedByFocus)
    assertEquals(AudioFocusAction.PAUSE, first)
    pausedByFocus = true
    val second = AudioFocusPolicy.onFocusChange(AudioManager.AUDIOFOCUS_GAIN, pausedByFocus)
    assertEquals(AudioFocusAction.RESUME, second)
    pausedByFocus = false
    assertEquals(
      AudioFocusAction.NONE,
      AudioFocusPolicy.onFocusChange(AudioManager.AUDIOFOCUS_GAIN, pausedByFocus),
    )
  }
}
