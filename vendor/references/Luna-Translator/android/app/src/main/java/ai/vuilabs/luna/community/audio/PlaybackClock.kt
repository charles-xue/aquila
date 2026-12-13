package ai.vuilabs.luna.community.audio

/**
 * 输出时钟判定的一次播放事件，[state] 为 "started" 或 "finished"。
 */
data class PlaybackClockEvent(
  val segmentId: String,
  val language: String,
  val state: String,
  val playedMs: Double? = null,
  val interrupted: Boolean = false,
)

/**
 * 按**设备输出时钟**判定 TTS 段落的 started / finished（live-n6 / live-n10）。
 *
 * 改动前 Android 是在 `AudioTrack.write()` **之前**就切段落、发事件的，而 write
 * 只是把 PCM 塞进轨道缓冲区（≈200 ms）——再叠加蓝牙 A2DP/SCO 的链路延迟，高亮
 * 整体比真实出声早 ≥200 ms；队列空转 200 ms 还会被当成「这一段念完了」，于是
 * 中途供给断档时同一段先 finished 再 started，高亮闪断（live-n10）。
 *
 * 这里把「写入」与「出声」拆成两件事：
 *  - [append] 只记账：每段音频在轨道时间轴上占据的帧区间 `[startFrame, endFrame)`；
 *  - [advanceTo] 用播放头（`AudioTrack.getTimestamp()` / `playbackHeadPosition`）
 *    的绝对帧号判定——越过 `startFrame` 才 started，越过 `endFrame` 才 finished。
 *
 * 由此两条自然成立：① 队列空不再是结束依据（播放头不动就不会有事件，欠载只是
 * 高亮多停一会儿，不会误报）；② 供给断档后同段续写只是把 `endFrame` 往后推，
 * 不产生 finished→started 的抖动。
 *
 * 帧号的时间基是**单个 AudioTrack**：轨道重建 / flush 之后播放头归零，所以调用方
 * 必须在同一时刻调用 [drain]（帧已播出，结清事件）或 [reset]（帧被丢弃，不发事件），
 * 把两侧的时间基一起归零。
 *
 * 非线程安全：调用方（SimulAudioModule）在 playbackTrackLock 下使用。
 */
class PlaybackClock(private val tailHoldMs: Long = 0L) {
  private class Span(
    val segmentId: String,
    val language: String,
    val startFrame: Long,
    var endFrame: Long,
  ) {
    var started = false

    /** 旧 playChunk 路径没有段落元信息：占帧但不回报。 */
    val reportable: Boolean
      get() = segmentId.isNotEmpty() && language.isNotEmpty()
  }

  private val spans = ArrayDeque<Span>()
  private var writtenFrames = 0L
  private var headFrames = 0L
  private var lastRawHead = 0L
  private var rawWrapBase = 0L
  private var tailClosed = false
  private var caughtUpAtMs = -1L

  /** 已写进当前轨道的总帧数，也是下一段的起始帧。 */
  val written: Long
    get() = writtenFrames

  /** 播放头当前位置（绝对帧号，单调不减，且不超过 [written]）。 */
  val head: Long
    get() = headFrames

  /** 尚未从时钟账本出队的段落数，供诊断/测试观察。 */
  val pending: Int
    get() = spans.size

  /** 这一段是否还有已写进轨道、没播完的帧（#4：判断被丢弃的段落是否真的再也不会出声）。 */
  fun contains(segmentId: String, language: String): Boolean =
    spans.any { it.segmentId == segmentId && it.language == language }

  /** 尚未从时钟账本出队的可回报段落，按写入顺序去重。 */
  fun segments(): List<Pair<String, String>> =
    spans.filter { it.reportable }.map { it.segmentId to it.language }.distinct()

  /** 尚在时钟账本里的可回报段落已播放的 PCM 毫秒数，按轨道写入顺序。 */
  fun playedMsBySegment(sampleRate: Int): LinkedHashMap<Pair<String, String>, Double> {
    if (sampleRate <= 0) return LinkedHashMap()
    val playedFrames = LinkedHashMap<Pair<String, String>, Long>()
    for (span in spans) {
      if (!span.reportable) continue
      val key = span.segmentId to span.language
      val frames = (headFrames - span.startFrame).coerceIn(0L, span.endFrame - span.startFrame)
      playedFrames[key] = (playedFrames[key] ?: 0L) + frames
    }
    return playedFrames.mapValuesTo(LinkedHashMap()) { (_, frames) -> frames * 1000.0 / sampleRate }
  }

  /**
   * 记账：刚刚写进轨道的 [frames] 帧属于 (segmentId, language)。
   *
   * 与队尾同段且队尾还没播完时只是把尾帧往后推（供给断档后的续写不算新段落）；
   * 队尾那一段已经播完并出队时，同一 segmentId 会开出新 span，重新走一遍
   * started/finished——那确实是「停了又响」，如实回报。
   */
  fun append(segmentId: String, language: String, frames: Long) {
    if (frames <= 0L) return
    caughtUpAtMs = -1L
    val last = spans.lastOrNull()
    if (last != null && last.segmentId == segmentId && last.language == language) {
      last.endFrame += frames
    } else {
      spans.addLast(Span(segmentId, language, writtenFrames, writtenFrames + frames))
      tailClosed = false
    }
    writtenFrames += frames
  }

