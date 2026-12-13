package ai.vuilabs.luna.community.audio

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class FrameAssemblerTest {

  private fun seq(from: Int, count: Int) = ByteArray(count) { ((from + it) % 256).toByte() }

  @Test
  fun defaultFrameSizeIs2560Bytes() {
    assertEquals(2560, FrameAssembler().frameSizeBytes)
  }

  @Test
  fun smallChunksAccumulateUntilFrameComplete() {
    val a = FrameAssembler(2560)
    assertTrue(a.add(seq(0, 1000)).isEmpty())
    assertTrue(a.add(seq(1000, 1000)).isEmpty())
    assertEquals(2000, a.pendingBytes)
    val frames = a.add(seq(2000, 600))
    assertEquals(1, frames.size)
    assertArrayEquals(seq(0, 2560), frames[0])
    assertEquals(40, a.pendingBytes)
  }

  @Test
  fun bigChunkYieldsMultipleFramesInOrder() {
    val a = FrameAssembler(2560)
    val frames = a.add(seq(0, 2560 * 3 + 5))
    assertEquals(3, frames.size)
    assertArrayEquals(seq(0, 2560), frames[0])
    assertArrayEquals(seq(2560, 2560), frames[1])
    assertArrayEquals(seq(5120, 2560), frames[2])
    assertEquals(5, a.pendingBytes)
  }

  @Test
  fun oddTrailingByteIsKeptNotDropped() {
    val a = FrameAssembler(2560)
    // 2559 bytes: no frame yet, everything pending (odd total).
    assertTrue(a.add(seq(0, 2559)).isEmpty())
    assertEquals(2559, a.pendingBytes)
    // 3 more bytes -> 2562: one frame + 2 pending; the frame's last byte is
    // the first byte of the second add (no half-sample lost at the seam).
    val frames = a.add(seq(2559, 3))
    assertEquals(1, frames.size)
    assertArrayEquals(seq(0, 2560), frames[0])
    assertEquals(2, a.pendingBytes)
  }

  @Test
  fun oddChunkSizesNeverReorderBytes() {
    val a = FrameAssembler(8)
    val out = ArrayList<Byte>()
    var fed = 0
    for (size in intArrayOf(1, 3, 5, 7, 9, 11, 2)) {
      for (frame in a.add(seq(fed, size))) out.addAll(frame.toList())
      fed += size
    }
    assertEquals(38, fed)
    assertEquals(32, out.size) // 4 frames of 8
    assertArrayEquals(seq(0, 32), out.toByteArray())
    assertEquals(6, a.pendingBytes)
  }

  @Test
  fun offsetAndLengthWindowIsRespected() {
    val a = FrameAssembler(4)
    val frames = a.add(seq(0, 10), offset = 2, length = 4) // bytes 2..5
    assertEquals(1, frames.size)
    assertArrayEquals(seq(2, 4), frames[0])
    assertEquals(0, a.pendingBytes)
  }

  @Test
  fun resetDropsPendingBytes() {
    val a = FrameAssembler(2560)
    a.add(seq(0, 100))
    a.reset()
    assertEquals(0, a.pendingBytes)
    assertTrue(a.add(seq(0, 2559)).isEmpty())
  }
}
