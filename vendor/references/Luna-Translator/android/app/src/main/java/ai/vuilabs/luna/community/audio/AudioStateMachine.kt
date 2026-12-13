package ai.vuilabs.luna.community.audio

/** Lifecycle states of the native audio session. */
enum class AudioSessionState { IDLE, STARTING, RUNNING, STOPPING }

/**
 * Thread-safe state machine guarding the audio session lifecycle.
 *
 * Legal transitions:
 *   IDLE     -> STARTING              (start begins)
 *   STARTING -> RUNNING               (start succeeded)
 *   STARTING -> IDLE                  (start failed, rolled back)
 *   STARTING -> STOPPING              (aborted mid-start)
 *   RUNNING  -> STOPPING              (stop begins / focus lost / fatal error)
 *   STOPPING -> IDLE                  (teardown finished)
 *
 * Everything else — including self-transitions — is rejected, which is what
 * makes start/stop idempotent when serialized on the control executor.
 *
 * Pure Kotlin (no android.*) for JVM unit tests.
 */
class AudioStateMachine(initial: AudioSessionState = AudioSessionState.IDLE) {
  @Volatile
  var state: AudioSessionState = initial
    private set

  /** Attempts the transition; returns false (state unchanged) if illegal. */
  @Synchronized
  fun tryTransition(to: AudioSessionState): Boolean {
    val legal = when (to) {
      AudioSessionState.STARTING -> state == AudioSessionState.IDLE
      AudioSessionState.RUNNING -> state == AudioSessionState.STARTING
      AudioSessionState.STOPPING ->
        state == AudioSessionState.RUNNING || state == AudioSessionState.STARTING
      AudioSessionState.IDLE ->
        state == AudioSessionState.STOPPING || state == AudioSessionState.STARTING
    }
    if (legal) state = to
    return legal
  }
}