  /** 更新播放头，保留全部段落用于清队列前的已播放时长统计。 */
  fun refreshHead(frames: Long) {
    // 播放头永远不会超过已写入的帧；外推估计溢出时钳住，避免提前结束最后一段。
    val capped = frames.coerceAtMost(writtenFrames)
    if (capped > headFrames) headFrames = capped
  }

  fun refreshHeadRaw(rawHead: Int) = refreshHead(unwrap(rawHead))

  /**
   * 播放头推进到 [frames]（当前轨道的绝对帧号）。返回**按时序排好**的事件：
   * 同一次推进跨过段落边界时，先上一段 finished，再下一段 started。
   */
  fun advanceTo(frames: Long, nowMs: Long = 0L, sampleRate: Int = 0): List<PlaybackClockEvent> {
    refreshHead(frames)
    if (spans.isEmpty()) return emptyList()
    val events = mutableListOf<PlaybackClockEvent>()
    while (true) {
      val span = spans.firstOrNull() ?: break
      if (!span.started && headFrames > span.startFrame) {
        span.started = true
        if (span.reportable) {
          events.add(PlaybackClockEvent(span.segmentId, span.language, "started"))
        }
      }
      if (span.started && headFrames >= span.endFrame) {
        // A long sentence streams in pieces. Catching up with the last piece is usually a
        // supply gap, not the end, so hold it until the server closes the segment, the next
        // one begins, or the gap outlasts [tailHoldMs]. A dropped close only delays this.
        if (tailHoldMs > 0L && spans.size == 1 && !tailClosed) {
          if (caughtUpAtMs < 0L) caughtUpAtMs = nowMs
          if (nowMs - caughtUpAtMs < tailHoldMs) break
        }
        caughtUpAtMs = -1L
        spans.removeFirst()
        if (span.reportable) {
          events.add(finished(span, span.endFrame, sampleRate))
        }
      } else {
        break
      }
    }
    return events
  }

  /**
   * [advanceTo] 的 `playbackHeadPosition` 版：入参是 32 位帧计数，会回绕
   * （24 kHz 下约 49.7 小时）。按「只增不减」展开成绝对帧号。
   */
  fun advanceToRaw(rawHead: Int, nowMs: Long = 0L, sampleRate: Int = 0): List<PlaybackClockEvent> =
    advanceTo(unwrap(rawHead), nowMs, sampleRate)

  private fun unwrap(rawHead: Int): Long {
    val low = rawHead.toLong() and 0xFFFF_FFFFL
    if (low < lastRawHead) rawWrapBase += 1L shl 32
    lastRawHead = low
    return rawWrapBase + low
  }

  /** The server finished the current segment (audio_done): its tail may end as soon as it plays out. */
  fun closeTail() {
    tailClosed = true
  }

  /**
   * A sample-rate change releases the track after a bounded drain. Keep the
   * existing final events, but only credit frames the output clock crossed.
   */
  fun drain(sampleRate: Int = 0, finalRawHead: Int? = null): List<PlaybackClockEvent> {
    if (finalRawHead != null) headFrames = maxOf(headFrames, unwrap(finalRawHead).coerceAtMost(writtenFrames))
    val events = mutableListOf<PlaybackClockEvent>()
    while (spans.isNotEmpty()) {
      val span = spans.removeFirst()
      if (span.reportable) {
        if (!span.started) {
          events.add(PlaybackClockEvent(span.segmentId, span.language, "started"))
        }
        events.add(finished(span, headFrames, sampleRate))
      }
    }
    rebase()
    return events
  }

  private fun finished(span: Span, renderedThrough: Long, sampleRate: Int): PlaybackClockEvent {
    if (sampleRate <= 0) return PlaybackClockEvent(span.segmentId, span.language, "finished")
    val frames = (minOf(renderedThrough, span.endFrame) - span.startFrame).coerceAtLeast(0L)
    return PlaybackClockEvent(span.segmentId, span.language, "finished",
      playedMs = frames * 1000.0 / sampleRate, interrupted = renderedThrough < span.endFrame)
  }

  /**
   * 队列作废时丢弃区间并归零时间基，本方法不发事件。JS 发起清队列时，调用方在归零前通过
   * [playedMsBySegment] 取已播放时长，用 skipped / cleared 补记。
   */
  fun reset() {
    spans.clear()
    rebase()
  }

  private fun rebase() {
    tailClosed = false
    caughtUpAtMs = -1L
    writtenFrames = 0L
    headFrames = 0L
    lastRawHead = 0L
    rawWrapBase = 0L
  }
}

/**
 * 把 `AudioTrack.getTimestamp()` 之后过去的 [elapsedNs] 外推成播放头前进的帧数。
 *
 * #4 快速同传译文语速：轨道按 PlaybackParams.speed 变速播放时，播放头（帧号是轨道自己的采样帧）
 * 每秒前进 `sampleRate × speed` 帧，不再是 `sampleRate`。不乘倍速的话，0.75× 时外推会跑到真实出声
 * 前面（段落提前 started / finished，字幕高亮比声音早），1.25× 时又落在后面。speed 非法时按 1×。
 */
fun extrapolatedPlaybackFrames(elapsedNs: Long, sampleRate: Int, speed: Float): Long {
  if (elapsedNs <= 0L || sampleRate <= 0) return 0L
  val factor = if (speed.isFinite() && speed > 0f) speed.toDouble() else 1.0
  return (elapsedNs.toDouble() * sampleRate * factor / 1_000_000_000.0).toLong()
}
