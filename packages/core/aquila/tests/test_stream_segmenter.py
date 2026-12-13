"""Tests for the VAD-style streaming utterance segmenter."""
import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[4]
sys.path.insert(0, str(ROOT / "packages" / "core"))

from aquila.domain.stream_segmenter import AudioFrame, StreamSegmenter  # noqa: E402


def speech(t, text="", e=0.5):
    return AudioFrame(timestamp=t, energy=e, text=text)


def silence(t, e=0.01):
    return AudioFrame(timestamp=t, energy=e)


class StreamSegmenterTests(unittest.TestCase):
    def test_emits_on_post_speech_silence(self):
        seg = StreamSegmenter(energy_threshold=0.15, post_speech_silence=0.6, min_duration=0.2)
        frames = [
            speech(0.0, "你"), speech(0.2, "好"), speech(0.4, "呀"),
            silence(0.6), silence(0.8), silence(1.05),  # 0.65s after last speech -> boundary
        ]
        out = seg.feed_all(frames)
        self.assertEqual(len(out), 1)
        self.assertEqual(out[0].text, "你好呀")
        self.assertFalse(out[0].force_cut)
        self.assertAlmostEqual(out[0].start, 0.0, places=1)
        self.assertAlmostEqual(out[0].end, 0.4, places=1)

    def test_no_emit_before_silence_threshold(self):
        seg = StreamSegmenter(post_speech_silence=0.6)
        self.assertIsNone(seg.feed(speech(0.0, "a")))
        self.assertIsNone(seg.feed(silence(0.3)))
        self.assertTrue(seg.speaking)  # still inside an utterance
        out = seg.feed(silence(0.5))
        self.assertIsNone(out)  # only 0.5s quiet < 0.6

    def test_two_utterances(self):
        seg = StreamSegmenter(post_speech_silence=0.5, min_duration=0.1)
        frames = [
            speech(0.0, "一"), speech(0.2, "二"),
            silence(0.4), silence(0.75),  # boundary -> emit "一二"
            speech(1.0, "三"), speech(1.2, "四"),
            silence(1.4), silence(1.75),  # boundary -> emit "三四"
        ]
        out = seg.feed_all(frames)
        self.assertEqual([u.text for u in out], ["一二", "三四"])

    def test_force_cut_at_max_duration(self):
        seg = StreamSegmenter(post_speech_silence=0.6, max_duration=1.0, min_duration=0.1)
        frames = [speech(i * 0.1, "字") for i in range(12)]  # 0..1.1s continuous speech
        out = seg.feed_all(frames)
        self.assertEqual(len(out), 1)
        self.assertTrue(out[0].force_cut)
        self.assertLessEqual(out[0].end - out[0].start, 1.1)

    def test_short_utterance_dropped(self):
        seg = StreamSegmenter(post_speech_silence=0.5, min_duration=1.0)
        frames = [speech(0.0, "嗯"), silence(0.2), silence(0.55)]
        out = seg.feed_all(frames)
        self.assertEqual(out, [])

    def test_pre_speech_buffer_keeps_leading_frames(self):
        seg = StreamSegmenter(post_speech_silence=0.5, pre_speech_buffer=0.4, min_duration=0.1)
        frames = [silence(0.0), silence(0.1), speech(0.2, "起"), speech(0.4, "来"), silence(0.6), silence(0.95)]
        out = seg.feed_all(frames)
        self.assertEqual(len(out), 1)
        # pre-roll started at 0.0 (within 0.4s of speech at 0.2)
        self.assertAlmostEqual(out[0].start, 0.0, places=1)
        self.assertIn("起来", out[0].text)

    def test_close_flushes_inflight(self):
        seg = StreamSegmenter(min_duration=0.1)
        seg.feed_all([speech(0.0, "未"), speech(0.2, "完")])
        out = seg.close()
        self.assertIsNotNone(out)
        self.assertEqual(out.text, "未完")

    def test_drain_clears_buffer(self):
        seg = StreamSegmenter(post_speech_silence=0.5, min_duration=0.1)
        seg.feed_all([speech(0.0, "a"), silence(0.2), silence(0.55)])
        self.assertEqual(len(seg.drain()), 1)
        self.assertEqual(seg.drain(), [])

    def test_reset(self):
        seg = StreamSegmenter()
        seg.feed(speech(0.0, "a"))
        self.assertTrue(seg.speaking)
        seg.reset()
        self.assertFalse(seg.speaking)
        self.assertEqual(seg.drain(), [])


if __name__ == "__main__":
    unittest.main()
