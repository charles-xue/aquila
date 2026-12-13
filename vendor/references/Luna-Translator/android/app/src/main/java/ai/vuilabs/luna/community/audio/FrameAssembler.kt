package ai.vuilabs.luna.community.audio

/**
 * Accumulates arbitrary-sized PCM byte chunks and emits fixed-size frames.
 *
 * The uplink contract requires exactly 2560-byte (80 ms of PCM16LE mono @
 * 16 kHz) chunks per "SimulAudioPcm" event. AudioRecord reads are partial and
 * arbitrarily sized, so this class buffers the remainder — including an odd
 * trailing byte (half a PCM16 sample) — until enough bytes arrive.
 *
 * Pure Kotlin (no android.*) for JVM unit tests. Not thread-safe; use from a
 * single capture thread.
 */
class FrameAssembler(val frameSizeBytes: Int = DEFAULT_FRAME_BYTES) {
  companion object {
    /** 80 ms @ 16 kHz mono PCM16 = 16000 * 0.08 * 2 bytes. */
    const val DEFAULT_FRAME_BYTES = 2560
  }

  init {
    require(frameSizeBytes > 0) { "frameSizeBytes must be > 0" }
  }

  private var pending = ByteArray(0)

  /** Number of buffered bytes not yet emitted as a frame. */
  val pendingBytes: Int
    get() = pending.size

  /**
   * Append [length] bytes of [data] starting at [offset]; returns every
   * complete frame now available, in order. Bytes never reorder or drop.
   */
  fun add(data: ByteArray, offset: Int = 0, length: Int = data.size): List<ByteArray> {
    require(offset >= 0 && length >= 0 && offset + length <= data.size) {
      "offset/length out of range"
    }
    if (length == 0 && pending.size < frameSizeBytes) return emptyList()

    val combined = ByteArray(pending.size + length)
    pending.copyInto(combined, 0)
    data.copyInto(combined, pending.size, offset, offset + length)

    val frames = ArrayList<ByteArray>(combined.size / frameSizeBytes)
    var pos = 0
    while (combined.size - pos >= frameSizeBytes) {
      frames.add(combined.copyOfRange(pos, pos + frameSizeBytes))
      pos += frameSizeBytes
    }
    pending = combined.copyOfRange(pos, combined.size)
    return frames
  }

  /** Drop any buffered partial frame (e.g. on session stop). */
  fun reset() {
    pending = ByteArray(0)
  }
}
