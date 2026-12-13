package ai.vuilabs.luna.community.audio

/**
 * PCM16 little-endian byte helpers. Pure Kotlin (no android.*) so the uplink
 * byte layout is JVM unit-testable.
 */
object Pcm16 {
  /** Encodes the first [length] samples of [samples] as little-endian bytes. */
  fun shortsToLeBytes(samples: ShortArray, length: Int = samples.size): ByteArray {
    require(length in 0..samples.size) { "length out of range" }
    val out = ByteArray(length * 2)
    for (i in 0 until length) {
      val v = samples[i].toInt()
      out[2 * i] = (v and 0xFF).toByte()
      out[2 * i + 1] = ((v shr 8) and 0xFF).toByte()
    }
    return out
  }
}
