package ai.vuilabs.luna.community.audio

import ai.vuilabs.luna.community.audio.AudioSessionState.IDLE
import ai.vuilabs.luna.community.audio.AudioSessionState.RUNNING
import ai.vuilabs.luna.community.audio.AudioSessionState.STARTING
import ai.vuilabs.luna.community.audio.AudioSessionState.STOPPING
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class AudioStateMachineTest {

  private val legal = setOf(
    IDLE to STARTING,
    STARTING to RUNNING,
    STARTING to IDLE,
    STARTING to STOPPING,
    RUNNING to STOPPING,
    STOPPING to IDLE,
  )

  @Test
  fun fullLifecycleSucceeds() {
    val m = AudioStateMachine()
    assertEquals(IDLE, m.state)
    assertTrue(m.tryTransition(STARTING))
    assertTrue(m.tryTransition(RUNNING))
    assertTrue(m.tryTransition(STOPPING))
    assertTrue(m.tryTransition(IDLE))
  }

  @Test
  fun startFailureRollsBackToIdle() {
    val m = AudioStateMachine()
    assertTrue(m.tryTransition(STARTING))
    assertTrue(m.tryTransition(IDLE))
    assertEquals(IDLE, m.state)
  }

  @Test
  fun everyTransitionPairMatchesTheLegalSet() {
    for (from in AudioSessionState.values()) {
      for (to in AudioSessionState.values()) {
        val m = AudioStateMachine(from)
        val allowed = (from to to) in legal
        assertEquals("$from -> $to", allowed, m.tryTransition(to))
        assertEquals(
          "state after $from -> $to",
          if (allowed) to else from,
          m.state,
        )
      }
    }
  }

  @Test
  fun illegalTransitionLeavesStateUntouched() {
    val m = AudioStateMachine()
    assertFalse(m.tryTransition(RUNNING)) // IDLE -> RUNNING skips STARTING
    assertFalse(m.tryTransition(STOPPING)) // nothing to stop
    assertFalse(m.tryTransition(IDLE)) // self-transition
    assertEquals(IDLE, m.state)
  }
}
