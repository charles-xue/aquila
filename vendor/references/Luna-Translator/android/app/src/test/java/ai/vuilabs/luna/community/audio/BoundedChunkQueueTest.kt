package ai.vuilabs.luna.community.audio

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class BoundedChunkQueueTest {

  /** #4：0.75× 连续讲五分钟（20 ms 一块），积压只有 75 秒，一块都不丢（原来 50 块的上限会悄悄丢音频）。 */
  @Test
  fun quickQueueKeepsFiveMinutesOfSpeechAtSlowestRate() {
    val q = BoundedChunkQueue.forQuickPlayback<Int> { 0.02 }
    repeat(15000) { index ->
      q.offer(index)
      // 0.75×：每收 4 块只播掉 3 块。
      if (index % 4 != 3) q.poll(0)
    }
    assertEquals(0L, q.dropped)
    assertEquals(75.0, q.seconds, 0.001)
    q.clear()
    assertEquals(0.0, q.seconds, 0.0)
  }

  /** #4：按时长封顶时丢最旧的块并逐块交给 onDiscard；超长的单块自己被丢，不挤掉有效音频。 */
  @Test
  fun quickQueueCapsBySecondsAndReportsDiscards() {
    val q = BoundedChunkQueue<Int>(20, 5.0) { it.toDouble() }
    val discarded = mutableListOf<Int>()
    listOf(1, 2, 1, 3).forEach { q.offer(it) { old -> discarded.add(old) } }
    assertEquals(listOf(1, 2), discarded)
    assertEquals(4.0, q.seconds, 0.0)
    assertTrue(q.any { it == 3 })
    assertFalse(q.any { it == 2 })
    assertEquals(1, q.poll(0))
    assertEquals(3.0, q.seconds, 0.0)
    assertTrue(q.offer(6) { old -> discarded.add(old) })
    assertEquals(listOf(1, 2, 6), discarded)
    assertEquals(3.0, q.seconds, 0.0)
  }

  /** 默认构造（非快速同传）仍是按块数 drop-oldest，时长恒为 0。 */
  @Test
  fun defaultQueueIgnoresDuration() {
    val q = BoundedChunkQueue<Int>(2)
    assertFalse(q.offer(1))
    assertFalse(q.offer(2))
    assertTrue(q.offer(3))
    assertEquals(0.0, q.seconds, 0.0)
    assertEquals(2, q.poll(0))
  }

  @Test
  fun fifoOrderWithinCapacity() {
    val q = BoundedChunkQueue<Int>(3)
    assertFalse(q.offer(1))
    assertFalse(q.offer(2))
    assertFalse(q.offer(3))
    assertEquals(3, q.size)
    assertEquals(0L, q.dropped)
    assertEquals(1, q.poll(0))
    assertEquals(2, q.poll(0))
    assertEquals(3, q.poll(0))
  }

  @Test
  fun overflowDropsOldestAndCounts() {
    val q = BoundedChunkQueue<Int>(3)
    q.offer(1)
    q.offer(2)
    q.offer(3)
    assertTrue(q.offer(4)) // drops 1
    assertTrue(q.offer(5)) // drops 2
    assertEquals(3, q.size)
    assertEquals(2L, q.dropped)
    assertEquals(3, q.poll(0))
    assertEquals(4, q.poll(0))
    assertEquals(5, q.poll(0))
    assertNull(q.poll(0))
  }

  @Test
  fun pollTimesOutOnEmptyQueue() {
    val q = BoundedChunkQueue<String>(2)
    val t0 = System.currentTimeMillis()
    assertNull(q.poll(60))
    assertTrue(System.currentTimeMillis() - t0 >= 55)
  }

  @Test
  fun pollWakesUpWhenItemArrives() {
    val q = BoundedChunkQueue<String>(2)
    val producer = Thread {
      Thread.sleep(50)
      q.offer("hello")
    }
    producer.start()
    assertEquals("hello", q.poll(2_000))
    producer.join()
  }

  @Test
  fun clearEmptiesButKeepsDropCounter() {
    val q = BoundedChunkQueue<Int>(1)
    q.offer(1)
    q.offer(2) // drops 1
    q.clear()
    assertEquals(0, q.size)
    assertEquals(1L, q.dropped)
    assertNull(q.poll(0))
  }

  /** 12-03 决策 4 A：快速同传到上限前先判断（块数或时长），再整段取出、只放回最新一段。 */
  @Test
  fun wouldOverflowAndDrainSupportJumpToLatest() {
    val q = BoundedChunkQueue<Int>(20, 5.0) { it.toDouble() }
    listOf(2, 2).forEach { q.offer(it) }
    assertFalse(q.wouldOverflow(1))
    assertTrue(q.wouldOverflow(2))
    assertTrue(q.wouldOverflow(6))
    assertEquals(listOf(2, 2), q.drain())
    assertEquals(0, q.size)
    assertEquals(0.0, q.seconds, 0.0)
    assertEquals(0L, q.dropped)
    val small = BoundedChunkQueue<Int>(2)
    small.offer(1)
    assertFalse(small.wouldOverflow(1))
    small.offer(1)
    assertTrue(small.wouldOverflow(1))
  }
}
