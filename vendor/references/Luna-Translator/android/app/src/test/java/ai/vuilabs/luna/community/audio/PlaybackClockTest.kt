package ai.vuilabs.luna.community.audio

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * live-n6 / live-n10：播放事件按设备输出时钟判定。
 *
 * 用「帧」而不是「毫秒」写断言：24 kHz 下 1 帧 = 1/24000 s，下面的常量都按
 * 24 kHz 取整数毫秒（240 帧 = 10 ms，4800 帧 = 200 ms = 轨道缓冲的量级）。
 */
class PlaybackClockTest {

  private fun started(id: String, lang: String = "en") = PlaybackClockEvent(id, lang, "started")
  private fun finished(id: String, lang: String = "en") = PlaybackClockEvent(id, lang, "finished")

  @Test
  fun writeAloneEmitsNothingUntilTheHeadMoves() {
    val clock = PlaybackClock()
    clock.append("s1", "en", 4800) // 200 ms 写进轨道缓冲，还没出声
    assertEquals(4800L, clock.written)
    // 播放头还在 0：一个事件都不该发（改动前这里已经发过 started 了）。
    assertEquals(emptyList<PlaybackClockEvent>(), clock.advanceTo(0))
    assertEquals(listOf(started("s1")), clock.advanceTo(1))
  }

  @Test
  fun finishedOnlyAfterTheHeadCrossesTheLastFrame() {
    val clock = PlaybackClock()
    clock.append("s1", "en", 4800)
    assertEquals(listOf(started("s1")), clock.advanceTo(240))
    // 4799 帧：最后一帧还压在缓冲里，不能报结束。
    assertEquals(emptyList<PlaybackClockEvent>(), clock.advanceTo(4799))
    assertEquals(listOf(finished("s1")), clock.advanceTo(4800))
    assertEquals(0, clock.pending)
  }

  @Test
  fun idleQueueNeverFinishesASegment() {
    // live-n10 ①：队列空转（写入线程 poll 超时）时播放头还在爬，不能因此报结束。
    val clock = PlaybackClock()
    clock.append("s1", "en", 9600) // 400 ms
    assertEquals(listOf(started("s1")), clock.advanceTo(240))
    // 供给断档，写入侧连续多次空转；播放头照常推进但还没到末帧。
    repeat(10) { tick ->
      assertEquals(emptyList<PlaybackClockEvent>(), clock.advanceTo(240L + tick * 240))
    }
    assertEquals(1, clock.pending)
    assertEquals(listOf(finished("s1")), clock.advanceTo(9600))
  }

  @Test
  fun supplyGapWithinASegmentDoesNotBlink() {
    // live-n10 ②：同一段中途断档 >200 ms，续写只是把末帧往后推，
    // 不产生 finished→started 的闪断。
    val clock = PlaybackClock()
    clock.append("s1", "en", 2400)
    assertEquals(listOf(started("s1")), clock.advanceTo(240))
    // 断档期间播放头停在已写入的末帧（欠载：AudioTrack 没东西可播）。
    assertEquals(emptyList<PlaybackClockEvent>(), clock.advanceTo(2399))
    clock.append("s1", "en", 2400) // 同段续写
    assertEquals(emptyList<PlaybackClockEvent>(), clock.advanceTo(3000))
    assertEquals(listOf(finished("s1")), clock.advanceTo(4800))
  }

  @Test
  fun segmentBoundaryEmitsFinishedThenStartedInOrder() {
    val clock = PlaybackClock()
    clock.append("s1", "en", 2400)
    clock.append("s2", "en", 2400)
    assertEquals(listOf(started("s1")), clock.advanceTo(100))
    // 一次推进跨过边界：先上一段结束，再下一段开始。
    assertEquals(listOf(finished("s1"), started("s2")), clock.advanceTo(2500))
    assertEquals(listOf(finished("s2")), clock.advanceTo(4800))
  }

  @Test
  fun aSingleAdvanceCanCrossSeveralWholeSegments() {
    val clock = PlaybackClock()
    clock.append("s1", "en", 480)
    clock.append("s2", "en", 480)
    clock.append("s3", "en", 480)
    assertEquals(
      listOf(
        started("s1"), finished("s1"),
        started("s2"), finished("s2"),
        started("s3"),
      ),
      clock.advanceTo(1000),
    )
    assertEquals(listOf(finished("s3")), clock.advanceTo(1440))
  }

  @Test
  fun differentLanguagesOfTheSameSegmentAreSeparateSpans() {
    val clock = PlaybackClock()
    clock.append("s1", "en", 480)
    clock.append("s1", "ja", 480)
    assertEquals(
      listOf(started("s1", "en"), finished("s1", "en"), started("s1", "ja")),
      clock.advanceTo(600),
    )
  }

