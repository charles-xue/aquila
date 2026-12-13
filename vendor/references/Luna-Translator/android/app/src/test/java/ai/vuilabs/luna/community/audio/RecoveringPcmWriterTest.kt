package ai.vuilabs.luna.community.audio

import org.junit.Assert.*
import org.junit.Test

class RecoveringPcmWriterTest {
  @Test fun deadTrackKeepsExactlyTheUnwrittenTail() {
    var rebuilt = 0
    val offsets = mutableListOf<Int>()
    val writer = RecoveringPcmWriter()
    assertTrue(writer.write(12, { true }, { 0L }, {}, { offset, remaining ->
      offsets.add(offset)
      if (offset == 0) 4 else if (rebuilt == 0) -6 else remaining
    }, { rebuilt++; true }))
    assertEquals(listOf(0, 4, 4), offsets)
    assertEquals(1, rebuilt)
  }
  @Test fun permanentlyFullTrackCannotBlockLaterSpeechForever() {
    var time = 0L
    var rebuilt = 0
    assertFalse(RecoveringPcmWriter(stallMs = 10).write(20, { true }, { time },
      { time += 5 }, { _, _ -> 0 }, { rebuilt++; true }))
    assertEquals(2, rebuilt)
    assertEquals(30L, time)
  }
  @Test fun temporaryBackpressureRetainsAllAudioWithoutRebuilding() {
    var time = 0L
    val offsets = mutableListOf<Int>()
    assertTrue(RecoveringPcmWriter().write(10, { true }, { time }, { time += 5 },
      { offset, remaining -> offsets.add(offset); if (time < 20) 0 else remaining },
      { fail("temporary full buffer must not rebuild"); false }))
    assertTrue(offsets.all { it == 0 })
  }
  @Test fun stopOrClearDuringWriteCannotResurrectTheTrack() {
    var active = true
    assertFalse(RecoveringPcmWriter().write(10, { active }, { 0L }, {},
      { _, _ -> active = false; -6 }, { fail("cancelled track rebuilt"); true }))
  }
  @Test fun failedRecreationTerminatesWithoutReplayingAcceptedBytes() {
    val offsets = mutableListOf<Int>()
    assertFalse(RecoveringPcmWriter().write(10, { true }, { 0L }, {},
      { offset, _ -> offsets.add(offset); if (offset == 0) 2 else -6 }, { false }))
    assertEquals(listOf(0, 2), offsets)
  }
}
