package ai.vuilabs.luna.community.audio

import org.junit.Assert.assertArrayEquals
import org.junit.Test

class Pcm16Test {

  @Test
  fun encodesLittleEndian() {
    val bytes = Pcm16.shortsToLeBytes(shortArrayOf(0x1234, -1, 0))
    assertArrayEquals(
      byteArrayOf(0x34, 0x12, 0xFF.toByte(), 0xFF.toByte(), 0, 0),
      bytes,
    )
  }

  @Test
  fun respectsLengthWindow() {
    val bytes = Pcm16.shortsToLeBytes(shortArrayOf(1, 2, 3), 2)
    assertArrayEquals(byteArrayOf(1, 0, 2, 0), bytes)
  }
}
