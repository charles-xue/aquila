package ai.vuilabs.luna.community.audio

import org.junit.Assert.assertEquals
import org.junit.Test

class MicrophoneServiceLifecycleTest {
  @Test fun immediateCancellationPromotesBeforeStopping() {
    val lifecycle = MicrophoneServiceLifecycle()
    val events = mutableListOf<String>()
    lifecycle.start { events.add("startForegroundService") }
    lifecycle.stop { events.add("stop") }
    assertEquals(listOf("startForegroundService"), events)
    events.add("startForeground")
    lifecycle.promoted { events.add("stop") }
    assertEquals(listOf("startForegroundService", "startForeground", "stop"), events)
  }

  @Test fun cancellationBeforeCreationDoesNotStopANewerSession() {
    val lifecycle = MicrophoneServiceLifecycle()
    var stops = 0
    lifecycle.start {}
    lifecycle.stop { stops++ }
    lifecycle.start {}
    lifecycle.promoted { stops++ }
    assertEquals(0, stops)
    lifecycle.stop { stops++ }
    assertEquals(1, stops)
  }

  @Test fun queuedMainThreadStopRechecksNewStart() {
    val lifecycle = MicrophoneServiceLifecycle()
    var pendingStop: (() -> Unit)? = null
    var stops = 0
    lifecycle.start {}
    lifecycle.promoted { stops++ }
    lifecycle.stop { pendingStop = { lifecycle.stopIfUnrequested { stops++ } } }
    lifecycle.start {}
    pendingStop!!()
    assertEquals(0, stops)
  }

  @Test fun stoppedServiceDoesNotLeaveReadinessForNextCreation() {
    val lifecycle = MicrophoneServiceLifecycle()
    var stops = 0
    lifecycle.start {}
    lifecycle.promoted { stops++ }
    lifecycle.stop { stops++ }
    lifecycle.destroyed()
    lifecycle.start {}
    lifecycle.stop { stops++ }
    assertEquals(1, stops)
    lifecycle.promoted { stops++ }
    assertEquals(2, stops)
  }

  @Test fun rejectedLaunchDoesNotRetainARecordingRequest() {
    val lifecycle = MicrophoneServiceLifecycle()
    var stops = 0
    try { lifecycle.start { throw IllegalStateException("not allowed") } }
    catch (_: IllegalStateException) { }
    lifecycle.promoted { stops++ }
    assertEquals(1, stops)
  }
}
