package ai.vuilabs.luna.community.audio

import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.sin
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class LinearResamplerTest {

  @Test
  fun passThroughWhenRatesMatch() {
    val r = LinearResampler(16_000, 16_000)
    val input = shortArrayOf(1, -2, 3, -4, 5)
    assertArrayEquals(shortArrayOf(1, -2, 3), r.process(input, 3))
    assertArrayEquals(input, r.process(input))
  }

  @Test
  fun emptyInputYieldsEmptyOutput() {
    val r = LinearResampler(48_000, 16_000)
    assertEquals(0, r.process(ShortArray(0)).size)
  }

  @Test
  fun outputLengthMatchesRatio48kAcrossChunks() {
    val r = LinearResampler(48_000, 16_000)
    // 100 chunks x 480 samples = 1 s @ 48 kHz -> expect ~16000 out in total.
    var total = 0
    val chunk = ShortArray(480) { (it % 100).toShort() }
    repeat(100) { total += r.process(chunk).size }
    assertTrue("expected ~16000, got $total", abs(total - 16_000) <= 2)
  }

  @Test
  fun outputLengthMatchesRatio44100AcrossOddChunks() {
    val r = LinearResampler(44_100, 16_000)
    // 441 samples per chunk (10 ms), 200 chunks = 2 s -> expect ~32000 out.
    var total = 0
    val chunk = ShortArray(441)
    repeat(200) { total += r.process(chunk).size }
    assertTrue("expected ~32000, got $total", abs(total - 32_000) <= 2)
  }

  @Test
  fun dcSignalIsPreservedExactly() {
    val r = LinearResampler(44_100, 16_000)
    val chunk = ShortArray(441) { 1000 }
    repeat(20) {
      for (s in r.process(chunk)) assertEquals(1000, s.toInt())
    }
  }

  @Test
  fun sineFrequencyIsPreserved() {
    // 440 Hz sine, 1 s @ 48 kHz, fed in 480-sample chunks; the 16 kHz output
    // must still cross zero ~880 times (2 crossings per cycle).
    val r = LinearResampler(48_000, 16_000)
    val out = ArrayList<Short>(16_100)
    var n = 0
    repeat(100) {
      val chunk = ShortArray(480) {
        (10_000 * sin(2.0 * PI * 440.0 * (n + it) / 48_000.0)).toInt().toShort()
      }
      n += 480
      for (s in r.process(chunk)) out.add(s)
    }
    var crossings = 0
    for (i in 1 until out.size) {
      if (out[i - 1] < 0 && out[i] >= 0) crossings++
      if (out[i - 1] >= 0 && out[i] < 0) crossings++
    }
    assertTrue("expected ~880 zero crossings, got $crossings", abs(crossings - 880) <= 10)
  }

  @Test
  fun chunkedOutputEqualsSingleShotOutput() {
    // Boundary continuity: streaming in 7 uneven chunks must produce exactly
    // the same samples as one big process() call.
    val input = ShortArray(4410) {
      (8_000 * sin(2.0 * PI * 300.0 * it / 44_100.0)).toInt().toShort()
    }
    val single = LinearResampler(44_100, 16_000).process(input)

    val chunked = LinearResampler(44_100, 16_000)
    val sizes = intArrayOf(1, 3, 441, 997, 1000, 500, 1468)
    assertEquals(4410, sizes.sum())
    val out = ArrayList<Short>()
    var pos = 0
    for (size in sizes) {
      val chunk = input.copyOfRange(pos, pos + size)
      pos += size
      for (s in chunked.process(chunk)) out.add(s)
    }
    // Bit-exact except for possible ±1 LSB from floating-point rounding at
    // chunk boundaries.
    assertEquals(single.size, out.size)
    for (i in single.indices) {
      assertTrue(
        "sample $i: ${single[i]} vs ${out[i]}",
        abs(single[i] - out[i]) <= 1,
      )
    }
  }
}
