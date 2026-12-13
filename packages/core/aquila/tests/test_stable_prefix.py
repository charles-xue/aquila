"""Tests for LocalAgreement-style stable-prefix emission."""
import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[4]
sys.path.insert(0, str(ROOT / "packages" / "core"))

from aquila.domain.stable_prefix import (  # noqa: E402
    StablePrefixEmitter, char_tokens, word_tokens,
)


class StablePrefixTests(unittest.TestCase):
    def test_first_hypothesis_commits_nothing(self):
        e = StablePrefixEmitter()
        self.assertIsNone(e.update("你好世界"))
        self.assertEqual(e.committed_text, "")

    def test_two_agreeing_hypotheses_commit_stable_prefix(self):
        e = StablePrefixEmitter()
        e.update("你好世界")
        c = e.update("你好世界你")
        self.assertIsNotNone(c)
        self.assertEqual(c.text, "你好世界")
        self.assertEqual(c.reason, "agreement")

    def test_growing_hypothesis_commits_incrementally(self):
        e = StablePrefixEmitter()
        out = []
        for hyp in ["你好世界", "你好世界你", "你好世界你好", "你好世界你好吗"]:
            c = e.update(hyp)
            if c:
                out.append(c.text)
        self.assertEqual(out, ["你好世界", "你", "好"])
        tail = e.finalize()
        self.assertIsNotNone(tail)
        self.assertEqual(tail.text, "吗")

    def test_retract_does_not_emit_unstable_suffix(self):
        # Two passes agree on "今天天气不" (both contain it), so the common
        # prefix commits; the retracted "错" never appears in hypothesis 2 and
        # is therefore never emitted.
        e = StablePrefixEmitter()
        e.update("今天天气不错")
        c = e.update("今天天气不")
        self.assertEqual(c.text, "今天天气不")
        self.assertNotIn("错", c.text)
        self.assertEqual(e.committed_text, "今天天气不")

    def test_identical_hypotheses_emit_once(self):
        e = StablePrefixEmitter()
        e.update("稳定文本")
        c = e.update("稳定文本")
        self.assertIsNotNone(c)
        self.assertEqual(c.text, "稳定文本")
        # Third identical: committed len == prefix len -> nothing fresh
        self.assertIsNone(e.update("稳定文本"))

    def test_repeated_tail_ngram_suppressed(self):
        # committed "...你好世界", new fresh begins with "世界" repeat
        e = StablePrefixEmitter()
        e.update("你好世界")
        e.update("你好世界世界你")  # baseline advances
        self.assertEqual(e.committed_text, "你好世界")
        c = e.update("你好世界世界你好")
        # fresh would be "世界你" but "世界" echoes committed tail -> "你"
        self.assertIsNotNone(c)
        self.assertFalse(c.text.startswith("世界"))
        self.assertEqual(c.text, "你")

    def test_word_tokenizer_joins_with_space(self):
        e = StablePrefixEmitter(tokenize=word_tokens, joiner=" ")
        e.update("hello world")
        c = e.update("hello world again")
        self.assertEqual(c.text, "hello world")
        c2 = e.update("hello world again quick")
        self.assertEqual(c2.text, "again")

    def test_finalize_flushes_remaining(self):
        e = StablePrefixEmitter()
        e.update("完整假设没变")
        tail = e.finalize()
        self.assertEqual(tail.text, "完整假设没变")
        self.assertIsNone(e.finalize())  # idempotent

    def test_reset(self):
        e = StablePrefixEmitter()
        e.update("abc")
        e.reset()
        self.assertEqual(e.committed_text, "")
        self.assertIsNone(e.update("xyz"))  # fresh baseline after reset

    def test_tokenizers(self):
        self.assertEqual(char_tokens("a b\tc"), ["a", "b", "c"])
        self.assertEqual(word_tokens("a b  c"), ["a", "b", "c"])


if __name__ == "__main__":
    unittest.main()
