package ai.vuilabs.luna.community.audio

/** Preserves the unwritten tail across a dead/stalled track, with bounded recovery.
 * The caller owns AudioTrack/clock locking and checks session + queue generations.
 */
class RecoveringPcmWriter(
  private val stallMs: Long = 1000,
  private val maxRebuilds: Int = 2,
) {
  fun write(
    size: Int,
    active: () -> Boolean,
    now: () -> Long,
    wait: () -> Unit,
    write: (offset: Int, remaining: Int) -> Int,
    rebuild: () -> Boolean,
  ): Boolean {
    var offset = 0
    var rebuilds = 0
    var lastProgress = now()
    while (offset < size && active()) {
      val count = write(offset, size - offset)
      if (count > 0) {
        require(count <= size - offset)
        offset += count
        lastProgress = now()
      } else if (count < 0 || now() - lastProgress >= stallMs) {
        // Never replay bytes already accepted by the previous track. Stop/clear
        // may arrive during a write or rebuild, so recheck before either action.
        if (!active() || rebuilds >= maxRebuilds || !rebuild()) return false
        rebuilds++
        lastProgress = now()
      } else {
        wait()
      }
    }
    return offset == size
  }
}