  @Test
  fun legacyChunksWithoutMetaOccupyFramesButEmitNothing() {
    // 旧 playChunk 路径（segmentId/language 为空）只占时间轴，不回报；
    // 它占的帧必须算进去，否则后一段的起始帧会偏早。
    val clock = PlaybackClock()
    clock.append("", "", 2400)
    clock.append("s1", "en", 2400)
    assertEquals(emptyList<PlaybackClockEvent>(), clock.advanceTo(2400))
    assertEquals(listOf(started("s1")), clock.advanceTo(2401))
    assertEquals(listOf(finished("s1")), clock.advanceTo(4800))
  }

  @Test
  fun headIsClampedToWhatWasActuallyWritten() {
    // getTimestamp 的纳秒外推可能冲过已写入的帧；钳住，否则最后一段会提前结束。
    val clock = PlaybackClock()
    clock.append("s1", "en", 2400)
    assertEquals(listOf(started("s1")), clock.advanceTo(240))
    assertEquals(listOf(finished("s1")), clock.advanceTo(999_999))
    assertEquals(2400L, clock.head)
  }

  @Test
  fun headNeverGoesBackwards() {
    val clock = PlaybackClock()
    clock.append("s1", "en", 2400)
    clock.advanceTo(1200)
    clock.advanceTo(600) // getTimestamp 与 playbackHeadPosition 交替时的抖动
    assertEquals(1200L, clock.head)
    assertEquals(listOf(finished("s1")), clock.advanceTo(2400))
  }

  @Test
  fun drainSettlesEverythingLeftAndRebasesTheTimeline() {
    // 采样率切换 / 写错误：releaseTrack 先排空（帧确实出声了）再释放，
    // 新轨道的播放头从 0 开始。
    val clock = PlaybackClock()
    clock.append("s1", "en", 2400)
    clock.append("s2", "en", 2400)
    clock.advanceTo(100)
    assertEquals(
      listOf(finished("s1"), started("s2"), finished("s2")),
      clock.drain(),
    )
    assertEquals(0L, clock.written)
    assertEquals(0L, clock.head)
    // 归零之后新轨道从头开始记。
    clock.append("s3", "en", 480)
    assertEquals(listOf(started("s3")), clock.advanceTo(10))
  }

  @Test
  fun resetDropsSegmentsSilently() {
    // clearPlaybackQueue：这些段落被跳过，JS 侧按 skipped 结算，不能发 finished。
    val clock = PlaybackClock()
    clock.append("s1", "en", 2400)
    clock.advanceTo(100)
    clock.reset()
    assertEquals(0, clock.pending)
    assertEquals(0L, clock.written)
    assertEquals(emptyList<PlaybackClockEvent>(), clock.advanceTo(2400))
  }

  @Test
  fun rawHeadWrapAroundKeepsAdvancing() {
    val clock = PlaybackClock()
    // 播放头已经爬到 32 位边界附近（24 kHz 下约 49.7 小时，但要保证不会倒退）。
    val nearWrap = Int.MAX_VALUE.toLong() * 2 + 1 // 0xFFFF_FFFF
    clock.append("s1", "en", nearWrap + 4800)
    assertEquals(listOf(started("s1")), clock.advanceToRaw(-2)) // 0xFFFF_FFFE
    assertTrue(clock.head > 0)
    // 回绕到 0x0000_0001：绝对帧号必须继续增长，而不是倒回去。
    val before = clock.head
    clock.advanceToRaw(1)
    assertTrue(clock.head > before)
  }

  @Test fun `tail hold keeps a streaming sentence active across a supply gap`() {
    val clock = PlaybackClock(tailHoldMs = 800)
    clock.append("s1", "en", 2400)
    assertEquals(listOf(started("s1")), clock.advanceTo(100, 0))
    assertEquals(emptyList<PlaybackClockEvent>(), clock.advanceTo(2400, 1000))
    assertEquals(emptyList<PlaybackClockEvent>(), clock.advanceTo(2400, 1500))
    clock.append("s1", "en", 2400)
    assertEquals(emptyList<PlaybackClockEvent>(), clock.advanceTo(2400, 2000))
    assertEquals(emptyList<PlaybackClockEvent>(), clock.advanceTo(4800, 2100))
    assertEquals(listOf(finished("s1")), clock.advanceTo(4800, 2900))
  }

  @Test fun `tail hold ends immediately once the server closes the segment`() {
    val clock = PlaybackClock(tailHoldMs = 800)
    clock.append("s1", "en", 2400)
    clock.advanceTo(100, 0)
    clock.closeTail()
    clock.append("s1", "en", 2400)
    assertEquals(emptyList<PlaybackClockEvent>(), clock.advanceTo(2400, 10))
    assertEquals(listOf(finished("s1")), clock.advanceTo(4800, 20))
  }

  @Test fun `tail hold does not delay a segment followed by another`() {
    val clock = PlaybackClock(tailHoldMs = 800)
    clock.append("s1", "en", 2400)
    clock.append("s2", "en", 2400)
    clock.advanceTo(100, 0)
    assertEquals(listOf(finished("s1"), started("s2")), clock.advanceTo(2500, 10))
  }

