package ai.vuilabs.luna.community.audio

import org.junit.Assert.assertEquals
import org.junit.Test

/**
 * finished-09 的桥接侧回归：四个档位（1 / 1.25 / 1.5 / 2）必须原样到达
 * HistoryAudioPlayer.play。旧写法 `if (rate >= 2) 2f else 1f` 会把中间两档
 * 静默压成 1x——界面 chip 印着 1.25x、耳朵听到的是 1x。
 */
class PlaybackRateTest {
  @Test
  fun `每一个档位都原样通过`() {
    for (rate in listOf(1.0, 1.25, 1.5, 2.0)) {
      assertEquals("rate $rate", rate.toFloat(), parsePlaybackRate(rate), 0f)
    }
  }

  @Test
  fun `缺省与非有限值回落 1x`() {
    assertEquals(1f, parsePlaybackRate(null), 0f)
    assertEquals(1f, parsePlaybackRate(Double.NaN), 0f)
    assertEquals(1f, parsePlaybackRate(Double.POSITIVE_INFINITY), 0f)
    assertEquals(1f, parsePlaybackRate(Double.NEGATIVE_INFINITY), 0f)
  }

  @Test
  fun `越界值夹进两端原生的共同交集`() {
    assertEquals(2f, parsePlaybackRate(4.0), 0f)
    assertEquals(0.5f, parsePlaybackRate(0.1), 0f)
    assertEquals(0.5f, parsePlaybackRate(-1.0), 0f)
    assertEquals(0.5f, parsePlaybackRate(0.0), 0f)
  }
}
