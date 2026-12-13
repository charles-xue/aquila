"""Unit tests for transcript loop/hallucination cleanup (no network)."""
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[2]))

from aquila.domain.transcript_cleanup import cleanup_stream, cleanup_transcript


class LoopCollapseTests(unittest.TestCase):
    def test_cjk_single_char_loop(self):
        r = cleanup_transcript("你好你好你好你好")
        self.assertEqual(r.text, "你好")
        self.assertTrue(r.changed)
        self.assertEqual(r.removed_units, 3)

    def test_cjk_two_char_loop(self):
        r = cleanup_transcript("谢谢光临谢谢光临谢谢光临")
        self.assertEqual(r.text, "谢谢光临")

    def test_word_loop(self):
        r = cleanup_transcript("I go I go I go I go")
        self.assertEqual(r.text, "I go")
        self.assertTrue(r.changed)

    def test_longer_phrase_loop(self):
        r = cleanup_transcript(
            "I go to the store, I go to the store, I go to the store",
            min_repeats=3,
        )
        # Punctuation is part of tokens, so the loop unit includes the comma.
        self.assertIn("I go to the store", r.text)
        self.assertLess(len(r.text), len("I go to the store, I go to the store, I go to the store"))

    def test_loop_in_middle_preserved_context(self):
        r = cleanup_transcript("好的你好你好你好你好谢谢")
        self.assertEqual(r.text, "好的你好谢谢")

    def test_min_repeats_respected(self):
        # Only 2 copies -> not a loop with default min_repeats=3.
        r = cleanup_transcript("你好你好")
        self.assertEqual(r.text, "你好你好")
        self.assertFalse(r.changed)

    def test_aggressive_two_repeats(self):
        r = cleanup_transcript("你好你好", min_repeats=2)
        self.assertEqual(r.text, "你好")
        self.assertTrue(r.changed)


class NoFalsePositiveTests(unittest.TestCase):
    def test_natural_reduplication_preserved(self):
        for text in ("哈哈哈哈", "看看", "走走看看", "very very good", "bye bye"):
            r = cleanup_transcript(text)
            self.assertEqual(r.text, text, f"false positive on {text!r}")

    def test_no_change_reports_false(self):
        r = cleanup_transcript("今天天气不错")
        self.assertFalse(r.changed)
        self.assertEqual(r.removed_units, 0)
        self.assertFalse(bool(r))

    def test_empty_and_blank(self):
        for text in ("", "   ", "\n\t"):
            r = cleanup_transcript(text)
            self.assertEqual(r.text, text)
            self.assertFalse(r.changed)

    def test_short_cjk_input(self):
        r = cleanup_transcript("你好")
        self.assertFalse(r.changed)


class ApiTests(unittest.TestCase):
    def test_cleanup_stream_alias(self):
        r = cleanup_stream("你好你好你好")
        self.assertEqual(r.text, "你好")

    def test_result_dataclass_fields(self):
        r = cleanup_transcript("A A A A", min_repeats=3)
        self.assertEqual(set(r.__dict__), {"text", "changed", "removed_units"})

    def test_input_not_mutated(self):
        text = "你好你好你好你好"
        cleanup_transcript(text)
        self.assertEqual(text, "你好你好你好你好")


class AsrManagerWiringTests(unittest.TestCase):
    """The cleanup is wired into the single ASR output chokepoint."""

    def setUp(self):
        from aquila.domain.asr import BaseASR, Transcript
        from aquila.infrastructure.asr import ASRManager

        self.Transcript = Transcript

        class FakeASR(BaseASR):
            @property
            def name(self):
                return "fake"

            def __init__(self, text):
                self.text = text

            def available(self):
                return True

            def capability(self):
                return {"name": "fake"}

            async def transcribe(self, audio, *, language="auto", initial_prompt=""):
                return Transcript(text=self.text)

        self.FakeASR = FakeASR
        self.ASRManager = ASRManager

    def _manager(self, text):
        m = self.ASRManager(engine="none")
        m.provider = self.FakeASR(text)
        return m

    def test_manager_collapses_loop_and_keeps_original(self):
        import asyncio
        r = asyncio.run(self._manager("你好你好你好你好").transcribe(b"audio"))
        self.assertEqual(r.text, "你好")
        cleanup = [s for s in r.segments if s.get("type") == "loop_cleanup"]
        self.assertEqual(len(cleanup), 1)
        self.assertEqual(cleanup[0]["original"], "你好你好你好你好")

    def test_manager_leaves_normal_text_untouched(self):
        import asyncio
        r = asyncio.run(self._manager("今天天气不错").transcribe(b"audio"))
        self.assertEqual(r.text, "今天天气不错")
        self.assertEqual(r.segments, [])

    def test_manager_handles_empty(self):
        import asyncio
        r = asyncio.run(self._manager("").transcribe(b"audio"))
        self.assertEqual(r.text, "")
        self.assertEqual(r.segments, [])


if __name__ == "__main__":
    unittest.main()
