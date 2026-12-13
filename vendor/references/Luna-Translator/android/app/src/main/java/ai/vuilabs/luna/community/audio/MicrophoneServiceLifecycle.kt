package ai.vuilabs.luna.community.audio

/** A pending startForegroundService must promote before it may be stopped.
 * Android treats stopService before promotion as a foreground-start failure,
 * even when the recording session was intentionally cancelled immediately.
 */
internal class MicrophoneServiceLifecycle {
  private var requested = false
  private var ready = false

  @Synchronized
  fun start(launch: () -> Unit) {
    requested = true
    try {
      launch()
    } catch (error: Exception) {
      requested = false
      throw error
    }
  }

  @Synchronized
  fun stop(stopReadyService: () -> Unit) {
    requested = false
    if (ready) stopReadyService()
  }

  @Synchronized
  fun promoted(stopReadyService: () -> Unit) {
    ready = true
    if (!requested) stopReadyService()
  }

  /** Recheck after posting a stop to the main thread: a new start may win. */
  @Synchronized
  fun stopIfUnrequested(stopReadyService: () -> Unit) {
    if (ready && !requested) stopReadyService()
  }

  @Synchronized
  fun destroyed() {
    ready = false
  }
}
