package ai.vuilabs.luna.community.audio

/**
 * Bounded FIFO with drop-oldest overflow policy and a drop counter.
 *
 * Backs the playback path: playChunk() offers decoded PCM from the JS thread,
 * the playback thread blocks in [poll]. When the server outpaces the
 * AudioTrack (or the track underruns/recreates), the queue caps memory by
 * discarding the oldest audio — latest speech wins for a realtime translator.
 *
 * #4 快速同传译文语速：慢速（0.75×）连续讲话时积压会持续增长，按块数（50 块）封顶会悄悄丢音频——
 * 等于替用户自动跳转。快速同传因此改用 [forQuickPlayback]：按**音频时长**封顶（[maxSeconds]，远大于
 * 5 秒提示线，只防内存失控），块数上限放大到只约束极小块的开销。默认构造与改动前逐字等价。
 * 12-03 决策 4 A：快速同传到上限时不再逐块丢最旧的，而是与 iOS 一样整段跳到最新——调用方用 [wouldOverflow]
 * 先判断，再用 [drain] 取出全部、只把最新一段放回（SimulAudioModule.offerPlayback）。
 *
 * Pure Kotlin + java.lang.Object monitor (no android.*) for JVM unit tests.
 */
class BoundedChunkQueue<T : Any>(
  private val capacity: Int,
  private val maxSeconds: Double = Double.POSITIVE_INFINITY,
  private val duration: (T) -> Double = { 0.0 },
) {
  companion object {
    /** 180 s 的 24 kHz 单声道 PCM16 ≈ 8.3 MiB；块数上限只兜住异常小的分片。 */
    const val QUICK_PLAYBACK_MAX_SECONDS = 180.0
    const val QUICK_PLAYBACK_MAX_ITEMS = 8192

    fun <T : Any> forQuickPlayback(duration: (T) -> Double): BoundedChunkQueue<T> =
      BoundedChunkQueue(QUICK_PLAYBACK_MAX_ITEMS, QUICK_PLAYBACK_MAX_SECONDS, duration)
  }

  init {
    require(capacity > 0) { "capacity must be > 0" }
  }

  private val lock = java.lang.Object()
  private val items = ArrayDeque<T>()
  private var droppedCount = 0L
  private var queuedSeconds = 0.0

  val size: Int
    get() = synchronized(lock) { items.size }

  /** 队列里还没取走的音频时长（秒，按 [duration] 累计；默认构造恒为 0）。 */
  val seconds: Double
    get() = synchronized(lock) { queuedSeconds }

  /** Total items discarded because the queue was full. */
  val dropped: Long
    get() = synchronized(lock) { droppedCount }

  /**
   * Enqueues [item]; returns true if an item was dropped to make room. Every
   * dropped item (oldest first; or [item] itself when it alone exceeds [maxSeconds])
   * is passed to [onDiscard] under the queue lock.
   */
  fun offer(item: T, onDiscard: (T) -> Unit = {}): Boolean {
    synchronized(lock) {
      val length = duration(item)
      if (length > maxSeconds) {
        droppedCount++
        onDiscard(item)
        return true
      }
      var didDrop = false
      while (items.isNotEmpty() && (items.size >= capacity || queuedSeconds + length > maxSeconds)) {
        onDiscard(removeFirstLocked())
        droppedCount++
        didDrop = true
      }
      items.addLast(item)
      queuedSeconds += length
      lock.notifyAll()
      return didDrop
    }
  }

  /**
   * Dequeues the oldest item, waiting up to [timeoutMs] for one to arrive.
   * Returns null on timeout.
   */
  fun poll(timeoutMs: Long): T? {
    synchronized(lock) {
      val deadline = System.currentTimeMillis() + timeoutMs
      while (items.isEmpty()) {
        val remaining = deadline - System.currentTimeMillis()
        if (remaining <= 0) return null
        lock.wait(remaining)
      }
      return removeFirstLocked()
    }
  }

  /** [item] 入队会不会触到上限（块数或时长）；单块自己超长也算。 */
  fun wouldOverflow(item: T): Boolean = synchronized(lock) {
    items.size >= capacity || queuedSeconds + duration(item) > maxSeconds
  }

  /** 按入队顺序取出全部块并清空（不计入 [dropped]：丢不丢由调用方决定）。 */
  fun drain(): List<T> = synchronized(lock) {
    val all = items.toList()
    items.clear()
    queuedSeconds = 0.0
    all
  }

  /** 队列里是否还有满足条件的块（快速同传判断被丢的段落是否还有剩余音频）。 */
  fun any(predicate: (T) -> Boolean): Boolean = synchronized(lock) { items.any(predicate) }

  fun clear() {
    synchronized(lock) {
      items.clear()
      queuedSeconds = 0.0
    }
  }

  private fun removeFirstLocked(): T {
    val item = items.removeFirst()
    queuedSeconds = if (items.isEmpty()) 0.0 else (queuedSeconds - duration(item)).coerceAtLeast(0.0)
    return item
  }
}
