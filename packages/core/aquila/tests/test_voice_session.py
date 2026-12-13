"""Voice-turn invalidation and dependency-free PCM16 VAD tests."""
import unittest
from array import array

from aquila.domain.pcm16_vad import Pcm16VAD
from aquila.domain.voice_session import VoiceSession, VoiceState


class VoiceSessionTests(unittest.TestCase):
    def test_normal_turn(self):
        session = VoiceSession("s")
        generation = session.start_listening()
        self.assertEqual(session.state, VoiceState.LISTENING)
        self.assertEqual(session.begin_processing(), generation)
        self.assertTrue(session.start_speaking(generation))
        self.assertEqual(session.state, VoiceState.SPEAKING)
        self.assertTrue(session.finish(generation))
        self.assertEqual(session.state, VoiceState.IDLE)

    def test_new_turn_invalidates_late_response(self):
        session = VoiceSession("s")
        old = session.start_listening()
        self.assertEqual(session.begin_processing(), old)
        new = session.start_listening()
        self.assertGreater(new, old)
        self.assertFalse(session.start_speaking(old))
        self.assertEqual(session.state, VoiceState.LISTENING)

    def test_abort_invalidates_processing_and_speaking(self):
        session = VoiceSession("s")
        old = session.start_listening()
        session.begin_processing()
        aborted = session.abort()
        self.assertEqual(session.state, VoiceState.IDLE)
        self.assertFalse(session.is_current(old))
        self.assertFalse(session.finish(old))
        self.assertEqual(session.start_listening(), aborted + 1)

    def test_stop_and_close_guards(self):
        session = VoiceSession("s")
        self.assertFalse(session.stop_listening())
        session.start_listening()
        self.assertTrue(session.stop_listening())
        session.close()
        self.assertTrue(session.closed)
        with self.assertRaises(RuntimeError):
            session.start_listening()

    def test_busy_turn_does_not_double_process(self):
        session = VoiceSession("s")
        session.start_listening()
        session.begin_processing()
        self.assertIsNone(session.begin_processing())


class Pcm16VADTests(unittest.TestCase):
    @staticmethod
    def packet(value=0, count=320):
        samples = array("h", [value] * count)
        return samples.tobytes()

    def test_speech_then_silence_emits_buffered_utterance(self):
        vad = Pcm16VAD(post_speech_silence=0.5)
        utterances = []
        for _ in range(15):
            result = vad.feed(self.packet(10000))
            self.assertGreater(result.energy, 0.15)
        for _ in range(45):
            result = vad.feed(self.packet(0))
            if result.utterance:
                utterances.append(result.utterance)
        self.assertEqual(len(utterances), 1)
        utterance = utterances[0]
        self.assertGreaterEqual(utterance.duration, 0.2)
        self.assertGreater(utterance.audio_bytes, 15 * 320 * 2)
        self.assertLess(vad.buffered_bytes, 10000)

    def test_idle_silence_has_bounded_pre_roll(self):
        vad = Pcm16VAD(pre_speech_buffer=0.3)
        for _ in range(100):
            vad.feed(self.packet(0))
        self.assertLessEqual(vad.buffered_bytes, 9600)

    def test_close_flushes_active_speech_and_reset_clears_state(self):
        vad = Pcm16VAD()
        for _ in range(15):
            vad.feed(self.packet(12000))
        tail = vad.close()
        self.assertIsNotNone(tail)
        self.assertGreater(tail.audio_bytes, 0)
        vad.reset()
        self.assertEqual(vad.buffered_bytes, 0)
        self.assertFalse(vad.speaking)

    def test_invalid_packets_are_rejected(self):
        vad = Pcm16VAD(max_packet_bytes=640)
        with self.assertRaises(ValueError):
            vad.feed(b"")
        with self.assertRaises(ValueError):
            vad.feed(b"x")
        with self.assertRaises(ValueError):
            vad.feed(bytes(642))


if __name__ == "__main__":
    unittest.main()