  @Test fun `closing does not carry over to the next segment`() {
    val clock = PlaybackClock(tailHoldMs = 800)
    clock.append("s1", "en", 2400)
    clock.closeTail()
    clock.append("s2", "en", 2400)
    clock.advanceTo(100, 0)
    assertEquals(listOf(finished("s1"), started("s2")), clock.advanceTo(2500, 10))
    assertEquals(emptyList<PlaybackClockEvent>(), clock.advanceTo(4800, 20))
  }

  /** #4：变速轨道的外推按 rate × speed 走；1× 与原来的整数公式一致。 */
  @Test
  fun extrapolationFollowsPlaybackSpeed() {
    val tenMs = 10_000_000L
    assertEquals(tenMs * 24000 / 1_000_000_000L, extrapolatedPlaybackFrames(tenMs, 24000, 1f))
    assertEquals(180L, extrapolatedPlaybackFrames(tenMs, 24000, 0.75f))
    assertEquals(300L, extrapolatedPlaybackFrames(tenMs, 24000, 1.25f))
    assertEquals(240L, extrapolatedPlaybackFrames(tenMs, 24000, Float.NaN))
    assertEquals(0L, extrapolatedPlaybackFrames(-1L, 24000, 1f))
  }

  /** #4：被丢弃的段落只有在轨道里也没有剩余帧时才算「再也不会出声」。 */
  @Test
  fun containsTracksUnfinishedSpans() {
    val clock = PlaybackClock()
    clock.append("s1", "en", 2400)
    assertTrue(clock.contains("s1", "en"))
    assertFalse(clock.contains("s1", "ja"))
    clock.advanceTo(2400, 0)
    assertFalse(clock.contains("s1", "en"))
  }

  /** 12-03 决策 4 A：积压上限整段跳到最新时，已写进轨道、没播完的段落按写入顺序回报（去重，不含无元信息的块）。 */
  @Test
  fun segmentsListsUnfinishedReportableSpans() {
    val clock = PlaybackClock()
    clock.append("s1", "en", 2400)
    clock.append("", "", 240)
    clock.append("s2", "en", 2400)
    assertEquals(listOf("s1" to "en", "s2" to "en"), clock.segments())
    clock.advanceTo(2400, 0)
    assertEquals(listOf("s2" to "en"), clock.segments())
    clock.reset()
    assertEquals(emptyList<Pair<String, String>>(), clock.segments())
  }

  @Test
  fun playedMsBySegmentSnapshotsPartialAndUnstartedSpansInWriteOrder() {
    val clock = PlaybackClock()
    clock.append("finished", "en", 2400)
    clock.append("", "", 240)
    clock.append("partial", "en", 2400)
    clock.append("pending", "ja", 2400)
    clock.advanceTo(3840, sampleRate = 24000)

    val played = clock.playedMsBySegment(24000)
    assertEquals(listOf(("partial" to "en") to 50.0, ("pending" to "ja") to 0.0), played.toList())
    assertTrue(clock.playedMsBySegment(0).isEmpty())
    assertEquals(2, clock.pending)
    assertEquals(3840L, clock.head)
  }

  @Test
  fun refreshHeadKeepsFullyPlayedSpansAndPreservesTheirEventsForAdvance() {
    val clock = PlaybackClock()
    clock.append("first", "en", 2400)
    clock.append("second", "en", 2400)

    clock.refreshHead(3600)
    clock.refreshHead(3400)
    assertEquals(3600L, clock.head)
    assertEquals(listOf(("first" to "en") to 100.0, ("second" to "en") to 50.0),
      clock.playedMsBySegment(24000).toList())

    clock.refreshHead(9000)
    assertEquals(clock.written, clock.head)
    assertEquals(2, clock.pending)
    assertEquals(listOf(started("first"), finished("first"), started("second"), finished("second")),
      clock.advanceTo(clock.head))
  }

  @Test
  fun refreshHeadRawUnwrapsCapsAndKeepsSpans() {
    val clock = PlaybackClock()
    val wrap = 1L shl 32
    clock.append("first", "en", wrap)
    clock.append("second", "en", 2400)

    clock.refreshHead(wrap - 1)
    clock.refreshHeadRaw(-2)
    assertEquals(wrap - 1, clock.head)
    clock.refreshHeadRaw(1200)
    assertEquals(wrap + 1200, clock.head)
    assertEquals(mapOf(("first" to "en") to wrap * 1000.0 / 24000, ("second" to "en") to 50.0),
      clock.playedMsBySegment(24000))

    clock.refreshHeadRaw(4800)
    assertEquals(clock.written, clock.head)
    assertEquals(2, clock.pending)
  }

  @Test
  fun playedMsBySegmentSumsSeparateSpansOfTheSameSegmentAndLanguage() {
    val clock = PlaybackClock(tailHoldMs = 800)
    clock.append("s1", "en", 2400)
    clock.advanceTo(2400, sampleRate = 24000)
    // The held span is fully played. Later spans are written before the next head refresh.
    clock.append("s1", "ja", 2400)
    clock.append("s1", "en", 2400)

    assertEquals(3, clock.pending)
    assertEquals(listOf(("s1" to "en") to 100.0, ("s1" to "ja") to 0.0),
      clock.playedMsBySegment(24000).toList())
  }
}
