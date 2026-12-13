import unittest

from aquila.domain.voice_trace import (
    VoiceTrace, STAGE_WAKE, STAGE_VAD_START, STAGE_VAD_END, STAGE_STT,
    STAGE_MT, STAGE_TTS_START, STAGE_TTS_STOP, STAGE_ABORT, STAGE_ERROR,
)


class FakeClock:
    def __init__(self):
        self.t = 0.0

    def __call__(self):
        return self.t

    def advance(self, seconds):
        self.t += seconds


class TraceRecordingTests(unittest.TestCase):
    def test_event_timestamps_relative_to_start(self):
        clock = FakeClock()
        tr = VoiceTrace("s1", clock=clock)
        clock.advance(1.5)
        ev = tr.event(STAGE_WAKE, detail="wake word")
        self.assertAlmostEqual(ev.at, 1.5)
        self.assertEqual(ev.stage, STAGE_WAKE)
        self.assertEqual(ev.detail, "wake word")

    def test_max_events_bounded(self):
        clock = FakeClock()
        tr = VoiceTrace(max_events=3)
        for i in range(10):
            tr.event("x", detail=str(i))
        self.assertEqual(len(tr.events), 3)
        self.assertEqual(tr.events[-1].detail, "9")

    def test_data_filtered_none(self):
        tr = VoiceTrace()
        ev = tr.event(STAGE_STT, text="hi", empty=None, n=3)
        self.assertEqual(ev.data, {"text": "hi", "n": 3})


class TraceAnalysisTests(unittest.TestCase):
    def make_turn_trace(self):
        """One full turn: wake -> vad_start(1.0) -> vad_end(1.3) -> stt(1.5)
        -> tts_start(1.7) -> tts_stop(2.2)."""
        clock = FakeClock()
        tr = VoiceTrace("s1", clock=clock)
        tr.event(STAGE_WAKE, generation=0)
        clock.advance(1.0); tr.event(STAGE_VAD_START, generation=1)
        clock.advance(0.3); tr.event(STAGE_VAD_END, generation=1)
        clock.advance(0.2); tr.event(STAGE_STT, generation=1, text="hello")
        clock.advance(0.2); tr.event(STAGE_TTS_START, generation=1)
        clock.advance(0.5); tr.event(STAGE_TTS_STOP, generation=1)
        return tr

    def test_report_stages(self):
        r = self.make_turn_trace().report()
        self.assertEqual(r["session_id"], "s1")
        self.assertEqual(r["event_count"], 6)
        self.assertEqual(r["abort_count"], 0)
        self.assertEqual(r["error_count"], 0)
        self.assertEqual(len(r["turns"]), 2)  # gen 0 (wake) and gen 1 (turn)

        turn = [t for t in r["turns"] if t["generation"] == 1][0]
        self.assertAlmostEqual(turn["stages_ms"]["vad_ms"], 300.0, places=0)
        self.assertAlmostEqual(turn["stages_ms"]["stt_ms"], 200.0, places=0)
        self.assertAlmostEqual(turn["stages_ms"]["tts_ms"], 500.0, places=0)
        self.assertFalse(turn["aborted"])

    def test_bottleneck_is_tts(self):
        r = self.make_turn_trace().report()
        self.assertEqual(r["bottleneck"], "tts_ms")
        self.assertGreater(r["avg_stages_ms"]["tts_ms"], r["avg_stages_ms"]["vad_ms"])

    def test_abort_marks_turn(self):
        clock = FakeClock()
        tr = VoiceTrace("s2", clock=clock)
        tr.event(STAGE_VAD_START, generation=1)
        clock.advance(0.2); tr.event(STAGE_STT, generation=1, text="old")
        clock.advance(0.1); tr.event(STAGE_ABORT, generation=1, detail="barge-in")
        clock.advance(0.1); tr.event(STAGE_VAD_START, generation=2)
        r = tr.report()
        self.assertEqual(r["abort_count"], 1)
        gen1 = [t for t in r["turns"] if t["generation"] == 1][0]
        gen2 = [t for t in r["turns"] if t["generation"] == 2][0]
        self.assertTrue(gen1["aborted"])
        self.assertFalse(gen2["aborted"])

    def test_error_counted(self):
        tr = VoiceTrace()
        tr.event(STAGE_ERROR, detail="tts failed")
        r = tr.report()
        self.assertEqual(r["error_count"], 1)
        self.assertTrue(r["turns"][0]["had_error"])

    def test_mt_stage_measured(self):
        clock = FakeClock()
        tr = VoiceTrace(clock=clock)
        tr.event(STAGE_STT, generation=1)
        clock.advance(0.12); tr.event(STAGE_MT, generation=1)
        clock.advance(0.08); tr.event(STAGE_TTS_START, generation=1)
        turn = tr.report()["turns"][0]
        self.assertAlmostEqual(turn["stages_ms"]["mt_ms"], 120.0, places=0)

    def test_empty_trace(self):
        r = VoiceTrace("empty").report()
        self.assertEqual(r["event_count"], 0)
        self.assertEqual(r["turns"], [])
        self.assertEqual(r["bottleneck"], "")


class ReplayTests(unittest.TestCase):
    def test_from_events_roundtrip(self):
        tr = VoiceTrace("replay")
        tr.event(STAGE_VAD_START, generation=1)
        tr.event(STAGE_STT, generation=1, text="hi")
        tr.event(STAGE_ABORT, generation=1)
        restored = VoiceTrace.from_events("replay", tr.report()["timeline"])
        r = restored.report()
        self.assertEqual(r["event_count"], 3)
        self.assertEqual(r["abort_count"], 1)
        self.assertTrue(r["turns"][0]["aborted"])

    def test_turns_grouping(self):
        tr = VoiceTrace()
        tr.event(STAGE_WAKE, generation=0)
        tr.event(STAGE_VAD_START, generation=1)
        tr.event(STAGE_STT, generation=1)
        grouped = tr.turns()
        self.assertEqual([g["generation"] for g in grouped], [0, 1])
        self.assertEqual(len(grouped[1]["events"]), 2)


if __name__ == "__main__":
    unittest.main()
