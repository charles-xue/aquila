package ai.vuilabs.luna.community.audio

import kotlin.math.roundToInt

/**
 * Stateful linear-interpolation resampler for PCM16 mono streams.
 *
 * Pure Kotlin (no android.*) so it can be JVM unit-tested. Carries the last
 * input sample and the fractional read position across [process] calls, so
 * chunked streaming input produces the same output as one big buffer
 * (no clicks/drift at chunk boundaries).
 *
 * Used to bring AudioRecord capture at 48 kHz / 44.1 kHz down to the 16 kHz
 * required by the uplink contract when the device refuses a native 16 kHz
 * AudioRecord.
 */
class LinearResampler(private val inputRate: Int, private val outputRate: Int) {
  init {
    require(inputRate > 0) { "inputRate must be > 0" }
    require(outputRate > 0) { "outputRate must be > 0" }
  }

  /** Input-sample distance between two consecutive output samples. */
  private val step = inputRate.toDouble() / outputRate.toDouble()

  /** Last sample of the previous chunk (interpolation left edge). */
  private var carry: Short = 0
  private var hasCarry = false

  /** Fractional read position within [carry][input...] for the next output. */
  private var offset = 0.0

  /**
   * Resample the first [length] samples of [input]. Returns a freshly
   * allocated array (possibly empty when not enough input has accumulated).
   */
  fun process(input: ShortArray, length: Int = input.size): ShortArray {
    require(length in 0..input.size) { "length out of range" }
    if (length == 0) return ShortArray(0)
    if (inputRate == outputRate) return input.copyOf(length)

    val carryCount = if (hasCarry) 1 else 0
    val total = carryCount + length

    fun sampleAt(i: Int): Int =
      if (i < carryCount) carry.toInt() else input[i - carryCount].toInt()

    val out = ShortArray((total / step).toInt() + 2)
    var n = 0
    var p = offset
    val lastIndex = (total - 1).toDouble()
    while (p <= lastIndex) {
      val i = p.toInt()
      val frac = p - i
      val s0 = sampleAt(i)
      val s1 = if (i + 1 < total) sampleAt(i + 1) else s0
      out[n++] = (s0 + (s1 - s0) * frac).roundToInt().coerceIn(-32768, 32767).toShort()
      p += step
    }

    // The stream continues from the last input sample: it becomes index 0 of
    // the next call's virtual [carry][input...] buffer.
    carry = input[length - 1]
    hasCarry = true
    offset = p - lastIndex
    return out.copyOf(n)
  }

  fun reset() {
    hasCarry = false
    carry = 0
    offset = 0.0
  }
}
